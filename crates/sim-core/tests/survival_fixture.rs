use genesis_core::{
    Activity, Capability, Command, DeathCause, Deposit, EditArea, EditOperation, EventKind,
    MapEdit, Rejection, Resource, Role, Simulation, Snapshot, Species, Terrain, NEED_MAX,
    POPULATION_LIMIT, SNAPSHOT_VERSION,
};

fn apply(sim: &mut Simulation, operation: EditOperation) {
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: 0,
            y: 0,
            radius: 0,
        },
        operation,
    })
    .unwrap();
}

fn tiny_world(food: u16) -> Simulation {
    let mut sim = Simulation::with_dimensions(37, 1, 1).unwrap();
    apply(&mut sim, EditOperation::SetTerrain(Terrain::Grassland));
    if food != 0 {
        apply(
            &mut sim,
            EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Food,
                amount: food,
            })),
        );
    }
    sim
}

fn residents(sim: &mut Simulation, species: impl IntoIterator<Item = Species>) {
    for species in species {
        sim.queue(Command::SpawnAt {
            species,
            x: 0,
            y: 0,
        })
        .unwrap();
    }
    sim.step();
}

#[test]
fn all_species_start_healthy_then_mature_and_age_at_different_rates() {
    let mut sim = tiny_world(900);
    residents(
        &mut sim,
        [Species::Human, Species::Elf, Species::Dwarf, Species::Orc],
    );
    let population = sim.residents();
    assert!(population
        .iter()
        .all(|r| r.health == NEED_MAX && r.energy == NEED_MAX && r.hunger == 0 && !r.is_adult()));
    assert_eq!(
        population.iter().map(|r| r.species).collect::<Vec<_>>(),
        [Species::Human, Species::Elf, Species::Dwarf, Species::Orc]
    );
    for _ in 0..10 {
        sim.step();
    }
    let after = sim.residents();
    assert_eq!(
        after.iter().map(|r| r.hunger).collect::<Vec<_>>(),
        vec![6, 5, 6, 7]
    );
    for _ in 10..60 {
        sim.step();
    }
    assert_eq!(
        sim.residents()
            .iter()
            .map(|r| r.is_adult())
            .collect::<Vec<_>>(),
        vec![false, false, false, true]
    );
}

#[test]
fn compatible_adults_reproduce_with_distinct_parents_and_cooldown() {
    let mut sim = tiny_world(500);
    residents(&mut sim, [Species::Human, Species::Human, Species::Dwarf]);
    let birth = (0..179).find_map(|_| {
        sim.step().into_iter().find_map(|event| match event.kind {
            EventKind::Born {
                id,
                parent,
                other_parent,
            } => Some((id, parent, other_parent)),
            _ => None,
        })
    });
    assert_eq!(birth, Some((4, 1, 2)));
    assert_eq!(sim.population(), 4);
    let residents = sim.residents();
    assert!(residents[0].reproduction_cooldown > 0 && residents[1].reproduction_cooldown > 0);
    assert_eq!(
        (residents[3].age_ticks, residents[3].species),
        (0, Species::Human)
    );
    for _ in 0..35 {
        assert!(!sim
            .step()
            .iter()
            .any(|e| matches!(e.kind, EventKind::Born { .. })));
    }
}

#[test]
fn age_death_and_id_sequence_survive_snapshot_reopen() {
    let mut sim = tiny_world(0);
    residents(&mut sim, [Species::Elf]);
    let mut snap = sim.snapshot();
    snap.entities[0].age_ticks = Species::Elf.lifespan_ticks() - 1;
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(sim.step().iter().any(|e| e.kind
        == EventKind::Died {
            id: 1,
            cause: DeathCause::OldAge
        }));
    assert_eq!(sim.population(), 0);
    let saved = serde_json::to_string(&sim.snapshot()).unwrap();
    let mut sim = Simulation::restore(serde_json::from_str(&saved).unwrap()).unwrap();
    residents(&mut sim, [Species::Orc]);
    assert_eq!(sim.residents()[0].id, 2);
}

#[test]
fn cap_is_shared_between_player_spawn_and_natural_birth() {
    let mut sim = tiny_world(1000);
    residents(
        &mut sim,
        std::iter::repeat_n(Species::Human, POPULATION_LIMIT),
    );
    let mut snap = sim.snapshot();
    for r in &mut snap.entities {
        r.age_ticks = r.species.adulthood_ticks();
    }
    let mut sim = Simulation::restore(snap).unwrap();
    sim.queue(Command::SpawnAt {
        species: Species::Elf,
        x: 0,
        y: 0,
    })
    .unwrap();
    let events = sim.step();
    assert!(events.iter().any(|event| event.kind
        == EventKind::Rejected {
            reason: Rejection::PopulationLimit
        }));
    assert!(!events
        .iter()
        .any(|event| matches!(event.kind, EventKind::Born { .. })));
    assert_eq!(sim.population(), POPULATION_LIMIT);
    assert_eq!(sim.snapshot().next_resident_id, POPULATION_LIMIT as u64 + 1);
}

#[test]
fn queued_spawn_fails_closed_for_bad_ground_or_coordinates() {
    let mut sim = tiny_world(0);
    apply(&mut sim, EditOperation::SetTerrain(Terrain::River));
    for (x, y) in [(0, 0), (u32::MAX, 0)] {
        sim.queue(Command::SpawnAt {
            species: Species::Orc,
            x,
            y,
        })
        .unwrap();
    }
    let events = sim.step();
    assert_eq!(
        events.iter().map(|e| &e.kind).collect::<Vec<_>>(),
        vec![
            &EventKind::Rejected {
                reason: Rejection::Impassable
            },
            &EventKind::Rejected {
                reason: Rejection::OutsideMap
            },
        ]
    );
    assert_eq!((sim.population(), sim.snapshot().next_resident_id), (0, 1));
}

#[test]
fn legacy_v1_v2_migration_and_current_required_fields() {
    for version in [1, 2] {
        let old = serde_json::json!({"version":version,"seed":8,"tick":220,"rng_state":15,
            "width":9,"height":11,"entities":[{"id":1,"species":"orc","x":2,"y":3}],
            "edits":[],"pending":[{"type":"spawn","species":"human"}]});
        let mut sim = Simulation::restore(serde_json::from_value(old).unwrap()).unwrap();
        let old_orc = sim.residents().pop().unwrap();
        assert_eq!(
            (
                old_orc.x,
                old_orc.y,
                old_orc.age_ticks,
                old_orc.hunger,
                old_orc.energy,
                old_orc.activity
            ),
            (2, 3, 0, 0, 100, Activity::Idle)
        );
        assert_eq!(sim.snapshot().version, SNAPSHOT_VERSION);
        sim.step();
        assert_eq!(sim.residents()[1].id, 2);
        let mut current = serde_json::to_value(sim.snapshot()).unwrap();
        current["entities"][0]
            .as_object_mut()
            .unwrap()
            .remove("health");
        assert!(serde_json::from_value::<Snapshot>(current).is_err());
    }
}

#[test]
fn snapshot_refuses_corrupt_lifecycle_and_allocator() {
    let mut sim = tiny_world(0);
    residents(&mut sim, [Species::Human]);
    let valid = sim.snapshot();
    for change in [
        (|s: &mut Snapshot| s.entities[0].health = 0) as fn(&mut Snapshot),
        |s| s.entities[0].hunger = 101,
        |s| s.entities[0].age_ticks = Species::Human.lifespan_ticks(),
        |s| s.entities[0].food = 17,
        |s| s.next_resident_id = 1,
    ] {
        let mut corrupt = valid.clone();
        change(&mut corrupt);
        assert!(Simulation::restore(corrupt).is_err());
    }
}

#[test]
fn modes_share_only_explicit_permissions() {
    let capabilities = [
        Capability::EditMap,
        Capability::SpawnResidents,
        Capability::ManageWorld,
        Capability::ControlTime,
        Capability::LoadWorld,
    ];
    for (role, expected) in [
        (Role::Observer, [false, false, false, true, true]),
        (Role::Editor, [true, false, true, false, true]),
        (Role::God, [false, true, true, true, true]),
    ] {
        assert_eq!(
            capabilities.map(|capability| role.allows(capability)),
            expected
        );
    }
}
