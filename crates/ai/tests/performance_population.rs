//! Repeatable native CPU simulation + local scheduler workload; not an FPS or GPU test.
use genesis_ai::{AgentConfig, AgentId, PerformancePreset, Scheduler};
use genesis_core::{
    Command, Deposit, DiplomaticAction, DiplomaticKind, EditArea, EditOperation, MapEdit, Rect,
    Resource, Simulation, Snapshot, Species, Terrain,
};
use std::time::{Duration, Instant};

fn fixture(population: u16) -> Simulation {
    let mut sim = Simulation::new(42);
    let area = EditArea::Rectangle(Rect {
        x0: 0,
        y0: 0,
        x1: 127,
        y1: 63,
    });
    sim.edit(MapEdit {
        area,
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    for n in 0..population / 50 {
        let (x, y) = (4 + u32::from(n % 8) * 14, 6 + u32::from(n / 8) * 18);
        for (dx, dy, resource) in [
            (1, 0, Resource::Stone),
            (0, 1, Resource::Wood),
            (0, 2, Resource::Food),
            (1, 1, Resource::Food),
        ] {
            sim.edit(MapEdit {
                area: EditArea::Brush {
                    x: x + dx,
                    y: y + dy,
                    radius: 0,
                },
                operation: EditOperation::SetDeposit(Some(Deposit {
                    resource,
                    amount: 700,
                })),
            })
            .unwrap();
        }
        sim.queue(Command::FoundTribe {
            species: if n % 2 == 0 {
                Species::Human
            } else {
                Species::Elf
            },
            count: 50,
            x,
            y,
        })
        .unwrap();
    }
    sim.queue(Command::SetCombatEnabled { enabled: true })
        .unwrap();
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::DeclareWar,
        },
    })
    .unwrap();
    sim.step();
    assert_eq!(
        (sim.width(), sim.height(), sim.population()),
        (512, 512, usize::from(population))
    );
    sim
}

const PRESETS: [PerformancePreset; 3] = [
    PerformancePreset::Low,
    PerformancePreset::Balanced,
    PerformancePreset::High,
];

fn percentile(times: &[Duration], n: usize) -> f64 {
    times[(times.len() - 1) * n / 100].as_secs_f64() * 1000.
}

fn exercise(
    initial: u16,
    ticks: u64,
    preset: PerformancePreset,
    measure: bool,
) -> (Snapshot, usize) {
    let mut sim = fixture(initial);
    let mut scheduler = Scheduler::new();
    scheduler.set_performance_preset(preset);
    assert_eq!(scheduler.performance_preset(), preset);
    let start_tick = sim.tick();
    let initial_snapshot = sim.snapshot();
    assert_eq!(initial_snapshot.entities.len(), usize::from(initial));
    assert!(initial_snapshot.combat_enabled);
    assert!(!initial_snapshot.relations.is_empty());
    assert_eq!(initial_snapshot.tribes.len(), usize::from(initial / 50));
    for tribe in sim.tribes() {
        // Only local rules; no model profile, worker, HTTP client or network.
        scheduler
            .configure(AgentConfig::local(AgentId::Tribe(tribe.id)))
            .unwrap();
    }
    let mut times = Vec::with_capacity(ticks as usize);
    let mut events = 0;
    for n in 0..ticks {
        let start = Instant::now();
        let emitted = sim.step();
        scheduler.notify_events(&sim, &emitted);
        let requests = scheduler.poll_with_reserved_workers(&sim, n * 100, 0);
        if measure {
            times.push(start.elapsed());
        }
        assert!(
            requests.is_empty(),
            "local-only workload must not dispatch inference"
        );
        events += emitted.len();
    }
    assert_eq!(scheduler.total_attempts(), 0);
    assert_eq!(sim.tick(), start_tick + ticks);
    assert!(events > 0, "nontrivial populated simulation must advance");
    let end = sim.snapshot();
    assert!(end.combat_enabled);
    assert_eq!((end.width, end.height), (512, 512));
    assert_eq!(end.seed, initial_snapshot.seed);
    if measure {
        times.sort_unstable();
        println!("GENESIS_AI_POPULATION_METRIC preset={preset:?} initial={initial} final={} ticks={ticks} events={events} attempts=0 p50_ms={:.3} p95_ms={:.3} max_ms={:.3}", sim.population(), percentile(&times,50), percentile(&times,95), percentile(&times,100));
    }
    (end, events)
}

fn verify_equivalence(ticks: u64, measure: bool) {
    for initial in [100, 500, 1000] {
        let expected = exercise(initial, ticks, PRESETS[0], measure);
        for preset in PRESETS.into_iter().skip(1) {
            let actual = exercise(initial, ticks, preset, measure);
            // Avoid dumping a 512x512 snapshot into failed test logs.
            assert!(
                actual.0 == expected.0,
                "same-seed snapshot differed: {initial} residents, {ticks} ticks, {preset:?}"
            );
            assert_eq!(actual.1, expected.1, "event count differed for {preset:?}");
        }
        println!("GENESIS_AI_POPULATION_EQUIVALENCE_OK initial={initial} ticks={ticks} presets=3");
    }
}

#[test]
fn offline_presets_preserve_populated_world() {
    verify_equivalence(24, false);
}

#[cfg(not(debug_assertions))]
#[test]
#[ignore = "explicit release-only native CPU measurements, including 1000 residents"]
fn measure_offline_population_presets() {
    verify_equivalence(300, true);
}
