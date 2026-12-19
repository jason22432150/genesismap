//! Repeatable fixed-tick gameplay workload, not a rendering/FPS benchmark.
use genesis_core::{
    Command, Deposit, DiplomaticAction, DiplomaticKind, EditArea, EditOperation, MapEdit, Rect,
    Resource, Simulation, Species, Terrain,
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

fn percentile(times: &[Duration], n: usize) -> f64 {
    times[(times.len() - 1) * n / 100].as_secs_f64() * 1000.
}

#[test]
#[ignore = "invoked explicitly in release by Foundation; reports wall-clock measurements"]
fn measure_playable_tick_workload() {
    for population in [100, 1000] {
        let mut sim = fixture(population);
        let mut times = Vec::with_capacity(300);
        let mut events = 0;
        for _ in 0..300 {
            let start = Instant::now();
            let events_this_tick = sim.step();
            times.push(start.elapsed());
            events += events_this_tick.len();
        }
        assert!(events > 100, "nontrivial populated simulation");
        assert!(sim.population() <= 1000);
        times.sort_unstable();
        println!("GENESIS_TICK_METRIC 512x512 initial={population} final={} ticks={} events={events} p50_ms={:.3} p95_ms={:.3} max_ms={:.3}",sim.population(),times.len(),percentile(&times,50),percentile(&times,95),percentile(&times,100));
    }
}
