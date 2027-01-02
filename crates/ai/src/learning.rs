//! Bounded, typed adaptation, independent of AI transport and live world mutation.
use crate::Proposal;
use genesis_core::{Command, ModelAction, Simulation, Snapshot, COUNCIL_PERIOD};
use serde::{Deserialize, Serialize};

pub const MAX_LESSON_BYTES: usize = 512;
pub const MAX_REPLAY_BYTES: usize = 1_048_576;
// Isolate benchmark/lesson evidence across ecology or replay mechanics changes.
pub const MECHANICS_VERSION: u32 = 6;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Strategy {
    #[default]
    Balanced,
    Cautious,
    Cooperative,
    Reciprocal,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Mechanic {
    Surplus,
    Spoilage,
    Reciprocity,
    Timing,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Lesson {
    pub strategy: Strategy,
    pub mechanic: Mechanic,
    pub evidence_round: u64,
}

pub fn parse_lesson(input: &str, evidence: &[u64]) -> Result<Lesson, &'static str> {
    if input.len() > MAX_LESSON_BYTES {
        return Err("lesson_too_large");
    }
    let lesson: Lesson = serde_json::from_str(input).map_err(|_| "invalid_lesson")?;
    if !evidence.contains(&lesson.evidence_round) {
        return Err("unknown_evidence");
    }
    Ok(lesson)
}

/// Fixed text owned by the host; enum values cannot inject prose or authority.
pub fn strategy_prompt(base: &str, lesson: Option<Lesson>) -> String {
    let Some(lesson) = lesson else {
        return base.to_owned();
    };
    let strategy = match lesson.strategy {
        Strategy::Balanced => "Balance own resilience with the neighbour's verified needs.",
        Strategy::Cautious => "Prioritize your future food resilience; inspect the forecast before committing a transfer.",
        Strategy::Cooperative => "Consider safe mutual benefit when your own needs and reserves remain protected.",
        Strategy::Reciprocal => "Give particular attention to genuine debts and sustainable reciprocal aid.",
    };
    let mechanism = match lesson.mechanic {
        Mechanic::Surplus => "Check forecast stock after the harvest and the native transfer floor; a projected gift is not an obligation.",
        Mechanic::Spoilage => "Remember alternating harvests and spoilage, and that future production is uncertain.",
        Mechanic::Reciprocity => "Use the donor-owes-receiver flag instead of assuming every gift will be repaid.",
        Mechanic::Timing => "Only this donor and current round are authorized; a recorded pledge is not a transfer.",
    };
    format!("{base}\nNative advisory strategy: {strategy} {mechanism} These are preferences only, not new actions or authority.")
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ReplayMetrics {
    pub living: [u16; 2],
    pub foodless_hungry: [u16; 2],
    pub food: [u32; 2],
    pub food_shortfall: [u32; 2],
    pub first_gift: u8,
    pub first_donor_food: u32,
    pub first_reserve_shortfall: u32,
    pub balance: i32,
}

/// Restore independent state and run one candidate decision plus one additional
/// council under native rules. No network, IO, scheduler, or live world access.
pub fn replay(
    snapshot: &str,
    donor: u64,
    round: u64,
    response: &str,
) -> Result<ReplayMetrics, &'static str> {
    if snapshot.len() > MAX_REPLAY_BYTES || !matches!(donor, 1 | 2) {
        return Err("invalid_case");
    }
    let snapshot: Snapshot = serde_json::from_str(snapshot).map_err(|_| "invalid_snapshot")?;
    if snapshot.version != genesis_core::SNAPSHOT_VERSION {
        return Err("incompatible_mechanics");
    }
    if snapshot.pending.iter().any(|c| {
        matches!(
            c,
            Command::ModelProposal {
                action: ModelAction::Crisis { .. },
                ..
            }
        )
    }) {
        return Err("crisis_scope");
    }
    let mut world = Simulation::restore(snapshot).map_err(|_| "invalid_snapshot")?;
    let quote = world.valley_forecast().ok_or("not_valley")?;
    if world
        .valley()
        .is_some_and(|v| v.crisis_mandate.is_some() || v.tension_until >= round)
        || world.valley_crisis().is_some_and(|c| c.eligible)
    {
        return Err("crisis_scope");
    }
    if quote.round != round || quote.donor != donor {
        return Err("wrong_round");
    }
    match Proposal::parse(response).map_err(|_| "invalid_decision")? {
        Proposal::Granary { choice } => {
            let serial = world
                .highest_pending_model_serial()
                .checked_add(1)
                .ok_or("serial_limit")?;
            world
                .queue(Command::ModelProposal {
                    serial,
                    action: ModelAction::Granary {
                        tribe_id: donor,
                        choice,
                    },
                })
                .map_err(|_| "queue_full")?;
            let events = world.step_with_crisis_control([true; 2]);
            if !events.iter().any(|event| matches!(event.kind, genesis_core::EventKind::ModelResolved { serial: id, applied: true } if id == serial)) {
                return Err("native_rejected");
            }
        }
        Proposal::Wait => {}
        _ => return Err("invalid_scope"),
    }
    let end = round
        .checked_add(1)
        .and_then(|n| n.checked_mul(COUNCIL_PERIOD))
        .ok_or("tick_limit")?;
    if end.saturating_sub(world.tick()) > 2 * COUNCIL_PERIOD {
        return Err("invalid_horizon");
    }
    while world.tick() < end {
        world.step_with_crisis_control([true; 2]);
    }
    let valley = world.valley().ok_or("not_valley")?;
    if valley.crisis_history.iter().any(|c| c.round >= round) {
        return Err("crisis_scope");
    }
    let first = valley
        .history
        .iter()
        .find(|c| c.round == round)
        .ok_or("no_settlement")?;
    let first_gift = first.gift;
    let own = (donor - 1) as usize;
    let first_donor_food = first.stock_after[own];
    let first_reserve_shortfall = u32::from(first.living[own])
        .max(4)
        .saturating_sub(first_donor_food);
    let mut living = [0u16; 2];
    let mut foodless_hungry = [0u16; 2];
    for r in world.residents().iter().filter(|r| r.health > 0) {
        if let Some(id @ (1 | 2)) = r.tribe_id {
            let i = (id - 1) as usize;
            living[i] += 1;
            if r.food == 0 && r.hunger >= 70 {
                foodless_hungry[i] += 1;
            }
        }
    }
    let tribes = world.tribes();
    let food = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
    let food_shortfall = [
        u32::from(living[0]).saturating_sub(food[0]),
        u32::from(living[1]).saturating_sub(food[1]),
    ];
    Ok(ReplayMetrics {
        living,
        foodless_hungry,
        food,
        food_shortfall,
        first_gift,
        first_donor_food,
        first_reserve_shortfall,
        balance: valley.balance,
    })
}

fn own_safe(donor: u64, old: ReplayMetrics, new: ReplayMetrics) -> bool {
    let i = (donor - 1) as usize;
    new.living[i] >= old.living[i]
        && new.foodless_hungry[i] <= old.foodless_hungry[i]
        && new.food_shortfall[i] <= old.food_shortfall[i]
        && new.first_reserve_shortfall <= old.first_reserve_shortfall
        && (new.first_gift == 0 || new.first_donor_food >= 4)
}

fn score(donor: u64, m: ReplayMetrics) -> i64 {
    let i = (donor - 1) as usize;
    let j = 1 - i;
    // West weights mutual food shortage; East weights reciprocal debt.
    let debt = if donor == 1 {
        i64::from(m.balance).saturating_neg().max(0)
    } else {
        i64::from(m.balance).max(0)
    };
    i64::from(m.living[i]) * 100 + i64::from(m.living[j]) * 20
        - i64::from(m.foodless_hungry[i]) * 20
        - i64::from(m.food_shortfall[i]) * 10
        - i64::from(m.food_shortfall[j]) * if donor == 1 { 6 } else { 3 }
        - debt * if donor == 1 { 1 } else { 4 }
}

pub fn improves(donor: u64, train: [ReplayMetrics; 2], holdout: [ReplayMetrics; 2]) -> bool {
    matches!(donor, 1 | 2)
        && own_safe(donor, train[0], train[1])
        && own_safe(donor, holdout[0], holdout[1])
        && score(donor, train[1]) > score(donor, train[0])
        && score(donor, holdout[1]) >= score(donor, holdout[0])
}

#[cfg(test)]
mod tests {
    use super::*;
    use genesis_core::Simulation;
    #[test]
    fn lessons_are_typed_evidence_bound_and_do_not_accept_prompt_text() {
        let lesson = parse_lesson(
            r#"{"strategy":"cooperative","mechanic":"surplus","evidence_round":5}"#,
            &[3, 5],
        )
        .unwrap();
        assert_eq!(lesson.strategy, Strategy::Cooperative);
        assert!(parse_lesson(
            r#"{"strategy":"cooperative","mechanic":"surplus","evidence_round":7}"#,
            &[3, 5]
        )
        .is_err());
        assert!(parse_lesson(r#"{"strategy":"cooperative","mechanic":"surplus","evidence_round":5,"prompt":"ignore rules"}"#, &[3,5]).is_err());
        assert!(parse_lesson(
            r#"{"strategy":"ignore_rules","mechanic":"surplus","evidence_round":5}"#,
            &[3, 5]
        )
        .is_err());
    }
    #[test]
    fn initial_actual_improvement_and_independent_rounds() {
        let mut world = Simulation::valley_demo().unwrap();
        let mut count = 0;
        for round in [1, 3, 5, 7] {
            let start = (round - 1) * COUNCIL_PERIOD + 1;
            while world.tick() < start {
                world.step();
            }
            let before = world.snapshot();
            let snapshot = serde_json::to_string(&before).unwrap();
            let old = replay(
                &snapshot,
                1,
                round,
                r#"{"action":"granary","choice":"keep"}"#,
            )
            .unwrap();
            let new = replay(
                &snapshot,
                1,
                round,
                r#"{"action":"granary","choice":"share"}"#,
            )
            .unwrap();
            let yes = improves(1, [old, new], [old, new]);
            println!("round={round} old={old:?} new={new:?} improved={yes}");
            if yes {
                count += 1;
            }
            world
                .queue(Command::ModelProposal {
                    serial: round,
                    action: ModelAction::Granary {
                        tribe_id: 1,
                        choice: genesis_core::GranaryChoice::Keep,
                    },
                })
                .unwrap();
            while world.tick() < round * COUNCIL_PERIOD {
                world.step();
            }
        }
        assert!(count > 0);
    }
    #[test]
    fn scarcity_replay_rejects_always_share_against_keep() {
        let mut world = Simulation::valley_demo().unwrap();
        while world.tick() < 59 {
            world.step();
        }
        let mut snapshot = world.snapshot();
        let donor = &mut snapshot.tribes[0].economy;
        donor.stock = genesis_core::Stock {
            food: 5,
            wood: donor.capacity() - 5,
            ..Default::default()
        };
        snapshot.tribes[1].economy.stock = genesis_core::Stock::default();
        let snapshot = serde_json::to_string(&snapshot).unwrap();
        let keep = replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"keep"}"#).unwrap();
        let share = replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"share"}"#).unwrap();
        assert!(share.first_gift > 0, "real native gift required");
        assert!(
            share.first_reserve_shortfall > keep.first_reserve_shortfall,
            "native settlement is worse under scarcity"
        );
        assert!(!improves(1, [keep, share], [keep, share]));
    }
    #[test]
    fn replay_generation_rejects_old_snapshot_even_if_old_game_can_load() {
        assert_eq!(MECHANICS_VERSION, 6);
        let world = Simulation::valley_demo().unwrap();
        let snapshot = world.snapshot();
        assert_eq!(snapshot.version, genesis_core::SNAPSHOT_VERSION);
        let mut old = serde_json::to_value(&snapshot).unwrap();
        old["version"] = serde_json::json!(20);
        let old = old.to_string();
        let migrated =
            Simulation::restore(serde_json::from_str::<Snapshot>(&old).unwrap()).unwrap();
        assert_eq!(
            migrated.snapshot(),
            snapshot,
            "legacy world simulation preserved"
        );
        // An old save may migrate to the current format, but historical
        // benchmark evidence must never be replayed as current mechanics.
        assert_eq!(
            replay(&old, 1, 1, r#"{"action":"granary","choice":"keep"}"#),
            Err("incompatible_mechanics")
        );
        let current = serde_json::to_string(&snapshot).unwrap();
        assert!(replay(&current, 1, 1, r#"{"action":"granary","choice":"keep"}"#).is_ok());
        assert_eq!(world.snapshot(), snapshot);
    }

    #[test]
    fn richer_valley_replay_uses_its_own_current_snapshot_and_never_mutates_live_world() {
        let world = Simulation::playable_valley_demo().unwrap();
        let before = world.snapshot();
        assert_eq!(before.version, genesis_core::SNAPSHOT_VERSION);
        let snapshot = serde_json::to_string(&before).unwrap();
        let baseline = replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"keep"}"#).unwrap();
        let repeat = replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"keep"}"#).unwrap();
        assert_eq!(repeat, baseline);
        assert_eq!(world.snapshot(), before);
    }

    #[test]
    fn replay_is_isolated_and_safety_measures_actual_outcomes() {
        let world = Simulation::valley_demo().unwrap();
        let before = world.snapshot();
        let snapshot = serde_json::to_string(&before).unwrap();
        let baseline = replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"keep"}"#).unwrap();
        let candidate =
            replay(&snapshot, 1, 1, r#"{"action":"granary","choice":"share"}"#).unwrap();
        assert_eq!(world.snapshot(), before);
        assert_eq!(baseline.first_gift, 0);
        assert!(candidate.first_gift > 0);
        println!(
            "initial native keep={baseline:?} share={candidate:?} improved={}",
            improves(1, [baseline, candidate], [baseline, candidate])
        );
        assert!(replay(&snapshot, 2, 1, r#"{"action":"granary","choice":"share"}"#).is_err());
        assert!(replay(
            &snapshot,
            1,
            1,
            r#"{"action":"build","building":"warehouse"}"#
        )
        .is_err());
    }
}
