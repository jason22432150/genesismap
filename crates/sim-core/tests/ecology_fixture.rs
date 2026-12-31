use genesis_core::{
    Command, Deposit, EcologyKind, EcologyStage, EditArea, EditOperation, EventKind, MapEdit,
    Resource, Simulation, Snapshot, Species, Terrain, CHUNK_SIDE, POPULATION_LIMIT,
};

fn natural_sources(sim: &Simulation) -> Vec<(u32, u32, genesis_core::EcologyView)> {
    let mut sources = Vec::new();
    for cy in 0..sim.height().div_ceil(CHUNK_SIDE) {
        for cx in 0..sim.width().div_ceil(CHUNK_SIDE) {
            let stride = CHUNK_SIDE.min(sim.width() - cx * CHUNK_SIDE);
            for (i, slot) in sim.ecology_chunk(cx, cy).into_iter().enumerate() {
                if let Some(view) = slot {
                    let i = i as u32;
                    sources.push((
                        cx * CHUNK_SIDE + i % stride,
                        cy * CHUNK_SIDE + i / stride,
                        view,
                    ));
                }
            }
        }
    }
    sources
}

#[test]
fn new_world_ecology_is_seeded_and_old_save_remains_finite_until_user_enables_it() {
    let mut old = Simulation::with_terrain_generation(
        17,
        65,
        70,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    let finite = Deposit {
        resource: Resource::Wood,
        amount: 37,
    };
    old.edit(MapEdit {
        area: EditArea::Brush {
            x: 4,
            y: 5,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(finite)),
    })
    .unwrap();
    for _ in 0..8 {
        old.step();
    }
    let mut v8 = serde_json::to_value(old.snapshot()).unwrap();
    v8["version"] = serde_json::json!(8);
    for resident in v8["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    v8.as_object_mut().unwrap().remove("ecology");
    let mut imported = Simulation::restore(serde_json::from_value(v8.clone()).unwrap()).unwrap();
    assert!(!imported.ecology_enabled());
    assert!(natural_sources(&imported).is_empty());
    assert_eq!(imported.tile_at(4, 5).unwrap().deposit, Some(finite));
    assert_eq!(imported.snapshot().edits, old.snapshot().edits);
    assert_eq!(imported.tick(), 8);
    assert!(imported.enable_ecology());
    assert!(!imported.enable_ecology());
    assert_eq!(imported.snapshot().ecology.enabled_since, Some(8));
    assert_eq!(imported.tile_at(4, 5).unwrap().deposit, Some(finite));
    assert!(imported.ecology_at(4, 5).is_none());
    assert!(!natural_sources(&imported).is_empty());

    let same = Simulation::with_ecology_generation(
        17,
        65,
        70,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    let other_seed = Simulation::with_ecology_generation(
        18,
        65,
        70,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    assert_eq!(same.ecology_chunk(0, 0), imported.ecology_chunk(0, 0));
    assert_ne!(same.ecology_chunk(0, 0), other_seed.ecology_chunk(0, 0));
    assert_eq!(same.ecology_chunk(2, 2).len(), 6);
    assert!(same.ecology_chunk(u32::MAX, 0).is_empty());
    assert!(same.ecology_at(65, 70).is_none());
    assert!(!same.chunk(0, 0).is_empty());
    assert_eq!(
        same.tile_chunk(0, 0),
        Simulation::with_terrain_generation(
            17,
            65,
            70,
            genesis_core::TerrainGeneration::CoherentBiomesV2
        )
        .unwrap()
        .tile_chunk(0, 0)
    );

    v8["ecology"] = serde_json::json!({"enabled_since":0,"changes":[]});
    assert!(serde_json::from_value::<Snapshot>(v8).is_err());
    let mut missing = serde_json::to_value(imported.snapshot()).unwrap();
    missing.as_object_mut().unwrap().remove("ecology");
    assert!(serde_json::from_value::<Snapshot>(missing).is_err());
}

#[test]
fn ordinary_resident_consumes_real_natural_food_and_replay_preserves_exact_state() {
    let mut sim = Simulation::with_ecology(17, 96, 96).unwrap();
    let sources = natural_sources(&sim);
    for kind in [
        EcologyKind::Tree,
        EcologyKind::Fruit,
        EcologyKind::Wildlife,
        EcologyKind::Stone,
    ] {
        assert!(sources.iter().any(|(_, _, view)| view.kind == kind));
    }
    let (x, y, _) = sources
        .into_iter()
        .find(|(x, y, view)| {
            *x > 12
                && *y > 12
                && view.kind == EcologyKind::Fruit
                && view.stage == EcologyStage::Available
        })
        .expect("naturally ripened fruit away from a map edge");
    sim.queue(Command::SpawnAt {
        species: Species::Human,
        x,
        y,
    })
    .unwrap();
    let mut gathering = None;
    for _ in 0..340 {
        if let Some(gathered) = sim.step().into_iter().find_map(|event| match event.kind {
            EventKind::Gathered {
                x,
                y,
                resource: Resource::Food,
                amount: 1,
                ..
            } => Some((x, y)),
            _ => None,
        }) {
            gathering = Some(gathered);
            break;
        }
    }
    let (gx, gy) = gathering.expect("ordinary resident must actually gather seeded food");
    assert!(sim.tile_at(gx, gy).unwrap().deposit.is_none());
    let harvested = sim.ecology_at(gx, gy).unwrap();
    assert!(matches!(
        harvested.kind,
        EcologyKind::Fruit | EcologyKind::Wildlife
    ));
    assert_eq!(harvested.available, harvested.capacity - 1);
    assert_eq!(sim.snapshot().ecology.changes.len(), 1);

    let json = serde_json::to_vec(&sim.snapshot()).unwrap();
    let mut replay = Simulation::restore(serde_json::from_slice(&json).unwrap()).unwrap();
    for _ in 0..350 {
        assert_eq!(replay.step(), sim.step());
    }
    assert_eq!(replay.snapshot(), sim.snapshot());
}

#[test]
fn actual_camp_masks_ecology_after_restore_without_rewriting_terrain() {
    let mut sim = Simulation::with_ecology(17, 65, 70).unwrap();
    let (x, y, _) = natural_sources(&sim)
        .into_iter()
        .find(|(_, _, view)| view.kind == EcologyKind::Wildlife)
        .unwrap();
    let baseline = sim.tile_at(x, y);
    sim.queue(Command::FoundTribe {
        species: Species::Orc,
        count: 1,
        x,
        y,
    })
    .unwrap();
    assert!(sim
        .step()
        .iter()
        .any(|event| matches!(event.kind, EventKind::TribeFounded { .. })));
    assert_eq!(sim.ecology_at(x, y), None);
    assert_eq!(sim.tile_at(x, y), baseline);
    let replay = Simulation::restore(sim.snapshot()).unwrap();
    assert_eq!(replay.ecology_at(x, y), None);
    assert_eq!(replay.tile_at(x, y), baseline);
}

#[test]
fn maximum_dimensions_have_bounded_local_views_and_no_idle_ecology_records() {
    let mut sim = Simulation::with_ecology(42, 4096, 4096).unwrap();
    for (cx, cy) in [(0, 0), (127, 0), (0, 127), (127, 127)] {
        let cells = sim.ecology_chunk(cx, cy);
        assert_eq!(cells.len(), 1024);
        // A 32² chunk contains 16 8×8 sites
        // of each category: one renewable and one finite stone candidate.
        assert!(cells.iter().flatten().count() <= 32);
    }
    for _ in 0..1000 {
        assert!(sim.step().is_empty());
    }
    let snapshot = sim.snapshot();
    assert!(snapshot.ecology.changes.is_empty());
    assert!(snapshot.edits.is_empty());
    // Independent live animals require persisted native state; the sparse
    // ecology records remain bounded by converted populations, never map area.
    assert!(snapshot.wildlife.as_ref().unwrap().animals.len() <= genesis_core::WILDLIFE_LIMIT);
    assert!(snapshot.ecology.random.as_ref().unwrap().len() <= genesis_core::WILDLIFE_LIMIT);
    assert!(serde_json::to_vec(&snapshot).unwrap().len() < 200_000);
}

#[test]
fn thousand_residents_and_real_food_at_512_square_are_bounded_and_replay_exactly() {
    let mut sim = Simulation::with_ecology(42, 512, 512).unwrap();
    let positions: Vec<_> = (0..512)
        .step_by(5)
        .flat_map(|y| (0..512).step_by(7).map(move |x| (x, y)))
        .filter(|&(x, y)| sim.terrain_at(x, y) != Some(Terrain::River))
        .take(POPULATION_LIMIT)
        .collect();
    for (x, y) in positions {
        sim.queue(Command::SpawnAt {
            species: Species::Human,
            x,
            y,
        })
        .unwrap();
    }
    let spawn_events = sim.step();
    assert_eq!(
        spawn_events
            .iter()
            .filter(|e| matches!(e.kind, EventKind::Spawned { .. }))
            .count(),
        POPULATION_LIMIT
    );
    assert_eq!(sim.population(), POPULATION_LIMIT);
    let mut replay = Simulation::restore(sim.snapshot()).unwrap();
    let mut gathered = 0usize;
    let start = std::time::Instant::now();
    for _ in 0..128 {
        let events = sim.step();
        gathered += events
            .iter()
            .filter(|e| {
                matches!(
                    e.kind,
                    EventKind::Gathered {
                        resource: Resource::Food,
                        ..
                    }
                )
            })
            .count();
        assert_eq!(events, replay.step());
        assert!(sim.population() <= POPULATION_LIMIT);
    }
    assert!(
        gathered > 0,
        "put all thousand residents through actual ecology searches"
    );
    assert!(sim.snapshot().ecology.changes.len() <= gathered);
    assert_eq!(sim.snapshot(), replay.snapshot());
    eprintln!(
        "512² ecology replay: 2 × 128 ticks in {:?}; {gathered} events in original run",
        start.elapsed()
    );
}

#[test]
fn v18_enabled_migration_and_v19_closed_schema_roundtrip() {
    let world = Simulation::with_ecology(17, 96, 96).unwrap();
    let mut old = world.snapshot();
    old.version = 18;
    old.wildlife = None;
    old.ecology.random = None;
    let (x, y, v) = natural_sources(&world)
        .into_iter()
        .find(|(_, _, v)| v.kind == EcologyKind::Fruit && v.available > 0)
        .unwrap();
    old.ecology.changes.push(genesis_core::EcologyChange {
        x,
        y,
        remaining: 0,
        exhausted_at: Some(0),
    });
    let legacy = serde_json::to_string(&old).unwrap();
    let migrated = Simulation::restore(serde_json::from_str(&legacy).unwrap()).unwrap();
    assert!(migrated.ecology_at(x, y).is_none());
    let now = migrated.snapshot();
    assert_eq!(
        now.ecology.random.as_ref().unwrap(),
        &vec![genesis_core::RandomSite {
            x,
            y,
            kind: v.kind,
            remaining: 0
        }]
    );
    assert_eq!(
        Simulation::restore(serde_json::from_str(&serde_json::to_string(&now).unwrap()).unwrap())
            .unwrap()
            .snapshot(),
        now
    );
    let mut forged = now.clone();
    forged.ecology.random = None;
    assert!(serde_json::from_str::<Snapshot>(&serde_json::to_string(&forged).unwrap()).is_err());
    assert!(Simulation::restore(forged).is_err());
    let mut forged = now;
    forged.version = 18;
    forged.wildlife = None;
    assert!(serde_json::from_str::<Snapshot>(&serde_json::to_string(&forged).unwrap()).is_err());
    assert!(Simulation::restore(forged).is_err());
}
