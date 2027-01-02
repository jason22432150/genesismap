//! Deterministic, bounded decisions for ordinary residents. The utility selector
//! picks a branch; that branch runs one action (consume, rest, seek, or patrol).
//! A gather consumes an authored food deposit or the current finite yield of
//! an explicitly enabled natural source.
use crate::foraging::{self, Point, MAX_ROUTE};
use crate::map::{mix, Map};
use crate::{Activity, EventKind, Resident, MAX_CARRIED_FOOD, NEED_MAX};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;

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

#[cfg(test)]
fn nearest_food(map: &Map, from: Point) -> VecDeque<Point> {
    foraging::local_food_path(map, from)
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
    if resident.food > 0 && resident.hunger >= 24 {
        Choice::Eat
    } else if resident.energy <= 18 {
        Choice::Rest
    } else if resident.food == 0 && resident.hunger >= 70 {
        Choice::Forage
    } else if resident.energy <= 52 {
        Choice::Rest
    } else if resident.hunger >= 22
        || (resident.tribe_id.is_none() && resident.age_ticks >= 20 && resident.food < 2)
    {
        // Find a small real food reserve while healthy, before hunger makes a
        // distant search impossible. Do not hoard the entire food deposit.
        Choice::Forage
    } else {
        Choice::Patrol
    }
}

fn moved(resident: &mut Resident, (x, y): Point, events: &mut Vec<EventKind>) {
    resident.x = x;
    resident.y = y;
    resident.energy = resident.energy.saturating_sub(2);
    resident.food_knowledge.record_visit((x, y), resident.id);
    events.push(EventKind::Moved {
        id: resident.id,
        x,
        y,
    });
}

fn patrol(map: &Map, resident: &mut Resident, tick: u64, events: &mut Vec<EventKind>) {
    resident.nav.route.clear();
    resident.food_knowledge.clear_goal();
    if resident.age_ticks < 20 {
        resident.activity = Activity::Idle;
        return;
    }
    let directions = foraging::neighbors((resident.x, resident.y));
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
        resident
            .food_knowledge
            .note_gather((x, y), tick, map.food_at(x, y) > 0);
        events.push(EventKind::Gathered {
            id: resident.id,
            x,
            y,
            resource: Resource::Food,
            amount: 1,
        });
        return;
    }

    if resident.food == 0 && resident.hunger >= 55 && resident.energy > 18 && passable(map, (x, y))
    {
        let candidates = map
            .wildlife
            .as_ref()
            .map(|w| w.local_candidates((x, y)))
            .unwrap_or_default();
        if let Some((animal, mut route)) = foraging::animal_route(map, (x, y), &candidates) {
            resident.nav.route.clear();
            resident.food_knowledge.clear_goal();
            if let Some(point) = route.pop_front() {
                resident.activity = Activity::SeekingFood;
                moved(resident, point, events);
                return;
            }
            if let Some(food) = map.wildlife.as_mut().and_then(|w| {
                w.interact(
                    animal,
                    resident.id,
                    (x, y),
                    MAX_CARRIED_FOOD - resident.food,
                    tick,
                )
            }) {
                resident.food += food;
                resident.energy = resident.energy.saturating_sub(3);
                resident.activity = Activity::Gathering;
                if food > 0 {
                    events.push(EventKind::Gathered {
                        id: resident.id,
                        x,
                        y,
                        resource: Resource::Food,
                        amount: food,
                    });
                }
                return;
            }
        }
    }
    if resident.food_knowledge.is_empty() {
        if let Some(&end) = resident.nav.route.back() {
            resident.food_knowledge.adopt_legacy_route(end, tick);
        }
    }
    if resident.tribe_id.is_none() || resident.hunger >= 70 {
        resident.food_knowledge.record_visit((x, y), resident.id);
        resident.food_knowledge.survey_step(map, (x, y), tick);
    }
    let target_valid = resident
        .food_knowledge
        .target_still_known(map, (x, y), tick);
    let safe_next = resident
        .nav
        .route
        .front()
        .is_some_and(|&p| passable(map, p));
    if !target_valid || !safe_next {
        resident.nav.route.clear();
        resident.food_knowledge.clear_goal();
    }
    // Offset bounded searches across the population. Exploration paths are
    // interrupted by newly observed food; a valid food route is retained.
    if (!resident.food_knowledge.seeking() || resident.nav.route.is_empty())
        && tick
            .wrapping_add(resident.id)
            .is_multiple_of(SEARCH_INTERVAL)
    {
        resident.nav.route = foraging::plan(map, resident, tick);
    }
    if let Some(point) = resident.nav.route.pop_front() {
        resident.activity = if resident.food_knowledge.seeking() {
            Activity::SeekingFood
        } else {
            Activity::Exploring
        };
        moved(resident, point, events);
    } else if resident.tribe_id.is_some() && resident.hunger < 70 {
        patrol(map, resident, tick, events);
    } else {
        resident.food_knowledge.record_visit((x, y), resident.id);
        if let Some(point) = resident.food_knowledge.scout_step(map, (x, y)) {
            resident.activity = Activity::Exploring;
            moved(resident, point, events);
        } else {
            resident.activity = Activity::Idle;
        }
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

fn can_override_rest(resident: &Resident, choice: &Choice) -> bool {
    !(matches!(choice, Choice::Eat)
        || resident.food == 0 && resident.hunger >= 70 && resident.energy > 18)
}
pub(crate) fn model_rest_available(resident: &Resident, tick: u64) -> bool {
    if !can_request_rest(resident, tick) {
        return false;
    }
    // Native life_step ages each resident before behavior. Only this one
    // resident is copied, never the world or its map.
    let mut next = resident.clone();
    next.age_tick().is_none() && can_override_rest(&next, &utility(&next))
}
pub(crate) fn run(
    map: &mut Map,
    residents: &mut [Resident],
    tick: u64,
    rest_requests: &std::collections::BTreeMap<u64, u64>,
    carriers: &std::collections::BTreeSet<u64>,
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
        let choice =
            if rest_requests.contains_key(&resident.id) && can_override_rest(resident, &choice) {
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
            Choice::Forage
                if carriers.contains(&resident.id) && resident.food > 0 && resident.hunger < 70 =>
            {
                resident.activity = Activity::Working;
            }
            Choice::Forage => forage(map, resident, tick, events),
            Choice::Patrol if carriers.contains(&resident.id) => {
                resident.activity = Activity::Working;
            }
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
