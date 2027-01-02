use genesis_core::{
    Command, EditArea, EditOperation, MapEdit, MapPreset, Rect, Scenario, Simulation, Species,
    Terrain, VillageSpec, WorldSetup,
};

#[test]
fn native_1000_resident_economy_remains_bounded_and_conserves_currency() {
    let mut sim = Simulation::with_dimensions(31, 128, 96).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 127,
            y1: 95,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    assert!(sim.enable_richer_ecology());
    assert!(sim.enable_economic_development());
    for i in 0..20 {
        sim.queue(Command::FoundTribe {
            species: Species::Human,
            count: 50,
            x: 10 + (i % 5) * 20,
            y: 10 + (i / 5) * 20,
        })
        .unwrap();
    }
    sim.step();
    let mut snapshot = sim.snapshot();
    assert_eq!(snapshot.entities.len(), 1000);
    for t in &mut snapshot.tribes {
        t.economy.settlement = true;
        t.economy.warehouse = true;
        t.economy.workshop = true;
        t.economy.stock.food = 40;
        t.economy.stock.wood = 20;
        t.economy.stock.stone = 20;
        t.economy.stock.planks = 8;
    }
    for r in &mut snapshot.entities {
        r.age_ticks = 100;
        r.food = 16;
        r.hunger = 0;
        r.energy = 100;
    }
    let mut sim = Simulation::restore(snapshot).unwrap();
    let mut timings = Vec::new();
    for _ in 0..200 {
        let start = std::time::Instant::now();
        sim.step();
        timings.push(start.elapsed().as_micros());
        let economy = sim.economic_development().unwrap();
        assert!(sim.population() <= 1000);
        assert!(economy.commerce.money_conserved());
        assert!(economy.commerce.roads().len() <= 2048);
        assert!(economy.commerce.shipments.len() <= 32);
        assert!(economy
            .commerce
            .towns
            .values()
            .all(|t| t.organizations.len() <= 3));
    }
    timings.sort_unstable();
    println!(
        "ECONOMY_CAP_TEST residents={} villages={} ticks=200 p95_us={} max_us={}",
        sim.population(),
        sim.tribes().len(),
        timings[189],
        timings[199]
    );
    assert_eq!(
        Simulation::restore(sim.snapshot()).unwrap().snapshot(),
        sim.snapshot()
    );
}

#[test]
fn autonomous_economy_survives_and_preserves_ledgers_across_real_new_worlds() {
    for seed in [31, 88, 427] {
        let mut sim = Simulation::configured_playable_world(&WorldSetup {
            scenario: Scenario::Civilization,
            map: MapPreset::Plain,
            seed,
            width: 80,
            height: 64,
            villages: [Species::Human, Species::Elf, Species::Dwarf]
                .into_iter()
                .map(|species| VillageSpec { species, count: 12 })
                .collect(),
        })
        .unwrap();
        let initial = sim.population();
        let mut crops = 0u64;
        for _ in 0..600 {
            sim.step();
            let d = sim.economic_development().unwrap();
            assert!(d.commerce.money_conserved());
            assert!(sim.population() <= 1000);
            crops = crops.max(d.towns.values().map(|t| t.harvested_food).sum());
        }
        let d = sim.economic_development().unwrap();
        assert!(sim.population() > 0, "seed {seed} lost every resident");
        assert!(crops > 0, "seed {seed} never harvested crops");
        assert!(
            d.commerce.towns.values().any(|t| t.completed_trades > 0),
            "seed {seed} never completed an autonomous trade"
        );
        assert!(
            !d.commerce.roads().is_empty(),
            "seed {seed} never built trade roads"
        );
        assert!(
            d.commerce
                .towns
                .values()
                .any(|t| !t.organizations.is_empty()),
            "seed {seed} never founded an organization"
        );
        println!("ECONOMY_EVOLUTION seed={seed} start={initial} survivors={} harvested={crops} trades={} roads={} institutions={}",
            sim.population(),d.commerce.towns.values().map(|t|t.completed_trades).sum::<u64>(),d.commerce.roads().len(),
            d.commerce.towns.values().map(|t|t.organizations.len()).sum::<usize>());
        println!(
            "ECONOMY_END seed={seed} tribes={:?} market_events={:?}",
            sim.tribes()
                .iter()
                .map(|t| (
                    t.id,
                    t.economy.stock,
                    t.economy.warehouse,
                    t.economy.nation.is_some()
                ))
                .collect::<Vec<_>>(),
            d.commerce
                .history
                .iter()
                .map(|e| e.kind)
                .collect::<Vec<_>>()
        );
        assert_eq!(
            Simulation::restore(sim.snapshot()).unwrap().snapshot(),
            sim.snapshot()
        );
    }
}
