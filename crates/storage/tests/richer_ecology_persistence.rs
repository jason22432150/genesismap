use genesis_core::{
    Deposit, EcologyKind, EditArea, EditOperation, MapEdit, RandomSite, Rect, Resource, Simulation,
    Snapshot, Terrain, TerrainGeneration,
};
use genesis_storage::{load, load_readonly, save, Slot};
use tempfile::tempdir;

fn scene(richer: bool) -> Simulation {
    let mut sim =
        Simulation::with_terrain_generation(587, 64, 64, TerrainGeneration::CoherentBiomesV2)
            .unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 63,
            y1: 63,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: 7,
            y: 7,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Wood,
            amount: 13,
        })),
    })
    .unwrap();
    if richer {
        assert!(sim.enable_richer_ecology());
    } else {
        assert!(sim.enable_ecology());
    }
    sim
}
#[test]
fn v20_sqlite_stays_byte_identical_on_read_and_v21_richer_roundtrips() {
    let dir = tempdir().unwrap();
    let old = dir.path().join("v20.sqlite");
    let current = dir.path().join("v21.sqlite");
    let mut legacy = scene(false);
    for _ in 0..30 {
        legacy.step();
    }
    let mut v20 = legacy.snapshot();
    v20.version = 20;
    let payload = serde_json::to_string(&v20).unwrap();
    save(&old, &payload).unwrap();
    let bytes = std::fs::read(&old).unwrap();
    let mut restored = Simulation::restore(
        serde_json::from_str::<Snapshot>(&load_readonly(&old, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert!(!restored.richer_ecology_enabled());
    for _ in 0..60 {
        assert_eq!(legacy.step(), restored.step());
    }
    assert_eq!(legacy.snapshot(), restored.snapshot());
    assert_eq!(std::fs::read(&old).unwrap(), bytes);
    assert_eq!(load_readonly(&old, Slot::Current).unwrap(), payload);

    let legacy_fresh = scene(false);
    let rich = scene(true);
    let p = (0..64)
        .flat_map(|y| (0..64).map(move |x| (x, y)))
        .find(|&(x, y)| {
            legacy_fresh.ecology_at(x, y).is_none()
                && rich
                    .ecology_at(x, y)
                    .is_some_and(|v| v.kind == EcologyKind::Fruit)
        })
        .unwrap();
    let mut fixture = rich.snapshot();
    fixture.ecology.extra_fruit = Some(vec![RandomSite {
        x: p.0,
        y: p.1,
        kind: EcologyKind::Fruit,
        remaining: 7,
    }]);
    let mut rich = Simulation::restore(fixture).unwrap();
    assert_eq!(rich.ecology_at(p.0, p.1).unwrap().available, 7);
    let snapshot = rich.snapshot();
    save(&current, &serde_json::to_string(&snapshot).unwrap()).unwrap();
    let mut restored =
        Simulation::restore(serde_json::from_str(&load(&current, Slot::Current).unwrap()).unwrap())
            .unwrap();
    assert!(restored.richer_ecology_enabled());
    assert_eq!(restored.snapshot(), snapshot);
    for _ in 0..60 {
        assert_eq!(rich.step(), restored.step());
    }
    assert_eq!(rich.snapshot(), restored.snapshot());
    assert_eq!(std::fs::read(&old).unwrap(), bytes);
}

#[test]
fn v21_is_unchanged_and_current_economic_state_replays_after_sqlite_reopen() {
    use genesis_core::Command;
    let dir = tempdir().unwrap();
    let old = dir.path().join("old-v21.sqlite");
    let current = dir.path().join("economy-current.sqlite");
    let mut legacy = scene(true).snapshot();
    legacy.version = 21;
    save(&old, &serde_json::to_string(&legacy).unwrap()).unwrap();
    let original = std::fs::read(&old).unwrap();
    let legacy_world = Simulation::restore(
        serde_json::from_str(&load_readonly(&old, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert!(legacy_world.economic_development().is_none());
    assert_eq!(std::fs::read(&old).unwrap(), original);

    let mut sim = scene(true);
    assert!(sim.enable_economic_development());
    assert!(sim.set_economic_hazards(false, true));
    sim.queue(Command::FoundTribe {
        species: genesis_core::Species::Human,
        count: 8,
        x: 10,
        y: 10,
    })
    .unwrap();
    for _ in 0..50 {
        sim.step();
    }
    let before = sim.snapshot();
    save(&current, &serde_json::to_string(&before).unwrap()).unwrap();
    let mut reopened =
        Simulation::restore(serde_json::from_str(&load(&current, Slot::Current).unwrap()).unwrap())
            .unwrap();
    assert_eq!(reopened.snapshot(), before);
    for _ in 0..120 {
        assert_eq!(sim.step(), reopened.step());
    }
    assert_eq!(sim.snapshot(), reopened.snapshot());
    assert_eq!(std::fs::read(&old).unwrap(), original);
}

#[test]
fn v22_economy_preserves_original_bytes_and_current_crop_plan_reopens() {
    use genesis_core::{Command, CropRecipe, Species, SNAPSHOT_VERSION};
    let dir = tempdir().unwrap();
    let old_path = dir.path().join("old-v22.sqlite");
    let new_path = dir.path().join("new-current.sqlite");
    let mut sim = scene(true);
    assert!(sim.enable_economic_development());
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 8,
        x: 10,
        y: 10,
    })
    .unwrap();
    sim.step();
    let mut original = sim.snapshot();
    original.version = 22;
    save(&old_path, &serde_json::to_string(&original).unwrap()).unwrap();
    let bytes = std::fs::read(&old_path).unwrap();
    let mut restored = Simulation::restore(
        serde_json::from_str(&load_readonly(&old_path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert!(restored
        .economic_development()
        .unwrap()
        .commerce
        .roads()
        .is_empty());
    assert!(restored.set_crop_recipe(1, CropRecipe::custom(1, 3, 7).unwrap()));
    assert_eq!(SNAPSHOT_VERSION, 24);
    let new = restored.snapshot();
    save(&new_path, &serde_json::to_string(&new).unwrap()).unwrap();
    let mut reopened = Simulation::restore(
        serde_json::from_str(&load(&new_path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(reopened.snapshot(), new);
    for _ in 0..60 {
        assert_eq!(restored.step(), reopened.step());
    }
    assert_eq!(restored.snapshot(), reopened.snapshot());
    assert_eq!(std::fs::read(&old_path).unwrap(), bytes);
}

#[test]
fn v23_remains_byte_identical_and_v24_building_condition_reopens() {
    use genesis_core::{MapPreset, Scenario, Species, VillageSpec, WorldSetup};
    let dir = tempdir().unwrap();
    let old_path = dir.path().join("old-v23.sqlite");
    let new_path = dir.path().join("building-v24.sqlite");
    let mut sim = Simulation::configured_playable_world(&WorldSetup {
        scenario: Scenario::Civilization,
        map: MapPreset::Plain,
        seed: 31,
        width: 80,
        height: 64,
        villages: [Species::Human, Species::Elf, Species::Dwarf]
            .into_iter()
            .map(|species| VillageSpec { species, count: 8 })
            .collect(),
    })
    .unwrap();
    let mut old = sim.snapshot();
    old.version = 23;
    save(&old_path, &serde_json::to_string(&old).unwrap()).unwrap();
    let bytes = std::fs::read(&old_path).unwrap();
    let mut restored = Simulation::restore(
        serde_json::from_str(&load_readonly(&old_path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    for _ in 0..140 {
        assert_eq!(sim.step(), restored.step());
    }
    let current = restored.snapshot();
    assert!(current
        .economic_development
        .as_ref()
        .unwrap()
        .towns
        .values()
        .any(|t| !t.building_conditions.is_empty()));
    save(&new_path, &serde_json::to_string(&current).unwrap()).unwrap();
    let mut reopened = Simulation::restore(
        serde_json::from_str(&load(&new_path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(reopened.snapshot(), current);
    for _ in 0..120 {
        assert_eq!(restored.step(), reopened.step());
    }
    assert_eq!(restored.snapshot(), reopened.snapshot());
    assert_eq!(std::fs::read(&old_path).unwrap(), bytes);
}
