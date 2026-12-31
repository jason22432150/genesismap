//! Bounded local sensing, remembered food and deterministic exploration.
//! Knowledge is distinct from a movement route: work/combat can invalidate a
//! path without erasing a person's observations. Never scan the entire map.
use crate::{map::Map, Resident};
use serde::{Deserialize, Serialize};
use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashMap, HashSet, VecDeque};

pub(crate) type Point = (u32, u32);
pub(crate) const MAX_ROUTE: usize = 24;
const SEARCH_NODES: usize = 192;
const SENSE_RADIUS: u32 = 9;
const MAX_OBSERVED: usize = 8;
const MAX_VISITED: usize = 32;
const MEMORY_TTL: u64 = 600;
const DIRECTIONS: [(i64, i64); 4] = [(1, 0), (0, 1), (-1, 0), (0, -1)];

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Observation {
    point: Point,
    seen: u64,
    available: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Goal {
    point: Point,
    food: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FoodKnowledge {
    observed: VecDeque<Observation>,
    visited: VecDeque<Point>,
    goal: Option<Goal>,
    bearing: u8,
    // Initial small cardinal survey avoids missing a nearby source merely
    // because the resident's deterministic long-range bearing faces away.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    survey_origin: Option<Point>,
    #[serde(default, skip_serializing_if = "zero")]
    survey_leg: u8,
}

fn zero(value: &u8) -> bool {
    *value == 0
}

fn distance(a: Point, b: Point) -> u32 {
    a.0.abs_diff(b.0) + a.1.abs_diff(b.1)
}
// A known source is re-observed directly only on an unobstructed local
// cardinal sightline (or the resident's own tile). Diagonal paths are
// re-observed by the bounded regular scan or on arrival.
fn visible_on_ray(map: &Map, from: Point, goal: Point) -> bool {
    let length = distance(from, goal);
    if length == 0 {
        return true;
    }
    if length > SENSE_RADIUS || (from.0 != goal.0 && from.1 != goal.1) {
        return false;
    }
    let dx = (i64::from(goal.0) - i64::from(from.0)).signum();
    let dy = (i64::from(goal.1) - i64::from(from.1)).signum();
    (1..=i64::from(length)).all(|step| {
        let x = (i64::from(from.0) + dx * step) as u32;
        let y = (i64::from(from.1) + dy * step) as u32;
        map.passable(x, y)
    })
}
fn projection(from: Point, to: Point, bearing: u8) -> i64 {
    let (dx, dy) = DIRECTIONS[usize::from(bearing)];
    (i64::from(to.0) - i64::from(from.0)) * dx + (i64::from(to.1) - i64::from(from.1)) * dy
}
pub(crate) fn neighbors((x, y): Point) -> [Option<Point>; 4] {
    [
        x.checked_sub(1).map(|x| (x, y)),
        y.checked_sub(1).map(|y| (x, y)),
        x.checked_add(1).map(|x| (x, y)),
        y.checked_add(1).map(|y| (x, y)),
    ]
}

impl FoodKnowledge {
    pub(crate) fn is_empty(&self) -> bool {
        *self == Self::default()
    }
    pub(crate) fn valid(&self, width: u32, height: u32, tick: u64) -> bool {
        let in_bounds = |(x, y): Point| x < width && y < height;
        self.bearing < 4
            && self.survey_leg <= 4
            && self.survey_origin.is_none_or(in_bounds)
            && self.observed.len() <= MAX_OBSERVED
            && self.visited.len() <= MAX_VISITED
            && self
                .observed
                .iter()
                .all(|o| in_bounds(o.point) && o.seen <= tick)
            && self
                .observed
                .iter()
                .map(|o| o.point)
                .collect::<HashSet<_>>()
                .len()
                == self.observed.len()
            && self.visited.iter().copied().all(in_bounds)
            && self.visited.iter().copied().collect::<HashSet<_>>().len() == self.visited.len()
            && self.goal.as_ref().is_none_or(|g| in_bounds(g.point))
    }

    pub(crate) fn record_visit(&mut self, p: Point, id: u64) {
        if self.visited.is_empty() {
            self.bearing = ((id.saturating_sub(1)) % 4) as u8;
            self.survey_origin = Some(p);
        }
        if let Some(i) = self.visited.iter().position(|&old| old == p) {
            self.visited.remove(i);
        }
        self.visited.push_back(p);
        while self.visited.len() > MAX_VISITED {
            self.visited.pop_front();
        }
    }
    fn observe(&mut self, p: Point, tick: u64, available: bool) {
        if let Some(i) = self.observed.iter().position(|o| o.point == p) {
            self.observed.remove(i);
        } else if !available {
            return;
        }
        self.observed.push_back(Observation {
            point: p,
            seen: tick,
            available,
        });
        while self.observed.len() > MAX_OBSERVED {
            self.observed.pop_front();
        }
    }
    pub(crate) fn note_gather(&mut self, p: Point, tick: u64, available: bool) {
        self.observe(p, tick, available);
        self.goal = None;
        self.survey_leg = 4;
    }
    pub(crate) fn clear_goal(&mut self) {
        self.goal = None;
    }
    pub(crate) fn adopt_legacy_route(&mut self, p: Point, tick: u64) {
        // v13 paths already encoded a selected food target.
        if self.goal.is_none() {
            self.observe(p, tick, true);
            self.goal = Some(Goal {
                point: p,
                food: true,
            });
        }
    }
    fn survey_waypoint(&self) -> Option<Point> {
        if self.survey_leg >= 4 {
            return None;
        }
        let origin = self.survey_origin?;
        let (dx, dy) = DIRECTIONS[usize::from((self.bearing + self.survey_leg) % 4)];
        Some((
            u32::try_from(i64::from(origin.0) + dx).ok()?,
            u32::try_from(i64::from(origin.1) + dy).ok()?,
        ))
    }
    pub(crate) fn survey_step(&mut self, map: &Map, from: Point, tick: u64) {
        if self.survey_leg >= 4 {
            return;
        }
        // Cheap cardinal sightlines supplement the staggered area search
        // during the first local survey (<=36 cells/action, no ray through
        // impassable terrain). The resident discovers only nearby food.
        let mut found = false;
        for (dx, dy) in DIRECTIONS {
            for step in 1..=SENSE_RADIUS as i64 {
                let (Ok(x), Ok(y)) = (
                    u32::try_from(i64::from(from.0) + dx * step),
                    u32::try_from(i64::from(from.1) + dy * step),
                ) else {
                    break;
                };
                if !map.passable(x, y) {
                    break;
                }
                let available = map.food_at(x, y) > 0;
                self.observe((x, y), tick, available);
                found |= available;
            }
        }
        if found {
            self.survey_leg = 4;
            self.clear_goal();
            return;
        }
        if self.survey_waypoint() == Some(from) {
            self.survey_leg += 1;
            self.clear_goal();
        }
    }
    pub(crate) fn seeking(&self) -> bool {
        self.goal.as_ref().is_some_and(|g| g.food)
    }
    pub(crate) fn target_still_known(&mut self, map: &Map, from: Point, tick: u64) -> bool {
        let Some(g) = self.goal.clone() else {
            return false;
        };
        // Only nearby observations update a remembered resource. A far away
        // destination can be stale and must be re-observed upon arrival.
        if g.food && visible_on_ray(map, from, g.point) && map.food_at(g.point.0, g.point.1) == 0 {
            self.observe(g.point, tick, false);
            self.goal = None;
            return false;
        }
        true
    }
    fn novelty(&self, p: Point) -> u32 {
        self.visited
            .iter()
            .map(|&old| distance(p, old))
            .min()
            .unwrap_or(SENSE_RADIUS)
    }
    // Adjacent fallback between staggered search windows: avoid revisits and
    // retain a direction until obstructed rather than rerolling every action.
    pub(crate) fn scout_step(&mut self, map: &Map, from: Point) -> Option<Point> {
        if let Some(goal) = self.survey_waypoint() {
            if goal == from {
                return None;
            }
            if let Some(p) = neighbors(from)
                .into_iter()
                .flatten()
                .filter(|&(x, y)| map.passable(x, y))
                .find(|&p| distance(p, goal) < distance(from, goal))
            {
                return Some(p);
            }
            return None;
        }
        if let Some(target) = self
            .observed
            .iter()
            .filter(|o| o.available && o.point != from)
            .min_by_key(|o| (distance(from, o.point), Reverse(o.seen), o.point))
            .map(|o| o.point)
        {
            if let Some(p) = neighbors(from)
                .into_iter()
                .flatten()
                .filter(|&(x, y)| map.passable(x, y))
                .find(|&p| distance(p, target) < distance(from, target))
            {
                return Some(p);
            }
        }
        let candidates: Vec<_> = neighbors(from)
            .into_iter()
            .flatten()
            .filter(|&(x, y)| map.passable(x, y))
            .collect();
        if candidates.is_empty() {
            return None;
        }
        let next = candidates.iter().copied().max_by_key(|&p| {
            (
                self.novelty(p) > 0,
                projection(from, p, self.bearing),
                self.novelty(p),
                Reverse(p),
            )
        })?;
        if projection(from, next, self.bearing) <= 0 {
            let dx = i64::from(next.0) - i64::from(from.0);
            let dy = i64::from(next.1) - i64::from(from.1);
            if let Some(i) = DIRECTIONS.iter().position(|&d| d == (dx, dy)) {
                self.bearing = i as u8;
            }
        }
        Some(next)
    }
}

struct LocalSearch {
    previous: HashMap<Point, Point>,
    visited: Vec<(Point, u32)>,
}
fn local_search(map: &Map, from: Point) -> LocalSearch {
    let mut frontier = VecDeque::from([(from, 0)]);
    let mut previous = HashMap::from([(from, from)]);
    let mut visited = Vec::with_capacity(SEARCH_NODES);
    while let Some((p, depth)) = frontier.pop_front() {
        visited.push((p, depth));
        if depth >= SENSE_RADIUS {
            continue;
        }
        for q in neighbors(p).into_iter().flatten() {
            if previous.len() >= SEARCH_NODES {
                break;
            }
            if previous.contains_key(&q) || !map.passable(q.0, q.1) {
                continue;
            }
            previous.insert(q, p);
            frontier.push_back((q, depth + 1));
        }
    }
    LocalSearch { previous, visited }
}
fn route(previous: &HashMap<Point, Point>, from: Point, mut at: Point) -> VecDeque<Point> {
    let mut steps = VecDeque::new();
    while at != from {
        steps.push_front(at);
        at = previous[&at];
    }
    steps
}
#[cfg(test)]
pub(crate) fn local_food_path(map: &Map, from: Point) -> VecDeque<Point> {
    let scan = local_search(map, from);
    scan.visited
        .iter()
        .find(|&&(p, _)| p != from && map.food_at(p.0, p.1) > 0)
        .map_or_else(VecDeque::new, |&(p, _)| route(&scan.previous, from, p))
}

pub(crate) fn animal_route(
    map: &Map,
    from: Point,
    candidates: &[(u64, Point)],
) -> Option<(u64, VecDeque<Point>)> {
    if candidates.is_empty() {
        return None;
    }
    let scan = local_search(map, from);
    for &(p, _) in &scan.visited {
        if let Some(&(id, _)) = candidates.iter().find(|(_, q)| distance(p, *q) <= 1) {
            return Some((id, route(&scan.previous, from, p)));
        }
    }
    None
}

// A* only towards a location the resident has actually observed. Each search
// visits at most SEARCH_NODES and yields at most MAX_ROUTE cardinal steps;
// unknown distant food is never queried. Partial routes must make progress.
fn known_route(map: &Map, from: Point, goal: Point) -> VecDeque<Point> {
    let mut previous = HashMap::from([(from, from)]);
    let mut costs = HashMap::from([(from, 0_usize)]);
    let mut open = BinaryHeap::from([Reverse((distance(from, goal) as usize, 0_usize, from))]);
    let mut best = from;
    while let Some(Reverse((_, depth, p))) = open.pop() {
        if costs[&p] != depth {
            continue;
        }
        if (distance(p, goal), depth, p) < (distance(best, goal), costs[&best], best) {
            best = p;
        }
        if p == goal {
            return route(&previous, from, p);
        }
        if depth >= MAX_ROUTE {
            continue;
        }
        for q in neighbors(p).into_iter().flatten() {
            if !map.passable(q.0, q.1) {
                continue;
            }
            let next = depth + 1;
            if costs.get(&q).is_some_and(|&old| old <= next) {
                continue;
            }
            if !costs.contains_key(&q) && costs.len() >= SEARCH_NODES {
                continue;
            }
            previous.insert(q, p);
            costs.insert(q, next);
            open.push(Reverse((next + distance(q, goal) as usize, next, q)));
        }
    }
    route(&previous, from, best)
}

pub(crate) fn plan(map: &Map, resident: &mut Resident, tick: u64) -> VecDeque<Point> {
    let from = (resident.x, resident.y);
    let memory = &mut resident.food_knowledge;
    memory.record_visit(from, resident.id);
    memory
        .observed
        .retain(|o| tick.saturating_sub(o.seen) <= MEMORY_TTL);
    let scan = local_search(map, from);
    let mut nearest = None;
    for &(p, _) in &scan.visited {
        let available = map.food_at(p.0, p.1) > 0;
        if p != from && available && nearest.is_none() {
            nearest = Some(p);
        }
        memory.observe(p, tick, available);
    }
    if let Some(p) = nearest {
        memory.observe(p, tick, true); // keep the nearest even in a dense habitat
        memory.survey_leg = 4;
        memory.goal = Some(Goal {
            point: p,
            food: true,
        });
        return route(&scan.previous, from, p);
    }
    // Residents of a settlement keep routine work/shelter logistics while
    // healthy. Escalate beyond the local search when hunger is urgent.
    if resident.tribe_id.is_some() && resident.hunger < 70 {
        memory.clear_goal();
        return VecDeque::new();
    }
    // At most one known-target A* per search window. On a blocked or stale
    // route explore instead of repeatedly trying the same unreachable point.
    let known = memory
        .observed
        .iter()
        .filter(|o| o.available && o.point != from)
        .min_by_key(|o| (distance(from, o.point), Reverse(o.seen), o.point))
        .map(|o| o.point);
    if let Some(p) = known {
        let steps = known_route(map, from, p);
        if !steps.is_empty() {
            memory.goal = Some(Goal {
                point: p,
                food: true,
            });
            return steps;
        }
        memory.observe(p, tick, false);
    }
    if memory.survey_origin.is_none() {
        memory.survey_origin = Some(from);
    }
    // Four small local waypoints first fan out perception around the start.
    // Each leg is reached only by a real route and waits for the regular
    // staggered scan. Skip unreachable waypoints and then explore farther.
    while memory.survey_leg < 4 {
        if let Some(p) = memory.survey_waypoint() {
            if p != from && scan.previous.contains_key(&p) {
                memory.goal = Some(Goal {
                    point: p,
                    food: false,
                });
                return route(&scan.previous, from, p);
            }
        }
        memory.survey_leg += 1;
    }
    // Select a reachable unexplored frontier, favoring the persistent
    // cardinal bearing. Rotate only when terrain blocks forward progress.
    let select = |bearing: u8, memory: &FoodKnowledge| {
        scan.visited
            .iter()
            .filter(|&&(p, _)| p != from)
            .max_by_key(|&&(p, depth)| {
                (
                    memory.novelty(p) > 0,
                    projection(from, p, bearing),
                    memory.novelty(p),
                    depth,
                    Reverse(p),
                )
            })
            .map(|&(p, _)| p)
    };
    let mut candidate = select(memory.bearing, memory);
    if candidate.is_some_and(|p| projection(from, p, memory.bearing) <= 0) {
        memory.bearing = (memory.bearing + 1) % 4;
        candidate = select(memory.bearing, memory);
    }
    if let Some(p) = candidate {
        memory.goal = Some(Goal {
            point: p,
            food: false,
        });
        route(&scan.previous, from, p)
    } else {
        memory.clear_goal();
        VecDeque::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{EditArea, EditOperation, MapEdit, Rect, Terrain};

    #[test]
    fn relocated_food_is_discovered_locally_not_injected_into_memory() {
        let mut map = Map::new(17, 64, 64);
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 63,
                y1: 63,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        map.enable_ecology();
        let old = (0..64)
            .flat_map(|y| (0..64).map(move |x| (x, y)))
            .find(|&(x, y)| {
                map.ecology_at(x, y)
                    .is_some_and(|v| v.kind == crate::EcologyKind::Fruit && v.available > 0)
            })
            .unwrap();
        let mut knowledge = FoodKnowledge::default();
        knowledge.adopt_legacy_route(old, 0);
        assert!(map.take_food(old.0, old.1, u16::MAX) > 0);
        assert!(!knowledge.target_still_known(&map, old, 0));
        let mut spawned = None;
        for tick in 1..=4000 {
            map.advance_ecology(tick);
            let record = map.ecology_snapshot().random.unwrap()[0];
            if record.remaining > 0 {
                spawned = Some(((record.x, record.y), tick));
                break;
            }
        }
        let (new, tick) = spawned.expect("regional food returns");
        assert_ne!(old, new);
        assert!(!knowledge.observed.iter().any(|o| o.point == new));
        let neighbor = neighbors(new)
            .into_iter()
            .flatten()
            .find(|&(x, y)| map.passable(x, y))
            .unwrap();
        knowledge.survey_step(&map, neighbor, tick);
        assert!(knowledge
            .observed
            .iter()
            .any(|o| o.point == new && o.available));
    }

    #[test]
    fn remembered_food_is_not_checked_through_an_obstacle() {
        let mut map = Map::new(42, 8, 5);
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 7,
                y1: 4,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        map.edit(MapEdit {
            area: EditArea::Brush {
                x: 3,
                y: 2,
                radius: 0,
            },
            operation: EditOperation::SetTerrain(Terrain::River),
        })
        .unwrap();
        let mut knowledge = FoodKnowledge::default();
        knowledge.adopt_legacy_route((5, 2), 1);
        assert!(
            knowledge.target_still_known(&map, (1, 2), 2),
            "an unseen remembered target cannot be invalidated through a barrier"
        );
        assert!(knowledge.seeking());
        assert!(
            !knowledge.target_still_known(&map, (4, 2), 3),
            "an unobstructed observed empty source is invalidated"
        );
        assert!(!knowledge.seeking());
    }
}
