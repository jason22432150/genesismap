use genesis_core::{
    Building, Command, Deposit, EconomyEvent, EconomyRejection, EditArea, EditError, EditOperation,
    EventKind, MapEdit, PlacedBuilding, Rect, Rejection, Resource, Simulation, Snapshot, Species,
    Stock, Terrain, TribeAction, SNAPSHOT_VERSION,
};

fn rect(x0: u32, y0: u32, x1: u32, y1: u32, operation: EditOperation) -> MapEdit {
    MapEdit {
        area: EditArea::Rectangle(Rect { x0, y0, x1, y1 }),
        operation,
    }
}
fn at(x: u32, y: u32, operation: EditOperation) -> MapEdit {
    MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation,
    }
}

fn world() -> Simulation {
    world_with_generation(genesis_core::TerrainGeneration::default())
}

fn world_with_generation(generation: genesis_core::TerrainGeneration) -> Simulation {
    let mut sim = Simulation::with_terrain_generation(17, 20, 18, generation).unwrap();
    sim.edit(rect(
        0,
        0,
        19,
        17,
        EditOperation::SetTerrain(Terrain::Grassland),
    ))
    .unwrap();
    sim.edit(rect(0, 0, 19, 17, EditOperation::SetElevation(1)))
        .unwrap();
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 6,
        x: 6,
        y: 6,
    })
    .unwrap();
    sim.step();
    let mut snapshot = sim.snapshot();
    snapshot.tribes[0].economy.stock = Stock {
        wood: 20,
        stone: 15,
        ..Stock::default()
    };
    Simulation::restore(snapshot).unwrap()
}

fn build_at(tribe_id: u64, building: Building, x: u32, y: u32) -> TribeAction {
    TribeAction::BuildAt {
        tribe_id,
        building,
        x,
        y,
    }
}

fn command(sim: &mut Simulation, action: TribeAction) -> EconomyEvent {
    sim.queue(Command::TribeAction { action }).unwrap();
    sim.step()
        .into_iter()
        .find_map(|event| match event.kind {
            EventKind::Economy { event } => Some(event),
            _ => None,
        })
        .unwrap()
}

fn construct_settlement(sim: &mut Simulation) -> PlacedBuilding {
    let event = command(sim, build_at(1, Building::Settlement, 7, 6));
    match event {
        EconomyEvent::BuiltAt {
            tribe_id: 1,
            placement,
        } => placement,
        _ => panic!("expected explicit settlement: {event:?}"),
    }
}

#[test]
fn legal_multi_cell_buildings_charge_once_and_cover_each_exact_tile() {
    let mut sim = world();
    // A gentle difference of two native height levels is valid. Its saved
    // foundation uses the highest tile to position the low-poly model.
    sim.edit(at(8, 7, EditOperation::SetElevation(3))).unwrap();
    for (kind, x, y, width, height, elevation) in [
        (Building::Settlement, 7, 6, 2, 2, 3),
        (Building::Warehouse, 5, 7, 2, 2, 1),
        (Building::Workshop, 4, 5, 2, 2, 1),
    ] {
        let before = sim.snapshot();
        let expected = PlacedBuilding {
            building: kind,
            x,
            y,
            width,
            height,
            elevation,
        };
        assert_eq!(sim.check_build_at(1, kind, x, y), Ok(expected));
        assert_eq!(
            sim.snapshot(),
            before,
            "preview must not reserve land or spend stocks"
        );
        assert_eq!(
            command(&mut sim, build_at(1, kind, x, y)),
            EconomyEvent::BuiltAt {
                tribe_id: 1,
                placement: expected
            }
        );
        for covered_y in y..y + height {
            for covered_x in x..x + width {
                assert_eq!(sim.building_at(covered_x, covered_y), Some((1, expected)));
            }
        }
    }
    assert_eq!(
        sim.building_at(6, 6),
        None,
        "camp remains separate from explicit buildings"
    );
    assert_eq!(sim.building_at(9, 7), None);
    let tribes = sim.tribes();
    let economy = &tribes[0].economy;
    assert_eq!((economy.stock.wood, economy.stock.stone), (6, 4));
    assert_eq!(economy.placed.len(), 3);
    assert!(economy.settlement && economy.warehouse && economy.workshop);
    let bytes = serde_json::to_string(&sim.snapshot()).unwrap();
    let reopened = Simulation::restore(serde_json::from_str::<Snapshot>(&bytes).unwrap()).unwrap();
    assert_eq!(reopened.snapshot(), sim.snapshot());
}

#[test]
fn failures_for_footprints_leave_stock_and_occupancy_exactly_as_before() {
    use EconomyRejection as E;
    let mut sim = world();
    for (x, y, expected) in [
        (u32::MAX, 0, E::FootprintOutside),
        (19, 16, E::FootprintOutside),
        (15, 6, E::FootprintOutOfReach),
        (6, 6, E::FootprintOverlap),
    ] {
        let before = sim.snapshot();
        assert_eq!(
            sim.check_build_at(1, Building::Settlement, x, y),
            Err(expected)
        );
        assert_eq!(sim.snapshot(), before);
    }
    let corners = [
        (
            EditOperation::SetTerrain(Terrain::River),
            E::FootprintBlocked,
        ),
        (
            EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Food,
                amount: 30,
            })),
            E::FootprintDeposit,
        ),
        (EditOperation::SetElevation(4), E::FootprintUnlevel),
    ];
    for (edit, expected) in corners {
        let mut otherwise = Simulation::restore(sim.snapshot()).unwrap();
        otherwise.edit(at(8, 7, edit)).unwrap();
        let before = otherwise.tribes();
        let action = build_at(1, Building::Settlement, 7, 6);
        assert_eq!(
            otherwise.check_build_at(1, Building::Settlement, 7, 6),
            Err(expected)
        );
        assert_eq!(
            command(&mut otherwise, action),
            EconomyEvent::Rejected {
                action,
                reason: expected
            }
        );
        assert_eq!(otherwise.tribes(), before);
        assert_eq!(otherwise.building_at(7, 6), None);
    }
    construct_settlement(&mut sim);
    let before = sim.tribes();
    let overlap = build_at(1, Building::Warehouse, 8, 7);
    assert_eq!(
        command(&mut sim, overlap),
        EconomyEvent::Rejected {
            action: overlap,
            reason: E::FootprintOverlap
        }
    );
    assert_eq!(sim.tribes(), before);
    assert_eq!(sim.building_at(9, 7), None);
}

#[test]
fn requires_live_same_tribe_worker_and_existing_costs() {
    let sim = world();
    let mut snapshot = sim.snapshot();
    for resident in &mut snapshot.entities {
        resident.x = 1;
        resident.y = 1;
    }
    let mut far = Simulation::restore(snapshot).unwrap();
    far.queue(Command::SpawnAt {
        species: Species::Human,
        x: 7,
        y: 7,
    })
    .unwrap();
    far.step();
    assert_eq!(
        far.check_build_at(1, Building::Settlement, 7, 6),
        Err(EconomyRejection::NoWorker)
    );
    assert_eq!(
        far.check_build_at(2, Building::Settlement, 7, 6),
        Err(EconomyRejection::UnknownTribe)
    );
    let mut empty = sim.snapshot();
    empty.tribes[0].economy.stock = Stock::default();
    let unpaid = Simulation::restore(empty).unwrap();
    assert_eq!(
        unpaid.check_build_at(1, Building::Settlement, 7, 6),
        Err(EconomyRejection::NotEnoughStock)
    );
    assert_eq!(
        sim.check_build_at(1, Building::Workshop, 7, 6),
        Err(EconomyRejection::MissingBuilding)
    );
}

#[test]
fn prevents_camp_and_editor_overlap_including_queued_paint_and_history() {
    let mut sim = world();
    let deposit = EditOperation::SetDeposit(Some(Deposit {
        resource: Resource::Wood,
        amount: 30,
    }));
    sim.edit(at(8, 7, deposit)).unwrap();
    sim.undo().unwrap();
    construct_settlement(&mut sim);
    let before = sim.snapshot();
    assert_eq!(sim.redo(), Err(EditError::ProtectedFootprint));
    assert_eq!(
        sim.edit(rect(8, 7, 9, 8, deposit)),
        Err(EditError::ProtectedFootprint)
    );
    assert_eq!(
        sim.edit(at(8, 7, EditOperation::AddElevation(1))),
        Err(EditError::ProtectedFootprint)
    );
    assert_eq!(
        sim.edit(at(8, 7, EditOperation::SetTerrain(Terrain::River))),
        Err(EditError::ProtectedFootprint)
    );
    assert_eq!(sim.snapshot(), before);
    sim.queue(Command::Paint {
        x: 8,
        y: 7,
        terrain: Terrain::River,
    })
    .unwrap();
    sim.queue(Command::FoundTribe {
        species: Species::Elf,
        count: 4,
        x: 8,
        y: 7,
    })
    .unwrap();
    let events = sim.step();
    assert!(events.iter().any(|e| e.kind
        == EventKind::Rejected {
            reason: Rejection::ProtectedFootprint
        }));
    assert!(events.iter().any(|e| e.kind
        == EventKind::Rejected {
            reason: Rejection::HomeOccupied
        }));
    assert_eq!(sim.terrain_at(8, 7), Some(Terrain::Grassland));
    assert_eq!(sim.tribes().len(), 1);

    let mut undo = world();
    undo.edit(at(8, 7, deposit)).unwrap();
    undo.edit(at(8, 7, EditOperation::SetDeposit(None)))
        .unwrap();
    construct_settlement(&mut undo);
    assert_eq!(undo.undo(), Err(EditError::ProtectedFootprint));
    assert!(undo.tile_at(8, 7).unwrap().deposit.is_none());
}

#[test]
fn revalidates_at_tick_and_rejects_malformed_placements_on_restore() {
    let mut sim = world();
    let checked = sim.check_build_at(1, Building::Settlement, 7, 6).unwrap();
    let action = build_at(1, Building::Settlement, checked.x, checked.y);
    sim.queue(Command::TribeAction { action }).unwrap();
    sim.edit(at(
        8,
        7,
        EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Food,
            amount: 1,
        })),
    ))
    .unwrap();
    assert!(sim.step().iter().any(|event| event.kind
        == EventKind::Economy {
            event: EconomyEvent::Rejected {
                action,
                reason: EconomyRejection::FootprintDeposit
            }
        }));
    assert!(sim.tribes()[0].economy.placed.is_empty());
    sim.edit(at(8, 7, EditOperation::SetDeposit(None))).unwrap();
    construct_settlement(&mut sim);
    let valid = sim.snapshot();
    for mutate in [
        (|s: &mut Snapshot| s.tribes[0].economy.placed[0].width = 3) as fn(&mut Snapshot),
        |s| s.tribes[0].economy.placed[0].x = u32::MAX,
        |s| s.tribes[0].economy.placed[0].x = 6,
        |s| s.tribes[0].economy.placed[0].elevation += 1,
        |s| s.tribes[0].economy.settlement = false,
    ] {
        let mut tampered = valid.clone();
        mutate(&mut tampered);
        assert!(Simulation::restore(tampered).is_err());
    }
}

#[test]
fn v7_compact_buildings_keep_original_home_and_reject_new_actions() {
    let mut sim = world_with_generation(genesis_core::TerrainGeneration::CoherentBiomesV2);
    assert_eq!(
        command(
            &mut sim,
            TribeAction::Build {
                tribe_id: 1,
                building: Building::Settlement
            }
        ),
        EconomyEvent::Built {
            tribe_id: 1,
            building: Building::Settlement
        }
    );
    let mut wire = serde_json::to_value(sim.snapshot()).unwrap();
    wire["version"] = serde_json::json!(7);
    for resident in wire["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    wire.as_object_mut().unwrap().remove("ecology");
    let imported =
        Simulation::restore(serde_json::from_value::<Snapshot>(wire.clone()).unwrap()).unwrap();
    assert_eq!(imported.snapshot().version, SNAPSHOT_VERSION);
    assert_eq!(
        imported.snapshot().terrain_generation,
        sim.snapshot().terrain_generation
    );
    assert!(imported.tribes()[0].economy.settlement);
    assert!(imported.tribes()[0].economy.placed.is_empty());
    assert_eq!((imported.tribes()[0].x, imported.tribes()[0].y), (6, 6));
    wire["pending"] = serde_json::to_value([Command::TribeAction {
        action: build_at(1, Building::Workshop, 7, 7),
    }])
    .unwrap();
    assert!(Simulation::restore(serde_json::from_value::<Snapshot>(wire).unwrap()).is_err());
}

#[test]
fn warehouse_bottom_row_cannot_cover_water_or_camp() {
    let mut sim = world();
    construct_settlement(&mut sim);
    // Top row (5,7)-(6,7) is dry. Only the newly added lower row has water.
    sim.edit(at(6, 8, EditOperation::SetTerrain(Terrain::River)))
        .unwrap();
    let before = sim.snapshot();
    assert_eq!(
        sim.check_build_at(1, Building::Warehouse, 5, 7),
        Err(EconomyRejection::FootprintBlocked)
    );
    assert_eq!(sim.snapshot(), before);
    sim.edit(at(6, 8, EditOperation::SetTerrain(Terrain::Grassland)))
        .unwrap();
    // The second row of an otherwise legal preview overlaps camp (6,6).
    assert_eq!(
        sim.check_build_at(1, Building::Warehouse, 5, 5),
        Err(EconomyRejection::FootprintOverlap)
    );
}
