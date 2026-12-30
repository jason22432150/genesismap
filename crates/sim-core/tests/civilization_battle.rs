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
    s.step()
        .iter()
        .any(|e| matches!(e.kind, EventKind::ModelResolved { applied: true, .. }))
}
fn civic(s: &mut Simulation, tribe_id: u64, choice: CivilizationChoice) -> bool {
    decide(s, ModelAction::Civilization { tribe_id, choice })
}
#[test]
fn actual_model_battle_has_guard_contact_and_civilian_safety() {
    let mut s = Simulation::civilization_demo().unwrap();
    // Actual existing game health system, with nearby initially healthy guards.
    let mut snap = s.snapshot();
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
    let mut s = Simulation::civilization_demo().unwrap();
    assert!(civic(&mut s, 1, CivilizationChoice::DeclareWar));
    let mut snap = s.snapshot();
    snap.tick = 64;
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
    s.queue(Command::ModelProposal {
        serial: 9,
        action: ModelAction::Civilization {
            tribe_id: 2,
            choice: CivilizationChoice::Peace,
        },
    })
    .unwrap();
    let event = s.step();
    assert!(event.iter().any(|e| matches!(
        e.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::Model,
                to: RelationStatus::Neutral,
                ..
            }
        }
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
