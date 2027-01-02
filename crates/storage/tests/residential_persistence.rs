//! Native residential snapshots through production SQLite, including a real
//! v9 export from the previous preview and an executable v10 pending command.
use genesis_core::{
    Building, Command, Commodity, Deposit, EconomyEvent, EditArea, EditError, EditOperation,
    EventKind, MapEdit, ModelAction, Rect, Resource, Simulation, Snapshot, Species, Terrain,
    TribeAction, SNAPSHOT_VERSION,
};
use genesis_storage::{load, save, Slot};
use std::path::Path;
use tempfile::tempdir;

// Exported by genesis-core compiled from commit
// 35c1eb86af52e187581b20e8824157a98ec19635c8e9ba36096abaf9470bfb85.
// Natural ecology seed 24, 96×96, six Human founders at (47,15); captured
// after live lodging and both abstract inventory types, without map edits.
const PREVIEW_V9: &str = include_str!("fixtures/preview_v9_35c1eb8.json");

fn open(path: &Path, slot: Slot) -> Simulation {
    let payload = load(path, slot).unwrap();
    Simulation::restore(serde_json::from_str(&payload).unwrap()).unwrap()
}

fn build_at(building: Building, x: u32, y: u32) -> Command {
    Command::TribeAction {
        action: TribeAction::BuildAt {
            tribe_id: 1,
            building,
            x,
            y,
        },
    }
}

fn harvest(x: u32, y: u32, resource: Commodity, amount: u16) -> Command {
    Command::TribeAction {
        action: TribeAction::Harvest {
            tribe_id: 1,
            x,
            y,
            resource,
            amount,
        },
    }
}

fn residential_seed() -> Simulation {
    // Manual valid footprints deliberately exercise an ecology-disabled
    // legacy-style world as well as the current autonomous system.
    let mut sim = Simulation::with_terrain_generation(
        42,
        64,
        48,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    let area = EditArea::Rectangle(Rect {
        x0: 16,
        y0: 16,
        x1: 24,
        y1: 24,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(2),
    ] {
        sim.edit(MapEdit { area, operation }).unwrap();
    }
    for (x, y, resource, amount) in [(20, 20, Resource::Wood, 32), (19, 20, Resource::Stone, 18)] {
        sim.edit(MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetDeposit(Some(Deposit { resource, amount })),
        })
        .unwrap();
    }
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 4,
        x: 20,
        y: 20,
    })
    .unwrap();
    sim.step();
    // Build the warehouse before moving more goods. Remove the finite west
    // stone deposit before authorizing the residence across those cells.
    for cmd in [
        harvest(20, 20, Commodity::Wood, 12),
        harvest(19, 20, Commodity::Stone, 12),
        build_at(Building::Settlement, 20, 18),
        build_at(Building::Warehouse, 19, 21),
        harvest(20, 20, Commodity::Wood, 12),
        harvest(19, 20, Commodity::Stone, 6),
        build_at(Building::Residence, 21, 20),
    ] {
        sim.queue(cmd).unwrap();
    }
    let events = sim.step();
    assert!(
        events.iter().all(|event| !matches!(
            event.kind,
            EventKind::Economy {
                event: EconomyEvent::Rejected { .. }
            }
        )),
        "{events:?}"
    );
    let tribes = sim.tribes();
    let paid = &tribes[0].economy;
    assert_eq!(paid.placed.len(), 3);
    assert_eq!(paid.lodging_capacity(), 40);
    assert_eq!((paid.stock.wood, paid.stock.stone), (10, 8));
    sim
}

#[test]
fn two_residences_and_a_pending_build_reopen_truly_and_keep_previous_bytes() {
    let mut original = residential_seed();
    // Build the western plot second, although its earlier row must sort
    // before the eastern plot in the persisted layout.
    let queued = build_at(Building::Residence, 18, 19);
    let plan = original
        .check_build_at(1, Building::Residence, 18, 19)
        .unwrap();
    original.queue(queued.clone()).unwrap();

    let dir = tempdir().unwrap();
    let path = dir.path().join("residential.sqlite");
    let pre = original.snapshot();
    assert_eq!(pre.version, SNAPSHOT_VERSION);
    assert_eq!(pre.pending, vec![queued]);
    let bytes = serde_json::to_string(&pre).unwrap();
    save(&path, &bytes).unwrap();
    let before_db = std::fs::read(&path).unwrap();
    let mut reopened = open(&path, Slot::Current);
    assert_eq!(reopened.snapshot(), pre);
    assert_eq!(std::fs::read(&path).unwrap(), before_db);
    assert!(reopened.building_at(19, 20).is_none());

    let events = original.step();
    assert_eq!(reopened.step(), events);
    assert!(events.iter().any(|event| {
        matches!(
            event.kind,
            EventKind::Economy {
                event: EconomyEvent::BuiltAt { tribe_id: 1, placement }
            } if placement == plan
        )
    }));
    assert_eq!(original.snapshot(), reopened.snapshot());
    let post = reopened.snapshot();
    let economy = &post.tribes[0].economy;
    assert_eq!(economy.placed.len(), 4);
    assert_eq!(economy.lodging_capacity(), 60);
    assert_eq!((economy.stock.wood, economy.stock.stone), (6, 5));
    let houses: Vec<_> = economy
        .placed
        .iter()
        .filter(|plot| plot.building == Building::Residence)
        .map(|plot| (plot.x, plot.y, plot.width, plot.height))
        .collect();
    assert_eq!(houses, [(18, 19, 2, 2), (21, 20, 2, 2)]);
    for (x, y, expected) in [
        (19, 20, Building::Residence),
        (22, 21, Building::Residence),
        (21, 19, Building::Settlement),
        (20, 21, Building::Warehouse),
    ] {
        let (tribe, flag) = reopened.building_at(x, y).unwrap();
        assert_eq!((tribe, flag.building), (1, expected));
    }

    // Their occupied ground comes from the loaded snapshot, not only the
    // UI or a runtime placement cache.
    for (x, y) in [(19, 20), (22, 21)] {
        assert_eq!(
            reopened.edit(MapEdit {
                area: EditArea::Brush { x, y, radius: 0 },
                operation: EditOperation::SetElevation(8),
            }),
            Err(EditError::ProtectedFootprint)
        );
    }
    assert_eq!(reopened.snapshot(), post);
    check_invalid_order_and_overlap(post.clone());
    let post_bytes = serde_json::to_string(&post).unwrap();
    save(&path, &post_bytes).unwrap();
    assert_eq!(load(&path, Slot::Current).unwrap(), post_bytes);
    assert_eq!(load(&path, Slot::Previous).unwrap(), bytes);
    assert_eq!(open(&path, Slot::Current).snapshot(), post);
    assert_eq!(open(&path, Slot::Previous).snapshot(), pre);
}

fn check_invalid_order_and_overlap(snapshot: Snapshot) {
    let mut wrong_order = snapshot.clone();
    wrong_order.tribes[0].economy.placed.swap(2, 3);
    assert_invalid(wrong_order, "invalid tribe");

    let mut overlap = snapshot.clone();
    let warehouse = &mut overlap.tribes[0].economy.placed[1];
    (warehouse.x, warehouse.y) = (21, 20);
    assert_invalid(overlap, "overlapping building footprints or camps");

    let mut disconnected = snapshot.clone();
    let detached_home = &mut disconnected.tribes[0].economy.placed[2];
    (detached_home.x, detached_home.y) = (16, 16); // Within the camp radius, but not the cluster.
    assert_invalid(disconnected, "disconnected from its settlement");

    let mut two_warehouses = snapshot.clone();
    let placed = &mut two_warehouses.tribes[0].economy.placed;
    let mut duplicate = placed[1];
    (duplicate.x, duplicate.y) = (20, 22); // Valid dry ground, but the role is unique.
    placed.insert(2, duplicate);
    assert_invalid(two_warehouses, "invalid tribe");

    let mut missing_settlement = snapshot.clone();
    let economy = &mut missing_settlement.tribes[0].economy;
    economy.settlement = false;
    economy.warehouse = false;
    economy
        .placed
        .retain(|plot| plot.building == Building::Residence);
    assert_invalid(missing_settlement, "invalid tribe");

    let mut unsupported_legacy = snapshot;
    unsupported_legacy.version = 9;
    for resident in &mut unsupported_legacy.entities {
        resident.food_knowledge = Default::default();
    }
    assert_invalid(unsupported_legacy, "legacy snapshot contains residential");
}

fn assert_invalid(snapshot: Snapshot, diagnostic: &str) {
    let encoded = serde_json::to_string(&snapshot).unwrap();
    let decoded: Snapshot = serde_json::from_str(&encoded).unwrap();
    let Err(reason) = Simulation::restore(decoded) else {
        panic!("snapshot with {diagnostic} was unexpectedly accepted");
    };
    assert!(reason.contains(diagnostic), "{reason:?}");
}

#[test]
fn authentic_v9_is_not_written_by_loading_and_cannot_claim_new_actions() {
    assert_eq!(SNAPSHOT_VERSION, 22);
    let bytes = PREVIEW_V9.trim_end();
    let mut expected: Snapshot = serde_json::from_str(bytes).unwrap();
    assert_eq!(expected.version, 9);
    assert!(expected.edits.is_empty());
    assert_eq!(
        (expected.seed, expected.width, expected.height),
        (24, 96, 96)
    );
    assert!(expected.tribes[0].economy.lodging_used > 0);
    assert!(expected.tribes[0].economy.equipment.work_kits > 0);
    assert!(expected.tribes[0].economy.equipment.guard_kits > 0);

    for future in [
        build_at(Building::Residence, 47, 16),
        Command::TribeAction {
            action: TribeAction::Build {
                tribe_id: 1,
                building: Building::Residence,
            },
        },
        Command::ModelProposal {
            serial: 1,
            action: ModelAction::Build {
                tribe_id: 1,
                building: Building::Residence,
            },
        },
    ] {
        let mut illegal = expected.clone();
        illegal.pending.push(future);
        assert_invalid(illegal, "legacy snapshot contains residential");
    }

    let dir = tempdir().unwrap();
    let path = dir.path().join("preview.sqlite");
    save(&path, bytes).unwrap();
    let entire_file = std::fs::read(&path).unwrap();
    let actual = open(&path, Slot::Current);
    assert!(actual.ecology_enabled());
    let old = &expected.tribes[0];
    for placement in &old.economy.placed {
        let interior = (
            placement.x + placement.width - 1,
            placement.y + placement.height - 1,
        );
        assert_eq!(
            actual.building_at(interior.0, interior.1),
            Some((old.id, *placement))
        );
        assert!(actual.ecology_at(interior.0, interior.1).is_none());
    }
    assert_eq!(actual.tribes()[0].economy.lodging_capacity(), 20);
    assert_eq!(std::fs::read(&path).unwrap(), entire_file);
    assert_eq!(load(&path, Slot::Current).unwrap(), bytes);

    expected.version = SNAPSHOT_VERSION;
    expected.wildlife = Some(Default::default());
    // Authentic v9 fixture has three partly harvested sites and two depleted
    // ones. Preserve every other bit of world data; depleted natural sites
    // become exact vacant v19 slots, not instantly filled resources.
    expected.ecology.changes.retain(|r| r.remaining > 0);
    expected.ecology.random = Some(vec![
        genesis_core::RandomSite {
            x: 50,
            y: 15,
            kind: genesis_core::EcologyKind::Tree,
            remaining: 0,
        },
        genesis_core::RandomSite {
            x: 49,
            y: 20,
            kind: genesis_core::EcologyKind::Wildlife,
            remaining: 0,
        },
    ]);
    assert!(actual.ecology_at(50, 15).is_none());
    assert!(actual.ecology_at(49, 20).is_none());
    assert_eq!(actual.snapshot(), expected);
    save(&path, &serde_json::to_string(&actual.snapshot()).unwrap()).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), bytes);
    assert_eq!(open(&path, Slot::Current).snapshot(), expected);
}
