use genesis_core::{
    Building, CombatDuty, IndustryEventKind, MapPreset, Scenario, Simulation, Species, VillageSpec,
    WorldSetup,
};

fn world() -> Simulation {
    Simulation::configured_playable_world(&WorldSetup {
        scenario: Scenario::Civilization,
        map: MapPreset::Plain,
        seed: 31,
        width: 80,
        height: 64,
        villages: [Species::Human, Species::Elf, Species::Dwarf]
            .into_iter()
            .map(|species| VillageSpec { species, count: 8 })
            .collect(),
    })
    .unwrap()
}

#[test]
fn buildings_age_and_a_real_resident_repairs_with_paid_materials() {
    let mut sim = world();
    for _ in 0..24 {
        sim.step();
    }
    let mut snapshot = sim.snapshot();
    let town = snapshot
        .economic_development
        .as_mut()
        .unwrap()
        .towns
        .get_mut(&1)
        .unwrap();
    let condition = town
        .building_conditions
        .iter_mut()
        .find(|b| b.building == Building::Settlement)
        .expect("physical building condition");
    let p = condition.position;
    assert!(condition.durability <= 100);
    condition.durability = 45;
    let t = &mut snapshot.tribes[0];
    t.economy.stock.wood = 24;
    t.economy.stock.stone = 20;
    t.economy.stock.food = 20;
    t.economy.stock.planks = 5;
    for r in &mut snapshot.entities {
        if r.tribe_id == Some(1) {
            r.x = p.0;
            r.y = p.1;
            r.age_ticks = 100;
            r.food = 16;
            r.hunger = 0;
            r.energy = 100;
            r.combat_duty = CombatDuty::Civilian;
        }
    }
    let mut sim = Simulation::restore(snapshot).unwrap();
    for _ in 0..240 {
        sim.step();
        let d = sim.economic_development().unwrap();
        if d.history.iter().any(|e| {
            e.tribe == 1
                && e.kind == IndustryEventKind::BuildingRepaired
                && e.position == p
                && e.worker.is_some()
        }) {
            assert!(d.towns[&1]
                .building_conditions
                .iter()
                .any(|b| b.position == p && b.durability > 45));
            assert_eq!(
                Simulation::restore(sim.snapshot()).unwrap().snapshot(),
                sim.snapshot()
            );
            return;
        }
    }
    panic!("actual resident must perform a payable repair");
}

#[test]
fn demolition_cannot_destroy_a_camp_or_discard_warehouse_stock() {
    let mut snap = world().snapshot();
    let t = &mut snap.tribes[0];
    let settlement = t
        .economy
        .placed
        .iter()
        .find(|b| b.building == Building::Settlement)
        .unwrap();
    let camp = (settlement.x, settlement.y);
    let warehouse = t
        .economy
        .placed
        .iter()
        .find(|b| b.building == Building::Warehouse)
        .unwrap();
    let storage = (warehouse.x, warehouse.y);
    t.economy.stock.food = 60;
    t.economy.stock.wood = 0;
    t.economy.stock.stone = 0;
    t.economy.stock.planks = 0;
    let mut sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    assert!(sim.demolish_economic_building(1, camp.0, camp.1).is_err());
    assert!(sim
        .demolish_economic_building(1, storage.0, storage.1)
        .is_err());
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn empty_safe_warehouse_demolition_removes_real_footprint_without_losing_stock() {
    let mut snap = world().snapshot();
    let t = &mut snap.tribes[0];
    t.economy.nation = None;
    let warehouse = *t
        .economy
        .placed
        .iter()
        .find(|b| b.building == Building::Warehouse)
        .unwrap();
    t.economy.stock.food = 12;
    t.economy.stock.wood = 3;
    t.economy.stock.stone = 3;
    t.economy.stock.planks = 0;
    let stock = t.economy.stock;
    for r in &mut snap.entities {
        if warehouse.contains(r.x, r.y) {
            r.x = t.x;
            r.y = t.y;
        }
    }
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(sim
        .demolish_economic_building(1, warehouse.x, warehouse.y)
        .is_ok());
    assert_eq!(sim.tribes()[0].economy.stock, stock);
    assert!(!sim.tribes()[0].economy.warehouse);
    assert!(sim.building_at(warehouse.x, warehouse.y).is_none());
    assert!(sim
        .economic_development()
        .unwrap()
        .history
        .iter()
        .any(|e| e.kind == IndustryEventKind::BuildingDemolished));
    assert_eq!(
        Simulation::restore(sim.snapshot()).unwrap().snapshot(),
        sim.snapshot()
    );
}

#[test]
fn a_building_ages_over_native_ticks_not_render_frames() {
    let mut sim = world();
    for _ in 0..24 {
        sim.step();
    }
    let before = sim.economic_development().unwrap().towns[&1]
        .building_conditions
        .iter()
        .find(|b| b.building == Building::Settlement)
        .copied()
        .unwrap();
    for _ in 0..140 {
        sim.step();
        let after = sim.economic_development().unwrap().towns[&1]
            .building_conditions
            .iter()
            .find(|b| b.position == before.position)
            .unwrap();
        if after.last_wear_tick > before.last_wear_tick {
            assert!(after.durability < before.durability);
            return;
        }
    }
    panic!("building must age on native world time");
}

#[test]
fn structural_reinforcement_consumes_real_planks_and_stone() {
    let mut sim = world();
    for _ in 0..24 {
        sim.step();
    }
    let mut snap = sim.snapshot();
    let d = snap.economic_development.as_mut().unwrap();
    let market = d.commerce.towns.entry(1).or_default();
    market.completed_trades = 2;
    let condition = d.towns[&1]
        .building_conditions
        .iter()
        .find(|b| b.building == Building::Settlement)
        .unwrap();
    let p = condition.position;
    let t = &mut snap.tribes[0];
    t.economy.workshop = true;
    t.economy.stock.wood = 24;
    t.economy.stock.stone = 20;
    t.economy.stock.food = 12;
    t.economy.stock.planks = 15;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.x = p.0;
            r.y = p.1;
            r.age_ticks = 100;
            r.food = 16;
            r.hunger = 0;
            r.energy = 100;
            r.combat_duty = CombatDuty::Civilian;
        }
    }
    let mut sim = Simulation::restore(snap).unwrap();
    for _ in 0..100 {
        sim.step();
        let d = sim.economic_development().unwrap();
        if let Some(c) = d.towns[&1]
            .building_conditions
            .iter()
            .find(|b| b.position == p && b.level == 2)
        {
            assert_eq!((c.planks_spent, c.stone_spent), (3, 2));
            assert!(d
                .history
                .iter()
                .any(|e| e.kind == IndustryEventKind::BuildingReinforced
                    && e.position == p
                    && e.worker.is_some()));
            return;
        }
    }
    panic!("established workshop should reinforce its actual settlement");
}

#[test]
fn v23_migrates_without_conditions_and_v24_cannot_be_disguised_as_v23() {
    let mut sim = world();
    let mut old = sim.snapshot();
    old.version = 23;
    assert_eq!(genesis_core::SNAPSHOT_VERSION, 24);
    let mut restored =
        Simulation::restore(serde_json::from_str(&serde_json::to_string(&old).unwrap()).unwrap())
            .unwrap();
    for _ in 0..24 {
        sim.step();
        restored.step();
    }
    assert_eq!(sim.snapshot(), restored.snapshot());
    let mut forged = sim.snapshot();
    assert!(forged
        .economic_development
        .as_ref()
        .unwrap()
        .towns
        .values()
        .any(|t| !t.building_conditions.is_empty()));
    forged.version = 23;
    assert!(Simulation::restore(forged.clone()).is_err());
    assert!(serde_json::from_str::<genesis_core::Snapshot>(
        &serde_json::to_string(&forged).unwrap()
    )
    .is_err());
}
