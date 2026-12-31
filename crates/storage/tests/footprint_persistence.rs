//! Snapshot-layer regression tests exercised through the production SQLite store.
use genesis_core::{
    Deposit, EditArea, EditOperation, MapEdit, Rect, Resource, Simulation, Snapshot, Species,
    Terrain, TerrainGeneration, SNAPSHOT_VERSION,
};
use genesis_storage::{load, save, Slot};
use serde_json::Value;
use std::path::Path;
use tempfile::tempdir;

fn flatten(sim: &mut Simulation) {
    let area = EditArea::Rectangle(Rect {
        x0: 1,
        y0: 1,
        x1: 25,
        y1: 16,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(2),
    ] {
        sim.edit(MapEdit { area, operation }).unwrap();
    }
}

fn spawn(sim: &mut Simulation, species: Species, count: u16, x: u32, y: u32) {
    sim.queue(genesis_core::Command::FoundTribe {
        species,
        count,
        x,
        y,
    })
    .unwrap();
}

fn put_deposit(sim: &mut Simulation, x: u32, y: u32, resource: Resource, amount: u16) {
    sim.edit(MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation: EditOperation::SetDeposit(Some(Deposit { resource, amount })),
    })
    .unwrap();
}

fn open_sim(path: &Path, slot: Slot) -> Result<Simulation, String> {
    let payload = load(path, slot).map_err(|err| err.to_string())?;
    let wire: Snapshot = serde_json::from_str(&payload).map_err(|err| err.to_string())?;
    Simulation::restore(wire)
}

fn raster(sim: &Simulation) -> Vec<Option<genesis_core::Tile>> {
    (0..sim.height())
        .flat_map(|y| (0..sim.width()).map(move |x| sim.tile_at(x, y)))
        .collect()
}

#[test]
fn older_sqlite_generations_keep_implicit_camps_and_terrain_when_resaved() {
    use TerrainGeneration::{CoherentBiomesV2 as Coherent, LegacyPatchesV1 as Legacy};
    for (legacy_version, generation) in [(6, Legacy), (7, Legacy), (7, Coherent)] {
        let mut original = Simulation::with_terrain_generation(42, 64, 48, generation).unwrap();
        flatten(&mut original);
        put_deposit(&mut original, 11, 9, Resource::Stone, 73);
        spawn(&mut original, Species::Human, 3, 9, 9);
        original.step();
        let terrain = raster(&original);
        let mut legacy = serde_json::to_value(original.snapshot()).unwrap();
        legacy["version"] = Value::from(legacy_version);
        for resident in legacy["entities"].as_array_mut().unwrap() {
            resident.as_object_mut().unwrap().remove("food_knowledge");
        }
        legacy.as_object_mut().unwrap().remove("ecology");
        if legacy_version == 6 {
            legacy.as_object_mut().unwrap().remove("terrain_generation");
        }
        let economy = legacy["tribes"][0]["economy"].as_object_mut().unwrap();
        economy.remove("placed");
        // The shipped wire shape held built flags at the camp; it had no
        // separate placement coordinates, even for developed settlements.
        for kind in ["settlement", "warehouse", "workshop"] {
            economy.insert(kind.to_string(), Value::Bool(true));
        }
        let payload = serde_json::to_string(&legacy).unwrap();
        let dir = tempdir().unwrap();
        let path = dir.path().join("world.sqlite");
        save(&path, &payload).unwrap();
        let restored = open_sim(&path, Slot::Current).unwrap();
        assert_eq!(raster(&restored), terrain);
        assert_eq!(restored.snapshot().terrain_generation, generation);
        let tribe = &restored.tribes()[0];
        assert_eq!((tribe.x, tribe.y), (9, 9));
        assert!(tribe.economy.settlement && tribe.economy.warehouse && tribe.economy.workshop);
        assert!(
            tribe.economy.placed.is_empty(),
            "do not relocate legacy buildings"
        );

        let current = restored.snapshot();
        assert_eq!(current.version, SNAPSHOT_VERSION);
        save(&path, &serde_json::to_string(&current).unwrap()).unwrap();
        assert_eq!(load(&path, Slot::Previous).unwrap(), payload);
        assert_eq!(open_sim(&path, Slot::Previous).unwrap().snapshot(), current);
        assert_eq!(open_sim(&path, Slot::Current).unwrap().snapshot(), current);
        assert_eq!(raster(&open_sim(&path, Slot::Current).unwrap()), terrain);
    }
}

fn placed_world(width: u32, height: u32) -> Simulation {
    placed_world_with_generation(width, height, genesis_core::TerrainGeneration::default())
}
fn placed_world_with_generation(
    width: u32,
    height: u32,
    generation: genesis_core::TerrainGeneration,
) -> Simulation {
    use genesis_core::{Building, Command, Commodity, TribeAction};
    let mut sim = Simulation::with_terrain_generation(42, width, height, generation).unwrap();
    flatten(&mut sim);
    for (x, species) in [(9, Species::Human), (12, Species::Elf)] {
        put_deposit(&mut sim, x - 1, 9, Resource::Wood, 100);
        put_deposit(&mut sim, x + 1, 9, Resource::Stone, 100);
        spawn(&mut sim, species, 3, x, 9);
    }
    sim.step();
    for (id, x) in [(1, 9), (2, 12)] {
        for (resource, dx) in [(Commodity::Wood, x - 1), (Commodity::Stone, x + 1)] {
            sim.queue(Command::TribeAction {
                action: TribeAction::Harvest {
                    tribe_id: id,
                    x: dx,
                    y: 9,
                    resource,
                    amount: 12,
                },
            })
            .unwrap();
        }
        sim.queue(Command::TribeAction {
            action: TribeAction::BuildAt {
                tribe_id: id,
                building: Building::Settlement,
                x,
                y: 10,
            },
        })
        .unwrap();
    }
    sim.queue(Command::TribeAction {
        action: TribeAction::BuildAt {
            tribe_id: 1,
            building: Building::Warehouse,
            x: 8,
            y: 7,
        },
    })
    .unwrap();
    sim.step();
    let tribes = sim.tribes();
    assert!(tribes[0].economy.settlement && tribes[0].economy.warehouse);
    assert_eq!(tribes[0].economy.placed.len(), 2);
    assert!(tribes[1].economy.settlement);
    assert_eq!(tribes[1].economy.placed.len(), 1);
    sim
}

#[test]
fn placed_buildings_and_pending_placement_replay_unchanged_after_sqlite_reopen() {
    use genesis_core::{Building, Command, TribeAction};
    let mut sim = placed_world(64, 48);
    sim.queue(Command::TribeAction {
        action: TribeAction::BuildAt {
            tribe_id: 2,
            building: Building::Warehouse,
            x: 11,
            y: 7,
        },
    })
    .unwrap();
    let dir = tempdir().unwrap();
    let path = dir.path().join("world.sqlite");
    let pre = sim.snapshot();
    let bytes = serde_json::to_string(&pre).unwrap();
    save(&path, &bytes).unwrap();
    let mut reopened = open_sim(&path, Slot::Current).unwrap();
    assert_eq!(reopened.snapshot(), pre);
    let stable = sim.tribes();
    let settlement = stable[0]
        .economy
        .placed
        .iter()
        .find(|p| p.building == Building::Settlement)
        .unwrap();
    assert_eq!(
        (
            settlement.x,
            settlement.y,
            settlement.width,
            settlement.height,
            settlement.elevation
        ),
        (9, 10, 2, 2, 2)
    );
    assert_eq!(sim.step(), reopened.step());
    assert!(reopened.tribes()[1].economy.warehouse);
    assert_eq!(sim.snapshot(), reopened.snapshot());
    save(&path, &serde_json::to_string(&reopened.snapshot()).unwrap()).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), bytes);
    assert_eq!(
        open_sim(&path, Slot::Current).unwrap().snapshot(),
        reopened.snapshot()
    );
    assert_eq!(open_sim(&path, Slot::Previous).unwrap().snapshot(), pre);
}

fn with_forged_terrain(mut snapshot: Value, x: u32, y: u32, replacement: Value) -> Value {
    let edits = snapshot["edits"].as_array_mut().unwrap();
    if let Some(index) = edits.iter().position(|edit| {
        edit["x"].as_u64() == Some(u64::from(x)) && edit["y"].as_u64() == Some(u64::from(y))
    }) {
        edits[index] = replacement;
    } else {
        edits.push(replacement);
    }
    edits.sort_by_key(|edit| (edit["x"].as_u64().unwrap(), edit["y"].as_u64().unwrap()));
    snapshot
}

#[test]
fn impossible_or_overlapping_footprints_fail_through_store_without_harming_previous() {
    let sim = placed_world(64, 48);
    let snapshot = sim.snapshot();
    let legal = serde_json::to_value(&snapshot).unwrap();
    let mut edge = legal.clone();
    edge["tribes"][0]["economy"]["placed"][0]["x"] = Value::from(u32::MAX);
    let mut size = legal.clone();
    size["tribes"][0]["economy"]["placed"][0]["width"] = Value::from(0);
    let mut elevation = legal.clone();
    elevation["tribes"][0]["economy"]["placed"][0]["elevation"] = Value::from(20);
    let mut overlap = legal.clone();
    overlap["tribes"][1]["economy"]["placed"][0]["x"] = Value::from(10);
    let mut legacy_injection = serde_json::to_value(
        placed_world_with_generation(64, 48, genesis_core::TerrainGeneration::CoherentBiomesV2)
            .snapshot(),
    )
    .unwrap();
    legacy_injection["version"] = Value::from(7);
    for resident in legacy_injection["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    legacy_injection.as_object_mut().unwrap().remove("ecology");
    let mut false_built = legal.clone();
    false_built["tribes"][1]["economy"]["settlement"] = Value::Bool(false);
    let flooded = with_forged_terrain(
        legal.clone(),
        10,
        11,
        serde_json::json!({"x":10,"y":11,"terrain":"river","elevation":2}),
    );
    let deposit = with_forged_terrain(
        legal.clone(),
        10,
        11,
        serde_json::json!({"x":10,"y":11,"terrain":"grassland","elevation":2,
            "deposit":{"resource":"food","amount":1}}),
    );

    let encoded = serde_json::to_string(&legal).unwrap();
    for (case, forged) in [
        ("outside", edge),
        ("zero_width", size),
        ("fake_elevation", elevation),
        ("cross_tribe_overlap", overlap),
        ("legacy_injection", legacy_injection),
        ("not_built", false_built),
        ("river_cell", flooded),
        ("deposit_cell", deposit),
    ] {
        let dir = tempdir().unwrap();
        let path = dir.path().join("world.sqlite");
        save(&path, &encoded).unwrap();
        save(&path, &serde_json::to_string(&forged).unwrap()).unwrap();
        assert!(
            open_sim(&path, Slot::Current).is_err(),
            "invalid v8 or disguised legacy footprint accepted: {case}"
        );
        assert_eq!(
            load(&path, Slot::Previous).unwrap(),
            encoded,
            "lost fallback archive: {case}"
        );
        assert_eq!(
            open_sim(&path, Slot::Previous).unwrap().snapshot(),
            snapshot
        );
    }
}

// Opt in; CI can gate the correctness tests without machine timing promises.
#[test]
#[ignore = "reports local snapshot/storage timing; not a frame-rate test"]
fn report_footprint_snapshot_io_at_population_cap() {
    use genesis_core::{Command, POPULATION_LIMIT};
    use std::time::Instant;
    for dimensions in [512, 4096] {
        let mut sim = placed_world(dimensions, dimensions);
        for _ in sim.population()..POPULATION_LIMIT {
            sim.queue(Command::SpawnAt {
                species: Species::Dwarf,
                x: 20,
                y: 10,
            })
            .unwrap();
        }
        sim.step();
        assert_eq!(sim.population(), POPULATION_LIMIT);
        let dir = tempdir().unwrap();
        let path = dir.path().join("footprint-bench.sqlite");
        let start = Instant::now();
        let payload = serde_json::to_string(&sim.snapshot()).unwrap();
        let encode = start.elapsed();
        let start = Instant::now();
        save(&path, &payload).unwrap();
        let write = start.elapsed();
        let start = Instant::now();
        let reopened = open_sim(&path, Slot::Current).unwrap();
        let read = start.elapsed();
        let count: usize = reopened
            .tribes()
            .iter()
            .map(|t| t.economy.placed.len())
            .sum();
        assert_eq!(count, 3);
        assert!(
            payload.len() < 1_048_576,
            "footprint snapshot must not serialize every terrain tile"
        );
        assert_eq!(sim.snapshot(), reopened.snapshot());
        eprintln!("{dimensions}x{dimensions} population={POPULATION_LIMIT} placements={count} bytes={} encode={:?} save={:?} restore={:?}",
            payload.len(),encode,write,read);
    }
}

#[test]
fn an_old_home_can_gain_an_anchored_building_without_moving_its_legacy_settlement() {
    use genesis_core::{Building, Command, TribeAction};
    let mut original = Simulation::with_terrain_generation(
        42,
        64,
        48,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    flatten(&mut original);
    spawn(&mut original, Species::Human, 3, 9, 9);
    original.step();
    let mut legacy = serde_json::to_value(original.snapshot()).unwrap();
    legacy["version"] = Value::from(7);
    for resident in legacy["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    legacy.as_object_mut().unwrap().remove("ecology");
    let economy = legacy["tribes"][0]["economy"].as_object_mut().unwrap();
    economy.remove("placed");
    economy.insert("settlement".into(), Value::Bool(true));
    economy.insert(
        "stock".into(),
        serde_json::json!({"food":0,"wood":6,"stone":4,"planks":0}),
    );
    let encoded = serde_json::to_string(&legacy).unwrap();
    let dir = tempdir().unwrap();
    let path = dir.path().join("mixed.sqlite");
    save(&path, &encoded).unwrap();
    let mut restored = open_sim(&path, Slot::Current).unwrap();
    assert!(restored.tribes()[0].economy.placed.is_empty());
    restored
        .queue(Command::TribeAction {
            action: TribeAction::BuildAt {
                tribe_id: 1,
                building: Building::Warehouse,
                x: 8,
                y: 7,
            },
        })
        .unwrap();
    restored.step();
    let tribes = restored.tribes();
    let first = &tribes[0];
    assert_eq!((first.x, first.y), (9, 9));
    assert!(first.economy.settlement && first.economy.warehouse);
    assert_eq!(first.economy.placed.len(), 1);
    assert_eq!(first.economy.placed[0].building, Building::Warehouse);
    let snap = restored.snapshot();
    save(&path, &serde_json::to_string(&snap).unwrap()).unwrap();
    assert_eq!(open_sim(&path, Slot::Current).unwrap().snapshot(), snap);
    assert_eq!(load(&path, Slot::Previous).unwrap(), encoded);
}

#[test]
fn v14_warehouse_keeps_two_tiles_when_resaved_and_new_warehouse_uses_four() {
    use genesis_core::{Building, Command, TribeAction};
    let original =
        placed_world_with_generation(64, 48, genesis_core::TerrainGeneration::CoherentBiomesV2);
    let mut legacy = original.snapshot();
    legacy.version = 14;
    let placement = legacy.tribes[0]
        .economy
        .placed
        .iter_mut()
        .find(|p| p.building == Building::Warehouse)
        .unwrap();
    placement.height = 1;
    let old_warehouse = *placement;
    let dir = tempdir().unwrap();
    let path = dir.path().join("warehouse-v14.sqlite");
    let old = serde_json::to_string(&legacy).unwrap();
    save(&path, &old).unwrap();
    let mut restored = open_sim(&path, Slot::Current).unwrap();
    assert_eq!(load(&path, Slot::Current).unwrap(), old);
    assert_eq!(restored.building_at(8, 7), Some((1, old_warehouse)));
    assert_eq!(restored.building_at(9, 7), Some((1, old_warehouse)));
    assert_eq!(restored.building_at(8, 8), None);
    assert_eq!(restored.building_at(9, 8), None);
    restored
        .queue(Command::TribeAction {
            action: TribeAction::BuildAt {
                tribe_id: 2,
                building: Building::Warehouse,
                x: 11,
                y: 7,
            },
        })
        .unwrap();
    restored.step();
    let new_warehouse = restored.building_at(12, 8).unwrap().1;
    assert_eq!((new_warehouse.width, new_warehouse.height), (2, 2));
    for y in 7..9 {
        for x in 11..13 {
            assert_eq!(restored.building_at(x, y), Some((2, new_warehouse)));
        }
    }
    let snap = restored.snapshot();
    assert_eq!(snap.version, genesis_core::SNAPSHOT_VERSION);
    save(&path, &serde_json::to_string(&snap).unwrap()).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), old);
    assert_eq!(open_sim(&path, Slot::Current).unwrap().snapshot(), snap);
    assert_eq!(
        open_sim(&path, Slot::Previous).unwrap().building_at(8, 8),
        None
    );
    // Earlier schema cannot masquerade as containing a future 2×2 warehouse.
    let mut forged = snap.clone();
    forged.version = 14;
    assert!(Simulation::restore(forged).is_err());
    for (width, height) in [(3, 1), (1, 2), (2, 3), (0, 2)] {
        let mut forged = snap.clone();
        let p = forged.tribes[0]
            .economy
            .placed
            .iter_mut()
            .find(|p| p.building == Building::Warehouse)
            .unwrap();
        (p.width, p.height) = (width, height);
        assert!(Simulation::restore(forged).is_err());
    }
}
