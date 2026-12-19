use genesis_core::{
    Command, EventKind, Rejection, Simulation, Snapshot, Species, Terrain, CHUNK_SIDE,
    DEFAULT_SIDE, POPULATION_LIMIT, QUEUE_LIMIT,
};

fn spawn() -> Command {
    Command::Spawn {
        species: Species::Human,
    }
}

#[test]
fn deterministic_fifo_ticks_and_known_seed_vector() {
    let mut a = Simulation::new(42);
    for command in [
        spawn(),
        Command::Spawn {
            species: Species::Orc,
        },
    ] {
        a.queue(command).unwrap();
    }
    assert_eq!(a.population(), 0);
    let mut b = Simulation::restore(a.snapshot()).unwrap();
    let events = a.step();
    assert_eq!(events, b.step());
    assert_eq!(events[0].tick, 1);
    assert_eq!(events[1].kind, EventKind::Spawned { id: 2 });
    let snap = a.snapshot();
    assert_eq!(snap, b.snapshot());
    assert_eq!((snap.entities[0].x, snap.entities[0].y), (149, 259));
    assert_eq!((snap.entities[1].x, snap.entities[1].y), (338, 404));
    assert!(a.step().is_empty());
    assert_eq!(a.tick(), 2);
}

#[test]
fn saved_pending_actions_and_rng_continue_exactly() {
    let mut original = Simulation::new(7);
    original.queue(spawn()).unwrap();
    original.step();
    original.queue(spawn()).unwrap();
    original
        .queue(Command::Paint {
            x: 35,
            y: 37,
            terrain: Terrain::Mana,
        })
        .unwrap();
    let bytes = serde_json::to_vec(&original.snapshot()).unwrap();
    let mut restored = Simulation::restore(serde_json::from_slice(&bytes).unwrap()).unwrap();
    assert_eq!(original.step(), restored.step());
    assert_eq!(
        serde_json::to_vec(&original.snapshot()).unwrap(),
        serde_json::to_vec(&restored.snapshot()).unwrap()
    );
}

#[test]
fn cap_checked_at_tick_boundary_and_reject_does_not_advance_rng() {
    let mut sim = Simulation::new(3);
    for _ in 0..POPULATION_LIMIT {
        sim.queue(spawn()).unwrap();
    }
    assert_eq!(sim.step().len(), POPULATION_LIMIT);
    let full = sim.snapshot();
    sim.queue(spawn()).unwrap();
    assert_eq!(
        sim.step()[0].kind,
        EventKind::Rejected {
            reason: Rejection::PopulationLimit
        }
    );
    assert_eq!(sim.population(), POPULATION_LIMIT);
    assert_eq!(sim.snapshot().rng_state, full.rng_state);
}

#[test]
fn map_is_lazy_and_updates_are_local_and_reversible() {
    let mut sim = Simulation::new(9);
    assert!(sim.snapshot().edits.is_empty());
    let chunk = sim.chunk(15, 15);
    assert_eq!(chunk.len(), (CHUNK_SIDE * CHUNK_SIDE) as usize);
    let before = sim.terrain_at(511, 511).unwrap();
    let changed = if before == Terrain::Mana {
        Terrain::River
    } else {
        Terrain::Mana
    };
    sim.queue(Command::Paint {
        x: 511,
        y: 511,
        terrain: changed,
    })
    .unwrap();
    assert_eq!(sim.terrain_at(511, 511), Some(before));
    sim.step();
    assert_eq!(sim.terrain_at(511, 511), Some(changed));
    assert_eq!(sim.snapshot().edits.len(), 1);
    assert_eq!(
        chunk
            .iter()
            .zip(sim.chunk(15, 15))
            .filter(|(a, b)| **a != *b)
            .count(),
        1
    );
    sim.queue(Command::Paint {
        x: 511,
        y: 511,
        terrain: before,
    })
    .unwrap();
    sim.step();
    assert!(sim.snapshot().edits.is_empty());
    assert!(sim.chunk(u32::MAX, 0).is_empty());
    assert_eq!(sim.terrain_at(DEFAULT_SIDE, 0), None);
    sim.queue(Command::Paint {
        x: 0,
        y: u32::MAX,
        terrain: changed,
    })
    .unwrap();
    assert_eq!(
        sim.step()[0].kind,
        EventKind::Rejected {
            reason: Rejection::OutsideMap
        }
    );
    assert!(sim.snapshot().edits.is_empty());
}

#[test]
fn fixture_spans_all_seven_terrains_and_multiple_seeds_differ() {
    let a = Simulation::new(1);
    let b = Simulation::new(2);
    let chunks: Vec<_> = (0..16)
        .flat_map(|cy| {
            (0..16).flat_map({
                let a = &a;
                move |cx| a.chunk(cx, cy)
            })
        })
        .collect();
    for terrain in [
        Terrain::Grassland,
        Terrain::Forest,
        Terrain::Mountain,
        Terrain::River,
        Terrain::Desert,
        Terrain::Snow,
        Terrain::Mana,
    ] {
        assert!(chunks.contains(&terrain));
    }
    assert_ne!(a.chunk(0, 0), b.chunk(0, 0));
}

#[test]
fn schema_and_command_validation_is_fail_closed() {
    let mut s = Simulation::new(0);
    s.queue(spawn()).unwrap();
    s.step();
    let valid = s.snapshot();
    for mutate in [
        (|s: &mut Snapshot| s.version += 1) as fn(&mut Snapshot),
        |s| s.entities[0].id = 100,
        |s| s.entities[0].x = s.width,
        |s| s.height = 0,
        |s| s.pending = vec![spawn(); QUEUE_LIMIT + 1],
        |s| {
            s.tick = u64::MAX;
            s.pending.push(spawn());
        },
    ] {
        let mut invalid = valid.clone();
        mutate(&mut invalid);
        assert!(Simulation::restore(invalid).is_err());
    }
    assert!(serde_json::from_str::<Command>(r#"{"type":"unknown"}"#).is_err());
    assert!(
        serde_json::from_str::<Command>(r#"{"type":"spawn","species":"human","extra":true}"#)
            .is_err()
    );
    for _ in 0..QUEUE_LIMIT {
        s.queue(spawn()).unwrap();
    }
    assert!(s.queue(spawn()).is_err());
}

#[test]
fn headless_binary_runs_and_rejects_invalid_arguments() {
    use std::process::Command as Process;
    let output = Process::new(env!("CARGO_BIN_EXE_genesis-core"))
        .args(["--seed", "42", "--ticks", "20", "--population", "2"])
        .output()
        .unwrap();
    assert!(output.status.success());
    let world: Snapshot = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!((world.seed, world.tick, world.entities.len()), (42, 20, 2));
    assert!(Simulation::restore(world).is_ok());
    let output = Process::new(env!("CARGO_BIN_EXE_genesis-core"))
        .args(["--population", "1001"])
        .output()
        .unwrap();
    assert!(!output.status.success());
}
