use genesis_core::{
    EcologyKind, EditArea, EditOperation, MapEdit, Rect, Simulation, Snapshot, Terrain,
    TerrainGeneration, SNAPSHOT_VERSION,
};

fn flat(richer: bool) -> Simulation {
    let mut sim =
        Simulation::with_terrain_generation(587, 64, 64, TerrainGeneration::CoherentBiomesV2)
            .unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 63,
            y1: 63,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    if richer {
        assert!(sim.enable_richer_ecology());
    } else {
        assert!(sim.enable_ecology());
    }
    sim
}

#[test]
fn richer_profile_adds_one_independent_fruit_per_region_without_replacing_legacy_sources() {
    let legacy = flat(false);
    let rich = flat(true);
    assert!(!legacy.richer_ecology_enabled());
    assert!(rich.richer_ecology_enabled());
    let mut extra = 0;
    for y in 0..64 {
        for x in 0..64 {
            let old = legacy.ecology_at(x, y);
            let new = rich.ecology_at(x, y);
            if old.is_some() {
                assert_eq!(new, old, "legacy coordinate {x},{y} changed");
            } else if let Some(new) = new {
                assert_eq!(new.kind, EcologyKind::Fruit);
                extra += 1;
            }
        }
    }
    assert_eq!(extra, 64);
    assert!(rich.snapshot().ecology.profile.is_some());
    assert!(rich.snapshot().ecology.extra_fruit.is_some());
    assert_eq!(SNAPSHOT_VERSION, 21);
}

#[test]
fn old_v20_profile_is_preserved_and_new_fields_rejected() {
    let mut original = flat(false);
    let mut v20 = original.snapshot();
    v20.version = 20;
    let mut old = Simulation::restore(v20).unwrap();
    assert!(!old.richer_ecology_enabled());
    assert!(!old.enable_richer_ecology());
    for _ in 0..180 {
        assert_eq!(old.step(), original.step());
    }
    assert_eq!(old.snapshot(), original.snapshot());

    let rich = flat(true);
    let mut forged = rich.snapshot();
    forged.version = 20;
    assert!(Simulation::restore(forged.clone()).is_err());
    assert!(serde_json::from_value::<Snapshot>(serde_json::to_value(forged).unwrap()).is_err());
    assert_eq!(
        Simulation::restore(rich.snapshot()).unwrap().snapshot(),
        rich.snapshot()
    );
    let mut incomplete = rich.snapshot();
    incomplete.ecology.extra_fruit = None;
    assert!(Simulation::restore(incomplete).is_err());

    let mut restored_fresh =
        Simulation::restore(Simulation::with_dimensions(7, 64, 64).unwrap().snapshot()).unwrap();
    assert!(
        !restored_fresh.enable_richer_ecology(),
        "restored tick-zero old world is not a new world"
    );
}

#[test]
fn richer_cannot_claim_late_activation_but_legacy_can() {
    let mut rich = flat(true);
    rich.step();
    let mut forged = rich.snapshot();
    forged.ecology.enabled_since = Some(1);
    assert!(Simulation::restore(forged.clone()).is_err());
    assert!(serde_json::from_value::<Snapshot>(serde_json::to_value(forged).unwrap()).is_err());
    let mut late = Simulation::with_dimensions(5, 64, 64).unwrap();
    late.step();
    assert!(!late.enable_richer_ecology());
    assert!(late.enable_ecology());
    assert!(
        Simulation::restore(late.snapshot()).is_ok(),
        "legacy late ecology remains valid"
    );
}

fn wildlife_scene(seed: u64, richer: bool) -> Simulation {
    let mut sim =
        Simulation::with_terrain_generation(seed, 128, 128, TerrainGeneration::CoherentBiomesV2)
            .unwrap();
    for (x0, x1, terrain) in [(0, 63, Terrain::Grassland), (64, 127, Terrain::River)] {
        sim.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0,
                y0: 0,
                x1,
                y1: 127,
            }),
            operation: EditOperation::SetTerrain(terrain),
        })
        .unwrap();
    }
    if richer {
        assert!(sim.enable_richer_ecology());
    } else {
        assert!(sim.enable_ecology());
    }
    sim
}

#[test]
fn richer_wildlife_early_land_and_water_population_increases_without_changing_caps() {
    use genesis_core::AnimalSpecies;
    let mut totals = [[0usize; 2]; 2];
    for seed in [17, 28, 42, 587] {
        for (i, richer) in [false, true].into_iter().enumerate() {
            let mut sim = wildlife_scene(seed, richer);
            for _ in 0..50 {
                sim.step();
            }
            let animals = &sim.wildlife().unwrap().animals;
            let fish = animals
                .iter()
                .filter(|a| a.species == AnimalSpecies::Fish)
                .count();
            let land = animals.len() - fish;
            totals[i][0] += land;
            totals[i][1] += fish;
            assert!(animals.len() <= 512 && fish <= 128 && land <= 384);
            assert!(animals
                .iter()
                .all(|a| a.health == a.max_health && a.health > 0));
            assert_eq!(
                animals
                    .iter()
                    .map(|a| (a.x, a.y))
                    .collect::<std::collections::BTreeSet<_>>()
                    .len(),
                animals.len()
            );
            assert!(
                sim.wildlife().unwrap().events.is_empty(),
                "no residents, no harvest event or food claim"
            );
            let mut restored = Simulation::restore(sim.snapshot()).unwrap();
            for _ in 0..20 {
                assert_eq!(sim.step(), restored.step());
            }
            assert_eq!(sim.snapshot(), restored.snapshot());
        }
    }
    println!("GENESIS_RICHER_WILDLIFE_50_TICKS four_seed_totals legacy land={} fish={} richer land={} fish={}",totals[0][0],totals[0][1],totals[1][0],totals[1][1]);
    assert!(totals[1][0] > totals[0][0] && totals[1][1] > totals[0][1]);
}
