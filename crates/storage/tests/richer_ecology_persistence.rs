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
