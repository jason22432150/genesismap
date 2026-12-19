// This JSON came from the native Godot 4.4.1 executable built at
// 2422c7d17aab08518f76c41cb353b293ebb5731c37f3debc234dcef99423ecd9
// (Draft #15), not from a modern snapshot relabeled as v8. It is a synthetic
// 64x64 seeded world with authored goods, a camp and an explicit settlement.
use genesis_core::{Building, Resource, Simulation, Snapshot};
use genesis_storage::{load, save, Slot};

const PREVIEW_V8: &str = include_str!("fixtures/preview_v8_2422c7d.json");

#[test]
fn previous_preview_remains_byte_exact_until_player_resaves() {
    let payload = PREVIEW_V8.trim_end();
    let older: serde_json::Value = serde_json::from_str(payload).unwrap();
    assert_eq!(older["version"], 8);
    assert!(older.get("ecology").is_none());
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("preview.sqlite3");
    save(&path, payload).unwrap();
    let file = std::fs::read(&path).unwrap();

    let old_text = load(&path, Slot::Current).unwrap();
    assert_eq!(payload, old_text);
    let decoded: Snapshot = serde_json::from_str(&old_text).unwrap();
    let mut world = Simulation::restore(decoded).unwrap();
    assert_eq!(
        (world.width(), world.height(), world.seed()),
        (64, 64, 2422)
    );
    assert_eq!(world.residents().len(), 8);
    assert!(!world.ecology_enabled());
    let (_, old_home) = world
        .building_at(22, 21)
        .expect("native old 2x2 settlement");
    assert_eq!(old_home.building, Building::Settlement);
    assert_eq!(
        (old_home.x, old_home.y, old_home.width, old_home.height),
        (21, 20, 2, 2)
    );
    for (x, y, kind, amount) in [
        (18, 20, Resource::Food, 48),
        (19, 20, Resource::Wood, 48),
        (20, 19, Resource::Stone, 38),
    ] {
        let stockpile = world.tile_at(x, y).unwrap().deposit.unwrap();
        assert_eq!((stockpile.resource, stockpile.amount), (kind, amount));
    }
    assert!(world.enable_ecology());
    assert!(!world.enable_ecology());
    assert_eq!(world.building_at(22, 21).unwrap().1, old_home);
    assert!(world.ecology_at(22, 21).is_none());
    assert!(world.ecology_at(19, 20).is_none());
    assert_eq!(std::fs::read(&path).unwrap(), file);

    let updated = serde_json::to_string(&world.snapshot()).unwrap();
    save(&path, &updated).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), payload);
    let again = load(&path, Slot::Current).unwrap();
    let restored = Simulation::restore(serde_json::from_str(&again).unwrap()).unwrap();
    assert!(restored.ecology_enabled());
    assert_eq!(restored.building_at(22, 21).unwrap().1, old_home);
    assert_eq!(
        restored.tile_at(19, 20).unwrap().deposit.unwrap().amount,
        48
    );
}
