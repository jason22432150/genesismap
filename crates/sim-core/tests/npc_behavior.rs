use genesis_core::{
    Command, Deposit, EditArea, EditOperation, EventKind, MapEdit, Resource, Simulation, Species,
    Terrain,
};

fn origin(operation: EditOperation) -> MapEdit {
    MapEdit {
        area: EditArea::Brush {
            x: 0,
            y: 0,
            radius: 0,
        },
        operation,
    }
}

fn one_resident(food: u16) -> Simulation {
    let mut sim = Simulation::with_dimensions(0, 1, 1).unwrap();
    sim.edit(origin(EditOperation::SetTerrain(Terrain::Grassland)))
        .unwrap();
    if food != 0 {
        sim.edit(origin(EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Food,
            amount: food,
        }))))
        .unwrap();
    }
    sim.queue(Command::Spawn {
        species: Species::Human,
    })
    .unwrap();
    sim.step();
    assert_eq!(sim.population(), 1);
    sim
}

#[test]
fn stocked_resident_gathers_eats_and_rests_for_hundreds_of_ticks() {
    let mut sim = one_resident(50);
    let mut gathered = 0_u16;
    let mut meals = 0_u16;
    let mut rests = 0;
    for _ in 0..600 {
        for event in sim.step() {
            match event.kind {
                EventKind::Gathered {
                    amount,
                    resource: Resource::Food,
                    ..
                } => gathered += amount,
                EventKind::Ate { .. } => meals += 1,
                EventKind::Rested { .. } => rests += 1,
                _ => {}
            }
        }
    }
    assert_eq!(sim.population(), 1);
    let resident = &sim.residents()[0];
    assert!(resident.health >= 70);
    assert!(gathered > 2 && meals > 2 && rests > 0);
    assert_eq!(
        sim.tile_at(0, 0).unwrap().deposit.unwrap().amount + gathered,
        50
    );
    assert_eq!(resident.food + meals, gathered);
    assert!(
        sim.undo().is_err(),
        "pre-harvest editor state must not be restored"
    );
}

#[test]
fn one_serving_cannot_be_repeated_and_unstocked_resident_can_starve() {
    let mut sim = one_resident(1);
    let mut supply_consumed = 0_u16;
    let mut ate = 0;
    let mut died = false;
    for _ in 0..1_200 {
        for event in sim.step() {
            match event.kind {
                EventKind::Gathered {
                    amount,
                    resource: Resource::Food,
                    ..
                } => supply_consumed += amount,
                EventKind::Ate { .. } => ate += 1,
                EventKind::Died { .. } => died = true,
                _ => {}
            }
        }
    }
    assert_eq!((supply_consumed, ate, sim.population()), (1, 1, 0));
    assert!(died);
    assert_eq!(sim.tile_at(0, 0).unwrap().deposit, None);
}

#[test]
fn resumed_behavior_has_identical_events_resources_and_resident_needs() {
    let mut sim = one_resident(50);
    for _ in 0..110 {
        sim.step();
    }
    let snap = serde_json::to_string(&sim.snapshot()).unwrap();
    let mut resumed = Simulation::restore(serde_json::from_str(&snap).unwrap()).unwrap();
    for _ in 0..300 {
        assert_eq!(sim.step(), resumed.step());
    }
    assert_eq!(sim.snapshot(), resumed.snapshot());
}

#[test]
fn cached_route_is_replayed_and_invalidated_by_a_new_barrier() {
    use genesis_core::{Navigation, Rect};
    let mut sim = Simulation::with_dimensions(0, 8, 1).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 7,
            y1: 0,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: 6,
            y: 0,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Food,
            amount: 50,
        })),
    })
    .unwrap();
    sim.queue(Command::SpawnAt {
        species: Species::Human,
        x: 0,
        y: 0,
    })
    .unwrap();
    sim.step();
    let mut ready = sim.snapshot();
    ready.tick = 14;
    ready.entities[0].age_ticks = 40;
    ready.entities[0].hunger = 30;
    let mut sim = Simulation::restore(ready).unwrap();
    assert!(sim
        .step()
        .iter()
        .any(|e| e.kind == EventKind::Moved { id: 1, x: 1, y: 0 }));
    assert_ne!(sim.residents()[0].nav, Navigation::default());
    let mut reopened = Simulation::restore(sim.snapshot()).unwrap();
    for _ in 0..4 {
        assert_eq!(reopened.step(), sim.step());
    }
    assert_eq!(sim.residents()[0].x, 2);
    assert_ne!(sim.residents()[0].nav, Navigation::default());
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: 3,
            y: 0,
            radius: 0,
        },
        operation: EditOperation::SetTerrain(Terrain::River),
    })
    .unwrap();
    assert_eq!(sim.residents()[0].nav, Navigation::default());
    for _ in 0..40 {
        sim.step();
        assert!(sim.residents()[0].x < 3);
    }
    assert_eq!(sim.tile_at(6, 0).unwrap().deposit.unwrap().amount, 50);
}
