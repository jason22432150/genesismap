//! Deterministic, bounded decisions for ordinary residents. The utility selector
//! picks a branch; that branch runs one action (consume, rest, seek, or patrol).
//! A gather consumes an authored food deposit or the current finite yield of
//! an explicitly enabled natural source.
use crate::map::{mix, Map};
use crate::{Activity, EventKind, Resident, CHUNK_SIDE, MAX_CARRIED_FOOD, NEED_MAX};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};

type Point = (u32, u32);
const MAX_ROUTE: usize = 24;
const SEARCH_NODES: usize = 192;
const ACTION_INTERVAL: u64 = 4;
const SEARCH_INTERVAL: u64 = 16;

/// A compact route to a food source. Persisting the route ensures a reload
/// neither changes path choices nor restarts a resident's current plan.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Navigation {
    route: VecDeque<Point>,
}

impl Navigation {
    pub(crate) fn valid(&self, x: u32, y: u32, width: u32, height: u32) -> bool {
        if self.route.len() > MAX_ROUTE {
            return false;
        }
        let mut previous = (x, y);
        self.route.iter().copied().all(|point| {
            let valid = point.0 < width
                && point.1 < height
                && u64::from(point.0.abs_diff(previous.0))
                    + u64::from(point.1.abs_diff(previous.1))
                    == 1;
            previous = point;
            valid
        })
    }
}

fn neighbors((x, y): Point) -> [Option<Point>; 4] {
    [
        x.checked_sub(1).map(|x| (x, y)),
        y.checked_sub(1).map(|y| (x, y)),
        x.checked_add(1).map(|x| (x, y)),
        y.checked_add(1).map(|y| (x, y)),
    ]
}

fn nearest_food(map: &Map, from: Point) -> VecDeque<Point> {
    // Bounded 4-connected BFS. Materialize no chunk and never search beyond
    // the current chunk and its neighboring chunks; the unweighted frontier
    // is stable in cardinal order rather than randomized hashmap order.
    let from_chunk = (from.0 / CHUNK_SIDE, from.1 / CHUNK_SIDE);
    let mut frontier = VecDeque::from([(from, 0)]);
    let mut previous = HashMap::from([(from, from)]);
    while let Some((point, depth)) = frontier.pop_front() {
        if point != from && map.food_at(point.0, point.1) > 0 {
            let mut route = VecDeque::new();
            let mut step = point;
            while step != from {
                route.push_front(step);
                step = previous[&step];
            }
            return route;
        }
        if depth >= MAX_ROUTE {
            continue;
        }
        for neighbor in neighbors(point).into_iter().flatten() {
            if previous.len() >= SEARCH_NODES {
                break;
            }
            let chunk = (neighbor.0 / CHUNK_SIDE, neighbor.1 / CHUNK_SIDE);
            if previous.contains_key(&neighbor)
                || chunk.0.abs_diff(from_chunk.0) > 1
                || chunk.1.abs_diff(from_chunk.1) > 1
                || !passable(map, neighbor)
            {
                continue;
            }
            previous.insert(neighbor, point);
            frontier.push_back((neighbor, depth + 1));
        }
    }
    VecDeque::new()
}

fn passable(map: &Map, (x, y): Point) -> bool {
    map.passable(x, y)
}

enum Choice {
    Eat,
    Rest,
    Forage,
    Patrol,
}

fn utility(resident: &Resident) -> Choice {
    let hunger = resident.hunger;
    let energy = resident.energy;
    [
        (
            if resident.food > 0 && hunger >= 24 {
                250 + hunger
            } else {
                0
            },
            Choice::Eat,
        ),
        (
            if energy <= 52 { 150 + 52 - energy } else { 0 },
            Choice::Rest,
        ),
        (
            if hunger >= 22 { 100 + hunger / 4 } else { 0 },
            Choice::Forage,
        ),
        (1, Choice::Patrol),
    ]
    .into_iter()
    .max_by_key(|(score, _)| *score)
    .expect("utility candidates are nonempty")
    .1
}

fn moved(resident: &mut Resident, (x, y): Point, events: &mut Vec<EventKind>) {
    resident.x = x;
    resident.y = y;
    resident.energy = resident.energy.saturating_sub(2);
    events.push(EventKind::Moved {
        id: resident.id,
        x,
        y,
    });
}

fn patrol(map: &Map, resident: &mut Resident, tick: u64, events: &mut Vec<EventKind>) {
    resident.nav.route.clear();
    if resident.age_ticks < 20 {
        resident.activity = Activity::Idle;
        return;
    }
    let directions = neighbors((resident.x, resident.y));
    let start = (mix(resident.id ^ tick.rotate_left(13)) % 4) as usize;
    for i in 0..4 {
        if let Some(point) = directions[(i + start) % 4] {
            if passable(map, point) {
                resident.activity = Activity::Exploring;
                moved(resident, point, events);
                return;
            }
        }
    }
    resident.activity = Activity::Idle;
}

fn forage(map: &mut Map, resident: &mut Resident, tick: u64, events: &mut Vec<EventKind>) {
    use crate::Resource;
    let (x, y) = (resident.x, resident.y);
    if resident.food < MAX_CARRIED_FOOD && passable(map, (x, y)) && map.take_food(x, y, 1) == 1 {
        resident.food += 1;
        resident.energy = resident.energy.saturating_sub(3);
        resident.activity = Activity::Gathering;
        resident.nav.route.clear();
        events.push(EventKind::Gathered {
            id: resident.id,
            x,
            y,
            resource: Resource::Food,
            amount: 1,
        });
        return;
    }

    let reachable_destination = resident
        .nav
        .route
        .back()
        .is_some_and(|&(gx, gy)| passable(map, (gx, gy)) && map.food_at(gx, gy) > 0);
    let safe_next_step = resident
        .nav
        .route
        .front()
        .is_some_and(|&p| passable(map, p));
    if !reachable_destination || !safe_next_step {
        resident.nav.route.clear();
        // Offset each resident so an entire population does not replan at once.
        if tick
            .wrapping_add(resident.id)
            .is_multiple_of(SEARCH_INTERVAL)
        {
            resident.nav.route = nearest_food(map, (x, y));
        }
    }
    if let Some(point) = resident.nav.route.pop_front() {
        resident.activity = Activity::SeekingFood;
        moved(resident, point, events);
    } else {
        patrol(map, resident, tick, events);
    }
}

pub(crate) fn can_request_rest(resident: &Resident, tick: u64) -> bool {
    resident.age_ticks > 0
        && resident.energy <= 80
        && resident.health > 0
        && tick
            .wrapping_add(resident.id)
            .is_multiple_of(ACTION_INTERVAL)
}

pub(crate) fn run(
    map: &mut Map,
    residents: &mut [Resident],
    tick: u64,
    rest_requests: &std::collections::BTreeMap<u64, u64>,
    events: &mut Vec<EventKind>,
) {
    for resident in residents {
        if resident.health == 0
            || resident.age_ticks == 0
            || !tick
                .wrapping_add(resident.id)
                .is_multiple_of(ACTION_INTERVAL)
        {
            continue;
        }
        let choice = utility(resident);
        let choice = if rest_requests.contains_key(&resident.id) && !matches!(choice, Choice::Eat) {
            Choice::Rest
        } else {
            choice
        };
        match choice {
            Choice::Eat => {
                resident.food -= 1;
                resident.hunger = resident.hunger.saturating_sub(60);
                resident.activity = Activity::Eating;
                events.push(EventKind::Ate { id: resident.id });
            }
            Choice::Rest => {
                resident.energy = resident.energy.saturating_add(28).min(NEED_MAX);
                resident.activity = Activity::Resting;
                events.push(EventKind::Rested { id: resident.id });
            }
            Choice::Forage => forage(map, resident, tick, events),
            Choice::Patrol => patrol(map, resident, tick, events),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Deposit, EditArea, EditOperation, MapEdit, Rect, Resource, Terrain};

    #[test]
    fn food_path_detours_around_a_river_and_crosses_chunk_boundary() {
        let mut map = Map::new(0, 35, 4);
        let area = |x, y| EditArea::Brush { x, y, radius: 0 };
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 28,
                y0: 0,
                x1: 34,
                y1: 3,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        map.edit(MapEdit {
            area: area(31, 2),
            operation: EditOperation::SetTerrain(Terrain::River),
        })
        .unwrap();
        map.edit(MapEdit {
            area: area(33, 2),
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Food,
                amount: 10,
            })),
        })
        .unwrap();
        let route = nearest_food(&map, (30, 2));
        assert_eq!(route.len(), 5);
        assert_eq!(route.back(), Some(&(33, 2)));
        assert!(!route.contains(&(31, 2)));
        assert!(Navigation { route }.valid(30, 2, 35, 4));
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 31,
                y0: 0,
                x1: 31,
                y1: 3,
            }),
            operation: EditOperation::SetTerrain(Terrain::River),
        })
        .unwrap();
        assert!(nearest_food(&map, (30, 2)).is_empty());
    }
}
