use genesis_core::{
    Command, Deposit, EditArea, EditOperation, EventKind, MapEdit, Rect, Resource, Simulation,
    Species, Terrain,
};

fn setup(distance: u32, food: u16, blocked: bool, count: u32) -> Simulation {
    setup_at(20 + distance, 20, food, blocked, count)
}

fn setup_at(fx: u32, fy: u32, food: u16, blocked: bool, count: u32) -> Simulation {
    let mut sim = Simulation::with_dimensions(42, 64, 64).unwrap();
    let terrain = |x0, y0, x1, y1, t| MapEdit {
        area: EditArea::Rectangle(Rect { x0, y0, x1, y1 }),
        operation: EditOperation::SetTerrain(t),
    };
    sim.edit(terrain(0, 0, 63, 63, Terrain::Grassland)).unwrap();
    if blocked {
        sim.edit(terrain(24, 0, 24, 63, Terrain::River)).unwrap();
    }
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: fx,
            y: fy,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Food,
            amount: food,
        })),
    })
    .unwrap();
    for i in 0..count {
        sim.queue(Command::SpawnAt {
            species: Species::Human,
            x: 20,
            y: 20 + i,
        })
        .unwrap();
    }
    sim.step();
    sim
}

fn run(sim: &mut Simulation, ticks: u32) -> (u32, u32) {
    let mut gathered = 0;
    let mut meals = 0;
    for _ in 0..ticks {
        for event in sim.step() {
            match event.kind {
                EventKind::Gathered {
                    resource: Resource::Food,
                    amount,
                    ..
                } => gathered += u32::from(amount),
                EventKind::Ate { .. } => meals += 1,
                _ => {}
            }
        }
    }
    (gathered, meals)
}

#[test]
fn resident_explores_beyond_original_bfs_radius_and_returns_to_food() {
    for distance in [10, 14, 24] {
        let mut sim = setup(distance, 200, false, 1);
        let (gathered, meals) = run(&mut sim, 400);
        assert_eq!(
            sim.population(),
            1,
            "starved despite a reachable food source {distance} cells away"
        );
        let resident = &sim.residents()[0];
        assert!(resident.health>=70 && meals>=2 && gathered>=meals,"never sustained itself at distance {distance}: health={} meals={meals} gathered={gathered} resident={resident:?}",resident.health);
        let remaining = u32::from(
            sim.tile_at(20 + distance, 20)
                .unwrap()
                .deposit
                .unwrap()
                .amount,
        );
        assert_eq!(remaining + gathered, 200);
        assert_eq!(u32::from(resident.food) + meals, gathered);
    }
}
#[test]
fn river_barrier_does_not_grant_food_or_teleport() {
    let mut sim = setup(8, 200, true, 1);
    let (gathered, meals) = run(&mut sim, 400);
    assert_eq!((sim.population(), gathered, meals), (0, 0, 0));
    assert_eq!(sim.tile_at(28, 20).unwrap().deposit.unwrap().amount, 200);
}
#[test]
fn scarce_food_is_not_duplicated_with_multiple_residents() {
    let mut sim = setup(3, 6, false, 4);
    let (gathered, meals) = run(&mut sim, 600);
    assert_eq!(gathered, 6);
    assert!(meals <= gathered);
    assert_eq!(sim.population(), 0);
    assert_eq!(sim.tile_at(23, 20).unwrap().deposit, None);
}
#[test]
fn adequate_shared_food_keeps_original_residents_alive() {
    let mut sim = setup(3, 200, false, 4);
    let (gathered, meals) = run(&mut sim, 400);
    assert_eq!(sim.residents().iter().filter(|r| r.id <= 4).count(), 4);
    assert!(meals > 4 && gathered >= meals);
    assert_eq!(
        u32::from(sim.tile_at(23, 20).unwrap().deposit.unwrap().amount) + gathered,
        200
    );
}

#[test]
fn nearby_food_in_every_cardinal_direction_is_not_missed_by_one_way_exploration() {
    for (x, y) in [(30, 20), (10, 20), (20, 30), (20, 10)] {
        let mut sim = setup_at(x, y, 200, false, 1);
        let (_, meals) = run(&mut sim, 400);
        assert_eq!(
            sim.population(),
            1,
            "starved with nearby available food at {x},{y}"
        );
        assert!(meals >= 2);
    }
}

#[test]
fn natural_ecology_search_improves_original_resident_survival_at_fixed_seeds() {
    for (seed, baseline) in [(42, 11), (24, 13)] {
        let mut sim = Simulation::with_ecology(seed, 64, 64).unwrap();
        for _ in 0..20 {
            sim.queue(Command::Spawn {
                species: Species::Human,
            })
            .unwrap();
        }
        sim.step();
        run(&mut sim, 400);
        let surviving = sim.residents().iter().filter(|r| r.id <= 20).count();
        assert!(
            surviving > baseline,
            "seed {seed}: survived {surviving}, old {baseline}"
        );
    }
}
#[test]
fn urgent_hunger_does_not_accept_an_external_rest_instead_of_real_nearby_food() {
    use genesis_core::ModelAction;
    let sim = setup(3, 200, false, 1);
    let mut state = sim.snapshot();
    state.tick = 14;
    state.entities[0].age_ticks = 40;
    state.entities[0].hunger = 90;
    state.entities[0].energy = 75;
    let mut sim = Simulation::restore(state).unwrap();
    sim.queue(Command::ModelProposal {
        serial: 1,
        action: ModelAction::Rest { resident_id: 1 },
    })
    .unwrap();
    let events = sim.step();
    assert!(events.iter().any(|event| matches!(
        event.kind,
        EventKind::ModelResolved {
            serial: 1,
            applied: false
        }
    )));
    assert!(events
        .iter()
        .any(|event| matches!(event.kind, EventKind::Moved { id: 1, .. })));
}
