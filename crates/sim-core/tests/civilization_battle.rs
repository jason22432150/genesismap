use genesis_core::{
    BattleKind, BattleStance, Building, CivilizationChoice, CombatDuty, Command, EventKind,
    ModelAction, Simulation, SocialChoice,
};

// Synthetic demo exported at Tick 1 from the previous v14 bridge
// (3e0deb1), never a player save. Preserve its original landscape and
// warehouses so the established deterministic battle story remains tested.
const LEGACY_CIVILIZATION: &str = include_str!("fixtures/civilization_v14_3e0deb1.json");

fn decide(s: &mut Simulation, action: ModelAction) -> bool {
    s.queue(Command::ModelProposal { serial: 77, action })
        .unwrap();
    let events = s.step();
    let applied = events
        .iter()
        .any(|e| matches!(e.kind, EventKind::ModelResolved { applied: true, .. }));
    if let Some((id, action)) = events.iter().find_map(|e| match e.kind {
        EventKind::DiplomaticIntentOpened { intent_id, action } => Some((intent_id, action)),
        _ => None,
    }) {
        // Core settlement fixtures simulate already-confirmed host proof; the
        // real bridge ledger validates all public model turns before this API.
        assert!(applied);
        assert!(
            !events.iter().any(|e| matches!(
                e.kind,
                EventKind::Diplomacy {
                    event: genesis_core::DiplomaticEvent::Changed { .. }
                }
            )),
            "proposal not executed"
        );
        assert!(s.claim_diplomatic_intent(id));
        let resolution = if matches!(
            action.kind,
            genesis_core::DiplomaticKind::Pact | genesis_core::DiplomaticKind::Peace
        ) {
            genesis_core::DiplomaticResolution::BilateralAccepted
        } else {
            genesis_core::DiplomaticResolution::EscalationAfterResponse
        };
        return s
            .settle_claimed_diplomacy(id, action, resolution)
            .is_some_and(|e| {
                matches!(
                    e.kind,
                    EventKind::Diplomacy {
                        event: genesis_core::DiplomaticEvent::Changed { .. }
                    }
                )
            });
    }
    applied
}
fn civic(s: &mut Simulation, tribe_id: u64, choice: CivilizationChoice) -> bool {
    decide(s, ModelAction::Civilization { tribe_id, choice })
}
#[test]
fn actual_model_battle_has_guard_contact_and_civilian_safety() {
    let mut s = Simulation::civilization_demo().unwrap();
    // Actual existing game health system, with nearby initially healthy guards.
    let mut snap = s.snapshot();
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .faith = genesis_core::Faith::Sovereignty;
    for r in &mut snap.entities {
        if r.combat_duty == CombatDuty::Guard {
            r.x = if r.tribe_id == Some(1) {
                28
            } else if r.tribe_id == Some(2) {
                29
            } else {
                30
            };
            r.y = 22;
        }
    }
    s = Simulation::restore(snap).unwrap();
    assert!(civic(&mut s, 1, CivilizationChoice::DeclareWar));
    let mut engaged = false;
    for _ in 0..40 {
        s.step();
        engaged |= s
            .civilization()
            .unwrap()
            .battles
            .iter()
            .any(|b| b.kind == BattleKind::Engaged && b.amount > 0);
    }
    assert!(engaged);
    assert!(s.civilization().unwrap().cultures[&1].morale < 100);
    let snap = s.snapshot();
    assert_eq!(Simulation::restore(snap.clone()).unwrap().snapshot(), snap);
    let mut corrupt = snap;
    corrupt.civilization.as_mut().unwrap().battles[0].amount = u16::MAX;
    assert!(Simulation::restore(corrupt).is_err());
}
#[test]
fn model_can_guard_flee_and_withdraw_without_controlling_other_tribes() {
    let mut s = Simulation::civilization_demo().unwrap();
    let civilian = s
        .residents()
        .iter()
        .find(|r| r.tribe_id == Some(1) && r.combat_duty == CombatDuty::Civilian)
        .unwrap()
        .id;
    assert!(civic(&mut s, 1, CivilizationChoice::Defend));
    assert!(s
        .residents()
        .iter()
        .any(|r| r.tribe_id == Some(1) && r.combat_duty == CombatDuty::Guard));
    assert_eq!(
        s.civilization().unwrap().cultures[&1].stance,
        BattleStance::Defending
    );
    assert!(
        decide(
            &mut s,
            ModelAction::Social {
                resident_id: civilian,
                choice: SocialChoice::Guard
            }
        ) || s
            .residents()
            .iter()
            .any(|r| r.id == civilian && r.combat_duty == CombatDuty::Guard)
    );
    for _ in 0..30 {
        s.step();
    }
    assert!(decide(
        &mut s,
        ModelAction::Social {
            resident_id: civilian,
            choice: SocialChoice::Flee
        }
    ));
    assert_eq!(
        s.residents()
            .iter()
            .find(|r| r.id == civilian)
            .unwrap()
            .combat_duty,
        CombatDuty::Civilian
    );
    for _ in 0..100 {
        s.step();
    }
    assert!(civic(&mut s, 1, CivilizationChoice::Withdraw));
    assert!(s
        .residents()
        .iter()
        .filter(|r| r.tribe_id == Some(1))
        .all(|r| r.combat_duty == CombatDuty::Civilian));
    assert_eq!(
        s.civilization().unwrap().cultures[&1].stance,
        BattleStance::Withdrawing
    );
}
#[test]
fn legacy_offline_war_has_visible_combat_and_eventually_peace() {
    let mut s = Simulation::restore(serde_json::from_str(LEGACY_CIVILIZATION).unwrap()).unwrap();
    for tribe in s.tribes() {
        let warehouse = tribe
            .economy
            .placed
            .iter()
            .find(|p| p.building == Building::Warehouse)
            .unwrap();
        assert_eq!((warehouse.width, warehouse.height), (2, 1));
    }
    let mut engaged = false;
    let mut peace = false;
    let mut seen = std::collections::BTreeSet::new();
    for _ in 0..850 {
        s.step();
        let c = s.civilization().unwrap();
        for battle in &c.battles {
            seen.insert(format!("{:?}", battle.kind));
        }
        engaged |= c.battles.iter().any(|b| b.kind == BattleKind::Engaged);
        peace |= c
            .history
            .iter()
            .any(|v| v.action == genesis_core::StoryAction::Peace);
    }
    assert!(engaged, "offline play never had a fight");
    assert!(peace, "offline play never made peace");
    println!(
        "offline battle kinds={:?}; population={}",
        seen,
        s.population()
    );
    assert!(seen.contains("Approached") && seen.contains("Withdrew") && seen.contains("Fallen"));
    assert!(s.population() >= 12);
    let snap = s.snapshot();
    assert_eq!(Simulation::restore(snap.clone()).unwrap().snapshot(), snap);
}

#[test]
fn new_four_cell_demo_has_visible_combat_and_eventually_peace() {
    let mut s = Simulation::civilization_demo().unwrap();
    for tribe in s.tribes() {
        let warehouse = tribe
            .economy
            .placed
            .iter()
            .find(|p| p.building == Building::Warehouse)
            .unwrap();
        assert_eq!((warehouse.width, warehouse.height), (2, 2));
        for y in warehouse.y..warehouse.y + 2 {
            for x in warehouse.x..warehouse.x + 2 {
                assert_eq!(s.building_at(x, y), Some((tribe.id, *warehouse)));
            }
        }
    }
    let mut approached = false;
    let mut engaged = false;
    let mut peace = false;
    for _ in 0..850 {
        s.step();
        let c = s.civilization().unwrap();
        approached |= c.battles.iter().any(|b| b.kind == BattleKind::Approached);
        engaged |= c.battles.iter().any(|b| b.kind == BattleKind::Engaged);
        peace |= c
            .history
            .iter()
            .any(|v| v.action == genesis_core::StoryAction::Peace);
    }
    // Fighting and negotiated peace still occur. A different valid map can
    // yield a different natural casualty rate; exact casualty outcomes remain
    // covered by the legacy fixture without altering combat mechanics.
    assert!(approached && engaged && peace);
    assert!(s.population() >= 12);
    let snap = s.snapshot();
    assert_eq!(Simulation::restore(snap.clone()).unwrap().snapshot(), snap);
}

#[test]
fn old_v12_civilization_loads_with_neutral_battle_state_and_new_battle_is_not_legacy() {
    // A v12 snapshot must contain the historic two-cell dimensions, not
    // the newly generated four-cell warehouse encoded under an old version.
    let mut value: serde_json::Value = serde_json::from_str(LEGACY_CIVILIZATION).unwrap();
    value["version"] = 12.into();
    for resident in value["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    let c = value["civilization"].as_object_mut().unwrap();
    c.remove("battles");
    for culture in c
        .get_mut("cultures")
        .unwrap()
        .as_object_mut()
        .unwrap()
        .values_mut()
    {
        culture.as_object_mut().unwrap().remove("stance");
        culture.as_object_mut().unwrap().remove("morale");
    }
    let mut s = Simulation::restore(serde_json::from_value(value).unwrap()).unwrap();
    assert!(s.civilization().unwrap().battles.is_empty());
    assert!(s
        .civilization()
        .unwrap()
        .cultures
        .values()
        .all(|c| c.morale == 100 && c.stance == BattleStance::Peaceful));
    assert!(civic(&mut s, 1, CivilizationChoice::Defend));
    let mut snapshot = s.snapshot();
    snapshot.version = 12;
    snapshot.ecology.random = None;
    snapshot.wildlife = None;
    assert!(Simulation::restore(snapshot).is_err());
}

#[test]
fn disabled_battle_rejects_new_guard_actions_but_does_not_break_diplomacy() {
    let mut s = Simulation::civilization_demo().unwrap();
    s.queue(Command::SetCombatEnabled { enabled: false })
        .unwrap();
    s.step();
    assert!(!civic(&mut s, 1, CivilizationChoice::DeclareWar));
    assert!(!civic(&mut s, 1, CivilizationChoice::Defend));
    assert!(civic(&mut s, 1, CivilizationChoice::Pact));
}

#[test]
fn model_peace_changes_existing_hostility_and_clears_fighting_activity() {
    use genesis_core::{Activity, DiplomaticEvent, DiplomaticOrigin, RelationStatus};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .faith = genesis_core::Faith::Sovereignty;
    let mut s = Simulation::restore(snap).unwrap();
    assert!(civic(&mut s, 1, CivilizationChoice::DeclareWar));
    let mut snap = s.snapshot();
    // Both leaders' native civic cooldowns must be complete for mutual peace.
    snap.tick = s.tick() + 100;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .stance = BattleStance::Withdrawing;
    // This is a valid saved moment after the diplomatic cooldown; no model
    // prior decision for tribe 2, so its fresh choice can end the conflict.
    for r in &mut snap.entities {
        if r.combat_duty == CombatDuty::Guard && matches!(r.tribe_id, Some(1 | 2)) {
            r.activity = Activity::Fighting;
        }
    }
    let mut s = Simulation::restore(snap).unwrap();
    assert!(civic(&mut s, 2, CivilizationChoice::Peace));
    assert!(s.diplomatic_intents().iter().any(|i| matches!(
        i.result.as_ref().map(|e| &e.kind),
        Some(EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::Model,
                to: RelationStatus::Neutral,
                ..
            }
        })
    )));
    assert!(s
        .relations()
        .iter()
        .all(|r| r.status != RelationStatus::Hostile));
    assert_eq!(
        s.civilization().unwrap().cultures[&1].stance,
        BattleStance::Peaceful
    );
    assert_eq!(
        s.civilization().unwrap().cultures[&2].stance,
        BattleStance::Peaceful
    );
    let end = s.tick() + 4;
    while s.tick() < end {
        s.step();
    }
    assert!(s
        .residents()
        .iter()
        .all(|r| r.activity != Activity::Fighting));
}

#[test]
fn resource_dispute_needs_native_food_pressure_and_declaration_transfers_nothing() {
    let mut s = Simulation::civilization_demo().unwrap();
    assert!(!decide(
        &mut s,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 2
        }
    ));
    let mut snap = s.snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
    }
    let mut s = Simulation::restore(snap).unwrap();
    let quote = s.food_dispute_quote(1).unwrap();
    assert!(quote.eligible);
    assert_eq!(quote.target, Some(2));
    let mut wrong = Simulation::restore(s.snapshot()).unwrap();
    assert!(
        !decide(
            &mut wrong,
            ModelAction::FoodDispute {
                tribe_id: 1,
                expected_target: 3
            }
        ),
        "native selected neighbour cannot be replaced"
    );

    assert!(decide(
        &mut s,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 2
        }
    ));
    let c = s.civilization().unwrap();
    assert_eq!(c.disputes.pending.len(), 1);
    assert_eq!(c.disputes.pending[0].actor, 1);
    assert_eq!(c.disputes.pending[0].target, 2);
    assert!(c.disputes.history.is_empty());
    let snapshot = s.snapshot();
    assert_eq!(
        Simulation::restore(snapshot.clone()).unwrap().snapshot(),
        snapshot
    );
    let mut old = snapshot;
    old.version = 17;
    old.ecology.random = None;
    old.wildlife = None;
    assert!(Simulation::restore(old).is_err());
}

#[test]
fn real_contact_dispute_is_saved_then_settles_once_with_food_conserved() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    // A synthetic game fixture with existing guard participants in the same
    // playable map; never reads a player world or supplies combat instructions.
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
        if r.combat_duty == CombatDuty::Guard {
            r.x = if r.tribe_id == Some(1) { 28 } else { 29 };
            r.y = 22;
        }
    }
    let mut s = Simulation::restore(snap).unwrap();
    assert!(decide(
        &mut s,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 2
        }
    ));
    assert!(s.civilization().unwrap().disputes.history.is_empty());
    // Actual native game contact must be observed. Keep advancing its ordinary
    // fixed ticks until the bounded game evidence records a difference.
    for _ in 0..60 {
        s.step_with_ai_control([false; 2], &[1, 2, 3]);
        let c = s.civilization().unwrap();
        if c.disputes
            .pending
            .first()
            .is_some_and(|i| i.contacts[0] > i.contacts[1])
        {
            break;
        }
    }
    let pending = s
        .civilization()
        .unwrap()
        .disputes
        .pending
        .first()
        .expect("pending until deadline");
    println!("NATIVE_DISPUTE_CONTACTS {:?}", pending.contacts);
    assert!(
        pending.contacts[0] > pending.contacts[1],
        "fixture must show actual contact advantage"
    );
    assert!(s
        .civilization()
        .unwrap()
        .battles
        .iter()
        .any(|b| b.kind == BattleKind::Engaged && b.actor_tribe == 1 && b.target_tribe == 2));
    let mut snap = s.snapshot();
    // Keep the exact native evidence; shorten only the synthetic test's
    // wait and re-establish current shortage to exercise the settlement.
    snap.tick = pending.expires - 1;
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
        r.combat_duty = CombatDuty::Civilian;
    }
    let mut s = Simulation::restore(snap.clone()).unwrap();
    let mut resumed =
        Simulation::restore(serde_json::from_str(&serde_json::to_string(&snap).unwrap()).unwrap())
            .unwrap();
    assert_eq!(
        s.step_with_ai_control([false; 2], &[1, 2, 3]),
        resumed.step_with_ai_control([false; 2], &[1, 2, 3])
    );
    let c = s.civilization().unwrap();
    assert!(c.disputes.pending.is_empty());
    let result = c.disputes.history.last().unwrap();
    println!("NATIVE_DISPUTE_RESULT {:?}", result);
    assert_eq!(result.outcome, genesis_core::DisputeOutcome::Success);
    assert!(result.transferred > 0 && result.transferred <= 4);
    assert_eq!(
        result.stock_before.iter().sum::<u32>(),
        result.stock_after.iter().sum::<u32>()
    );
    assert!(result.stock_after[1] >= 4);
    assert_eq!(s.snapshot(), resumed.snapshot());
    let mut s = Simulation::restore(s.snapshot()).unwrap();
    s.step_with_ai_control([false; 2], &[1, 2, 3]);
    assert_eq!(s.civilization().unwrap().disputes.history.len(), 1);
}

#[test]
fn v17_native_civilization_and_previous_dual_valley_restore_without_new_disputes() {
    for world in [
        Simulation::civilization_demo().unwrap(),
        Simulation::valley_demo().unwrap(),
    ] {
        let mut old = world.snapshot();
        old.version = 17;
        old.ecology.random = None;
        old.wildlife = None;
        let restored = Simulation::restore(
            serde_json::from_str(&serde_json::to_string(&old).unwrap()).unwrap(),
        )
        .unwrap();
        assert_eq!(world.snapshot(), restored.snapshot());
        assert!(restored
            .civilization()
            .is_none_or(|c| c.disputes.pending.is_empty() && c.disputes.history.is_empty()));
    }
}

#[test]
fn dispute_rejects_forged_evidence_and_rechecks_native_resources_and_expiry() {
    use genesis_core::{DisputeOutcome, DisputeReason};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
        r.combat_duty = CombatDuty::Civilian;
    }
    let mut s = Simulation::restore(snap).unwrap();
    assert!(decide(
        &mut s,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 2
        }
    ));
    let mut base = s.snapshot();
    let expires = base.civilization.as_ref().unwrap().disputes.pending[0].expires;
    base.tick = expires - 1;
    let mut forged = base.clone();
    let i = &mut forged.civilization.as_mut().unwrap().disputes.pending[0];
    i.contacts = [3, 0];
    i.last_evidence_tick = Some(3);
    assert!(Simulation::restore(forged).is_err(), "no native evidence");
    let mut forged = base.clone();
    forged
        .civilization
        .as_mut()
        .unwrap()
        .disputes
        .cooldown_until
        .clear();
    assert!(
        Simulation::restore(forged).is_err(),
        "pending cooldown must persist"
    );
    for (case, expected) in [
        ("none", DisputeReason::NoContact),
        ("relieved", DisputeReason::NoShortage),
        ("empty", DisputeReason::NoTarget),
        ("capacity", DisputeReason::NoRoom),
        ("disabled", DisputeReason::CombatDisabled),
    ] {
        let mut world = base.clone();
        if case == "relieved" {
            world.tribes[0].economy.stock.food = 20;
            for r in &mut world.entities {
                if r.tribe_id == Some(1) {
                    r.hunger = 0;
                    r.food = 6;
                }
            }
        }
        if case == "empty" {
            world.tribes[1].economy.stock.food = 0;
        }
        if case == "capacity" {
            let e = &mut world.tribes[0].economy;
            e.stock.food = 0;
            e.stock.stone = 0;
            e.stock.planks = 0;
            e.stock.wood = e.capacity();
        }
        if case == "disabled" {
            world.combat_enabled = false;
        }
        let mut world = Simulation::restore(world).unwrap();
        world.step_with_ai_control([false; 2], &[1, 2, 3]);
        let r = world
            .civilization()
            .unwrap()
            .disputes
            .history
            .last()
            .unwrap();
        assert_eq!(r.reason, expected, "{case}");
        assert_eq!(r.transferred, 0);
        assert_eq!(r.stock_before, r.stock_after);
        assert_eq!(
            r.outcome,
            if case == "none" {
                DisputeOutcome::Expired
            } else {
                DisputeOutcome::Cancelled
            }
        );
        let mut forged = world.snapshot();
        forged
            .civilization
            .as_mut()
            .unwrap()
            .disputes
            .cooldown_until
            .clear();
        assert!(
            Simulation::restore(forged).is_err(),
            "finished cooldown cannot be dropped"
        );
        let mut forged = world.snapshot();
        let h = &mut forged.civilization.as_mut().unwrap().disputes.history;
        h.push(h[0].clone());
        assert!(
            Simulation::restore(forged).is_err(),
            "duplicate completed intent rejected"
        );
    }
}

#[test]
fn severe_offline_faith_can_choose_dispute_but_external_control_never_inherits_it() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tick = 82; // village 1's existing 100-tick civic opportunity is next
    snap.tribes[0].economy.stock.food = 0;
    // Keep the shortage live throughout the five-turn native agenda; do not
    // manufacture a quote that would be obsolete after nearby harvest.
    for edit in &mut snap.edits {
        if edit.x.abs_diff(20) + edit.y.abs_diff(22) <= 12
            && edit
                .deposit
                .is_some_and(|d| d.resource == genesis_core::Resource::Food)
        {
            edit.deposit = None;
        }
    }
    snap.tribes[1].economy.stock.food = 25;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .faith = genesis_core::Faith::Sovereignty;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 95;
            r.food = 0;
        }
    }
    let mut offline = Simulation::restore(snap.clone()).unwrap();
    let mut external = Simulation::restore(snap).unwrap();
    offline.step();
    external.step_with_ai_control([false; 2], &[1]);
    assert!(offline.civilization().unwrap().disputes.pending.is_empty());
    assert!(offline
        .diplomatic_intents()
        .iter()
        .any(|i| i.action.actor == 1
            && i.trigger == genesis_core::DiplomaticIntentTrigger::FoodDispute));
    assert!(external
        .diplomatic_intents()
        .iter()
        .all(|i| i.action.actor != 1
            || i.trigger != genesis_core::DiplomaticIntentTrigger::FoodDispute));
    for _ in 0..15 {
        offline.step();
        external.step_with_ai_control([false; 2], &[1]);
    }
    assert!(offline
        .civilization()
        .unwrap()
        .disputes
        .pending
        .iter()
        .any(|i| i.actor == 1 && !i.model));
    assert!(external
        .civilization()
        .unwrap()
        .disputes
        .pending
        .iter()
        .all(|i| i.actor != 1));
}
