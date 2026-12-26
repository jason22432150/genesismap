//! Abstract fictional contact on the game's square grid. Residents are not
//! separate military entities. No world tiles, structures or goods can be
//! destroyed by this prototype; it only changes ordinary residents.
use crate::{map::Map, Activity, EventKind, RelationStatus, Relations, Resident, CHUNK_SIDE};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

const ROUND_TICKS: u64 = 4;
const ENCOUNTER_RADIUS: u32 = 32;
const CONTACT: u32 = 1;
const WITHDRAW_HEALTH: u16 = 30;
const WITHDRAW_ENERGY: u16 = 8;
const DAMAGE: u16 = 10;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CombatDuty {
    #[default]
    Civilian,
    Guard,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum CombatEvent {
    GuardAssigned {
        resident_id: u64,
        enabled: bool,
    },
    Enabled {
        enabled: bool,
    },
    Engaged {
        attacker_id: u64,
        defender_id: u64,
        damage: u16,
    },
    Withdrew {
        resident_id: u64,
        x: u32,
        y: u32,
    },
    Approached {
        resident_id: u64,
        x: u32,
        y: u32,
    },
}

type Point = (u32, u32);
enum Plan {
    Move(Point, bool),
    Engage(usize),
    None,
}

fn position(resident: &Resident) -> Point {
    (resident.x, resident.y)
}

fn distance((x, y): Point, (ox, oy): Point) -> u32 {
    // Within a verified game map, well below u32::MAX; saturate for fuzz input.
    x.abs_diff(ox).saturating_add(y.abs_diff(oy))
}

fn adjacent((x, y): Point) -> [Option<Point>; 4] {
    [
        x.checked_sub(1).map(|x| (x, y)),
        y.checked_sub(1).map(|y| (x, y)),
        x.checked_add(1).map(|x| (x, y)),
        y.checked_add(1).map(|y| (x, y)),
    ]
}

fn is_guard(map: &Map, r: &Resident) -> bool {
    r.health != 0
        && r.tribe_id.is_some()
        && r.combat_duty == CombatDuty::Guard
        && r.is_adult()
        && map.passable(r.x, r.y)
}

fn nearest(
    battles: &Relations,
    buckets: &BTreeMap<Point, Vec<usize>>,
    residents: &[Resident],
    index: usize,
) -> Option<(usize, u32)> {
    let r = &residents[index];
    let tribe = r.tribe_id?;
    let (cx, cy) = (r.x / CHUNK_SIDE, r.y / CHUNK_SIDE);
    let mut best = None;
    // Radius <= CHUNK_SIDE; at most the current and adjacent chunks.
    for y in cy.saturating_sub(1)..=cy.saturating_add(1) {
        for x in cx.saturating_sub(1)..=cx.saturating_add(1) {
            for &i in buckets.get(&(x, y)).into_iter().flatten() {
                let other = &residents[i];
                let Some(target) = other.tribe_id else {
                    continue;
                };
                if tribe == target {
                    continue;
                }
                let steps = distance(position(r), position(other));
                if steps > ENCOUNTER_RADIUS {
                    continue;
                }
                let key = (steps, other.id, i);
                if best.is_none_or(|prior| key < prior)
                    && battles.status(tribe, target) == RelationStatus::Hostile
                {
                    best = Some(key);
                }
            }
        }
    }
    best.map(|(distance, _, idx)| (idx, distance))
}

fn choose(map: &Map, r: &Resident, target: &Resident, index: usize, d: u32) -> Plan {
    let from = position(r);
    let opponent = position(target);
    let withdraw = r.health <= WITHDRAW_HEALTH || r.energy <= WITHDRAW_ENERGY;
    if !withdraw && d <= CONTACT {
        return Plan::Engage(index);
    }
    // This confined, one-cell movement rule intentionally does not model
    // anything outside the synthetic game's deterministic map.
    if withdraw && d > 3 {
        return Plan::None;
    }
    adjacent(from)
        .into_iter()
        .flatten()
        .filter(|&(x, y)| map.passable(x, y))
        .find(|&candidate| {
            let next = distance(candidate, opponent);
            if withdraw {
                next > d
            } else {
                next < d
            }
        })
        .map_or(Plan::None, |next| Plan::Move(next, withdraw))
}

fn mark(r: &mut Resident, activity: Activity) {
    r.activity = activity;
    r.nav = Default::default();
}

pub(crate) fn clear_status(residents: &mut [Resident]) {
    for r in residents {
        if matches!(r.activity, Activity::Fighting | Activity::Withdrawing) {
            r.activity = Activity::Idle;
        }
    }
}

pub(crate) fn run(
    map: &Map,
    battles: &Relations,
    residents: &mut [Resident],
    tick: u64,
    events: &mut Vec<EventKind>,
) {
    if !tick.is_multiple_of(ROUND_TICKS) {
        return;
    }
    clear_status(residents);
    if battles.hostile_pairs().next().is_none() {
        return;
    }
    let mut buckets = BTreeMap::<Point, Vec<usize>>::new();
    let mut guards = Vec::new();
    for (i, r) in residents.iter().enumerate() {
        if is_guard(map, r) {
            guards.push(i);
            buckets
                .entry((r.x / CHUNK_SIDE, r.y / CHUNK_SIDE))
                .or_default()
                .push(i);
        }
    }

    // Make every choice from the same pre-round state; mutate only once all
    // plans are known. The caller supplies residents in stable ID order.
    let plans = guards
        .into_iter()
        .filter_map(|i| {
            let (target, d) = nearest(battles, &buckets, residents, i)?;
            Some((i, choose(map, &residents[i], &residents[target], target, d)))
        })
        .collect::<Vec<_>>();
    for &(i, ref plan) in &plans {
        if let Plan::Move((x, y), withdraw) = *plan {
            let r = &mut residents[i];
            (r.x, r.y) = (x, y);
            r.energy = r.energy.saturating_sub(1);
            mark(
                r,
                if withdraw {
                    Activity::Withdrawing
                } else {
                    Activity::Fighting
                },
            );
            let event = if withdraw {
                CombatEvent::Withdrew {
                    resident_id: r.id,
                    x,
                    y,
                }
            } else {
                CombatEvent::Approached {
                    resident_id: r.id,
                    x,
                    y,
                }
            };
            events.push(EventKind::Combat { event });
        }
    }
    let mut damage = vec![0_u16; residents.len()];
    for (i, plan) in plans {
        let Plan::Engage(target) = plan else { continue };
        if distance(position(&residents[i]), position(&residents[target])) > CONTACT {
            continue;
        }
        let attacker = &mut residents[i];
        attacker.energy = attacker.energy.saturating_sub(4);
        mark(attacker, Activity::Fighting);
        let attacker_id = attacker.id;
        let defender = &mut residents[target];
        if defender.activity != Activity::Withdrawing {
            mark(defender, Activity::Fighting);
        }
        // Report health actually removed rather than nominal damage after a
        // defender's remaining health has already been exhausted this round.
        let actual = DAMAGE.min(defender.health.saturating_sub(damage[target]));
        if actual == 0 {
            continue;
        }
        damage[target] = damage[target].saturating_add(actual);
        events.push(EventKind::Combat {
            event: CombatEvent::Engaged {
                attacker_id,
                defender_id: defender.id,
                damage: actual,
            },
        });
    }
    for (r, loss) in residents.iter_mut().zip(damage) {
        r.health = r.health.saturating_sub(loss);
    }
}
