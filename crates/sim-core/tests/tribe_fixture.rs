use genesis_core::{
    Capability, Command, EditArea, EditError, EditOperation, EventKind, MapEdit, Rect, Rejection,
    Role, Simulation, Snapshot, Species, Terrain, DEFAULT_TRIBE_SIZE, MAX_TRIBE_SIZE,
    POPULATION_LIMIT,
};

fn brush(x: u32, y: u32, terrain: Terrain) -> MapEdit {
    MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation: EditOperation::SetTerrain(terrain),
    }
}
fn found(species: Species, count: u16, x: u32, y: u32) -> Command {
    Command::FoundTribe {
        species,
        count,
        x,
        y,
    }
}

#[test]
fn distinct_tribes_default_and_custom_membership_persist() {
    let mut sim = Simulation::new(7);
    sim.edit(brush(0, 0, Terrain::Grassland)).unwrap();
    sim.edit(brush(1, 0, Terrain::Grassland)).unwrap();
    sim.queue(found(Species::Elf, DEFAULT_TRIBE_SIZE, 0, 0))
        .unwrap();
    sim.queue(found(Species::Orc, 3, 1, 0)).unwrap();
    assert_eq!(
        sim.step().into_iter().map(|e| e.kind).collect::<Vec<_>>(),
        vec![
            EventKind::TribeFounded { id: 1, count: 20 },
            EventKind::TribeFounded { id: 2, count: 3 },
        ]
    );
    assert_eq!(
        sim.tribes()
            .iter()
            .map(|t| (t.id, t.x, t.y))
            .collect::<Vec<_>>(),
        vec![(1, 0, 0), (2, 1, 0)]
    );
    let residents = sim.residents();
    assert!(residents[..20]
        .iter()
        .all(|r| r.species == Species::Elf && r.tribe_id == Some(1)));
    assert!(residents[20..]
        .iter()
        .all(|r| r.species == Species::Orc && r.tribe_id == Some(2)));
    let encoded = serde_json::to_string(&sim.snapshot()).unwrap();
    let decoded = Simulation::restore(serde_json::from_str(&encoded).unwrap()).unwrap();
    assert_eq!(decoded.snapshot(), sim.snapshot());
}

#[test]
fn tribe_creation_validation_is_atomic_and_contends_for_global_population() {
    let mut sim = Simulation::with_dimensions(5, 128, 2).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            x1: 12,
            y0: 0,
            y1: 0,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    sim.edit(brush(12, 0, Terrain::River)).unwrap();
    for x in 0..9 {
        sim.queue(found(Species::Human, 100, x, 0)).unwrap();
    }
    sim.queue(found(Species::Dwarf, 99, 9, 0)).unwrap();
    sim.step();
    assert_eq!(sim.population(), POPULATION_LIMIT - 1);
    for (x, y, count) in [
        (10, 0, 2),
        (9, 0, 1),
        (12, 0, 1),
        (128, 0, 1),
        (10, 0, 0),
        (10, 0, MAX_TRIBE_SIZE + 1),
    ] {
        sim.queue(found(Species::Orc, count, x, y)).unwrap();
    }
    assert_eq!(
        sim.step().into_iter().map(|e| e.kind).collect::<Vec<_>>(),
        [
            Rejection::PopulationLimit,
            Rejection::HomeOccupied,
            Rejection::Impassable,
            Rejection::OutsideMap,
            Rejection::TribeSize,
            Rejection::TribeSize,
        ]
        .into_iter()
        .map(|reason| EventKind::Rejected { reason })
        .collect::<Vec<_>>()
    );
    assert_eq!(sim.population(), 999);
    assert_eq!(
        (sim.tribes().len(), sim.snapshot().next_resident_id),
        (10, 1000)
    );
    sim.queue(found(Species::Orc, 1, 10, 0)).unwrap();
    assert_eq!(
        sim.step()[0].kind,
        EventKind::TribeFounded { id: 11, count: 1 }
    );
    assert_eq!(sim.population(), POPULATION_LIMIT);
}

#[test]
fn old_edit_cannot_be_undone_through_a_camp_and_large_paint_is_atomic() {
    let mut sim = Simulation::with_dimensions(5, 4, 4).unwrap();
    sim.edit(brush(0, 0, Terrain::River)).unwrap();
    sim.edit(brush(0, 0, Terrain::Grassland)).unwrap();
    sim.queue(found(Species::Dwarf, 1, 0, 0)).unwrap();
    sim.step();
    let snapshot = sim.snapshot();
    assert_eq!(sim.undo(), Err(EditError::ProtectedHome));
    assert_eq!(
        sim.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                x1: 3,
                y0: 0,
                y1: 3
            }),
            operation: EditOperation::SetTerrain(Terrain::River)
        }),
        Err(EditError::ProtectedHome)
    );
    assert_eq!(sim.snapshot(), snapshot);
}

#[test]
fn parent_affiliation_is_inherited_and_mixed_affiliation_never_pairs() {
    let mut sim = Simulation::with_dimensions(42, 3, 1).unwrap();
    for x in 0..3 {
        sim.edit(brush(x, 0, Terrain::Grassland)).unwrap();
    }
    sim.queue(found(Species::Human, 2, 0, 0)).unwrap();
    sim.queue(found(Species::Human, 1, 1, 0)).unwrap();
    sim.queue(Command::SpawnAt {
        species: Species::Human,
        x: 2,
        y: 0,
    })
    .unwrap();
    sim.step();
    let mut snapshot = sim.snapshot();
    snapshot.tick = 1;
    for r in &mut snapshot.entities {
        r.age_ticks = r.species.adulthood_ticks();
    }
    let mut sim = Simulation::restore(snapshot).unwrap();
    let births = sim
        .step()
        .into_iter()
        .filter_map(|e| match e.kind {
            EventKind::Born {
                id,
                parent,
                other_parent,
            } => Some((id, parent, other_parent)),
            _ => None,
        })
        .collect::<Vec<_>>();
    assert_eq!(births, vec![(5, 1, 2)]);
    assert_eq!(sim.residents()[4].tribe_id, Some(1));
}

#[test]
fn v3_preserves_id_gaps_while_v4_rejects_impossible_group_membership() {
    let mut sim = Simulation::new(7);
    sim.queue(Command::Spawn {
        species: Species::Dwarf,
    })
    .unwrap();
    sim.step();
    let mut old = serde_json::to_value(sim.snapshot()).unwrap();
    old["version"] = serde_json::json!(3);
    for resident in old["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    old.as_object_mut().unwrap().remove("ecology");
    old["next_resident_id"] = serde_json::json!(25);
    old["entities"][0]["id"] = serde_json::json!(16);
    old.as_object_mut().unwrap().remove("tribes");
    old.as_object_mut().unwrap().remove("relations");
    old.as_object_mut().unwrap().remove("combat_enabled");
    old.as_object_mut().unwrap().remove("terrain_generation");
    old["entities"][0]
        .as_object_mut()
        .unwrap()
        .remove("combat_duty");
    let mut sim = Simulation::restore(serde_json::from_value::<Snapshot>(old).unwrap()).unwrap();
    assert_eq!(sim.residents()[0].id, 16);
    sim.queue(Command::Spawn {
        species: Species::Dwarf,
    })
    .unwrap();
    sim.step();
    assert_eq!(
        (sim.residents()[1].id, sim.snapshot().next_resident_id),
        (25, 26)
    );
    let mut invalid = sim.snapshot();
    invalid.entities[0].tribe_id = Some(12);
    assert!(Simulation::restore(invalid).is_err());
    assert!(Role::God.allows(Capability::ManageTribes));
    assert!(!Role::Observer.allows(Capability::ManageTribes));
    assert!(!Role::Editor.allows(Capability::ManageTribes));
}

#[test]
fn allocator_exhaustion_cannot_partially_found_a_tribe() {
    let mut sim = Simulation::new(3);
    sim.edit(brush(0, 0, Terrain::Grassland)).unwrap();
    let mut snapshot = sim.snapshot();
    snapshot.next_resident_id = (1u64 << 53) - 1;
    let mut sim = Simulation::restore(snapshot).unwrap();
    sim.queue(found(Species::Elf, 2, 0, 0)).unwrap();
    assert_eq!(
        sim.step()[0].kind,
        EventKind::Rejected {
            reason: Rejection::IdExhausted
        }
    );
    assert_eq!(
        (
            sim.population(),
            sim.tribes().len(),
            sim.snapshot().next_resident_id
        ),
        (0, 0, (1u64 << 53) - 1)
    );
    sim.queue(found(Species::Elf, 1, 0, 0)).unwrap();
    assert_eq!(
        sim.step()[0].kind,
        EventKind::TribeFounded { id: 1, count: 1 }
    );
    assert_eq!(sim.residents()[0].id, (1u64 << 53) - 1);
}

#[test]
fn restore_rejects_national_claim_overlaps_even_if_each_claim_is_valid() {
    use genesis_core::{Nation, NationPolicy, Territory};
    let mut sim = Simulation::with_dimensions(5, 6, 3).unwrap();
    for x in [1, 3] {
        sim.edit(brush(x, 1, Terrain::Grassland)).unwrap();
    }
    sim.queue(found(Species::Elf, 1, 1, 1)).unwrap();
    sim.queue(found(Species::Dwarf, 1, 3, 1)).unwrap();
    sim.step();
    let mut snapshot = sim.snapshot();
    for (tribe, min_x) in snapshot.tribes.iter_mut().zip([0, 2]) {
        tribe.economy.settlement = true;
        tribe.economy.warehouse = true;
        tribe.economy.nation = Some(Nation {
            policy: NationPolicy::Subsistence,
            territory: Territory {
                min_x,
                min_y: 0,
                max_x: min_x + 2,
                max_y: 2,
            },
        });
    }
    assert!(
        matches!(Simulation::restore(snapshot), Err(message) if message=="overlapping national territories")
    );
}
