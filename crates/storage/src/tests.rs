use super::*;
use std::process::Command;
use tempfile::tempdir;

const A: &str = r#"{"tick":1,"世界":"古林"}"#;
const B: &str = r#"{"tick":2}"#;
const C: &str = r#"{"tick":3}"#;

#[test]
fn rotates_two_generations_and_preserves_exact_text() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("world.sqlite");
    assert!(load(&path, Slot::Current).is_err());
    assert!(!path.exists());
    save(&path, A).unwrap();
    assert_eq!(load(&path, Slot::Current).unwrap(), A);
    assert!(matches!(
        load(&path, Slot::Previous),
        Err(Error::MissingSlot(Slot::Previous))
    ));
    save(&path, B).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), A);
    save(&path, C).unwrap();
    assert_eq!(load(&path, Slot::Current).unwrap(), C);
    assert_eq!(load(&path, Slot::Previous).unwrap(), B);
}

#[test]
fn malformed_inputs_do_not_rotate_or_create() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("world.sqlite");
    assert!(matches!(save(&path, "[]"), Err(Error::InvalidSnapshot)));
    assert!(!path.exists());
    save(&path, A).unwrap();
    save(&path, B).unwrap();
    for bad in ["{", "null", "{}{}", "{broken}", "{} trailing"] {
        assert!(matches!(save(&path, bad), Err(Error::InvalidSnapshot)));
    }
    assert_eq!(load(&path, Slot::Current).unwrap(), B);
    assert_eq!(load(&path, Slot::Previous).unwrap(), A);
}

#[test]
fn rejects_foreign_and_future_schemas_without_overwriting() {
    let dir = tempdir().unwrap();
    let foreign = dir.path().join("other.sqlite");
    let db = Connection::open(&foreign).unwrap();
    db.execute_batch("CREATE TABLE other(x); INSERT INTO other VALUES(33)")
        .unwrap();
    assert!(matches!(save(&foreign, A), Err(Error::NotGenesisMap)));
    assert_eq!(
        db.query_row("SELECT x FROM other", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        33
    );
    let path = dir.path().join("future.sqlite");
    save(&path, A).unwrap();
    let db = Connection::open(&path).unwrap();
    db.pragma_update(None, "user_version", 99).unwrap();
    assert!(matches!(save(&path, B), Err(Error::UnsupportedSchema(99))));
    assert!(matches!(
        load(&path, Slot::Current),
        Err(Error::UnsupportedSchema(99))
    ));
    assert_eq!(
        db.query_row("SELECT payload FROM snapshots WHERE slot=0", [], |r| r
            .get::<_, String>(
            0
        ))
        .unwrap(),
        A
    );
}

#[test]
fn bad_current_never_overwrites_recoverable_previous() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("corrupt.sqlite");
    save(&path, A).unwrap();
    save(&path, B).unwrap();
    Connection::open(&path)
        .unwrap()
        .execute("UPDATE snapshots SET payload='no JSON' WHERE slot=0", [])
        .unwrap();
    assert!(matches!(
        load(&path, Slot::Current),
        Err(Error::InvalidSnapshot)
    ));
    assert!(matches!(save(&path, C), Err(Error::InvalidSnapshot)));
    assert_eq!(load(&path, Slot::Previous).unwrap(), A);
}

#[test]
fn interrupted_child_retains_both_prior_commits() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("crash.sqlite");
    save(&path, A).unwrap();
    save(&path, B).unwrap();
    let result = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "tests::crash_worker", "--ignored"])
        .env("GENESIS_STORAGE_TEST_PATH", &path)
        .status()
        .unwrap();
    assert_eq!(
        result.code(),
        Some(86),
        "worker did not reach the pre-commit point"
    );
    // Prove the child didn't merely exit before entering the write transaction.
    assert!(dir.path().join("crash.sqlite-journal").is_file());
    assert_eq!(load(&path, Slot::Current).unwrap(), B);
    assert_eq!(load(&path, Slot::Previous).unwrap(), A);
    save(&path, C).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), B);
}

#[test]
#[ignore = "child process for interrupted_child_retains_both_prior_commits"]
fn crash_worker() {
    let Some(path) = std::env::var_os("GENESIS_STORAGE_TEST_PATH") else {
        return;
    };
    let big = format!(r#"{{"data":"{}"}}"#, "x".repeat(3 * 1024 * 1024));
    // Exercise the production rotation and insert, but terminate the process
    // with an open transaction: Rust/SQLite destructors cannot roll it back.
    save_with(Path::new(&path), &big, |_| std::process::exit(86)).unwrap();
    panic!("crash hook was not called");
}

#[test]
fn restores_actual_core_snapshot() {
    use genesis_core::{Simulation, Snapshot};
    let dir = tempdir().unwrap();
    let path = dir.path().join("core.sqlite");
    let snap = Simulation::new(42).snapshot();
    save(&path, &serde_json::to_string(&snap).unwrap()).unwrap();
    let from_disk: Snapshot = serde_json::from_str(&load(&path, Slot::Current).unwrap()).unwrap();
    assert_eq!(Simulation::restore(from_disk).unwrap().snapshot(), snap);
}

#[test]
fn v1_sqlite_generation_is_readable_after_current_map_edit_and_save() {
    use genesis_core::{
        Deposit, EditArea, EditOperation, MapEdit, Resource, Simulation, Snapshot, Terrain,
    };
    // The P01 shape contained neither elevation nor a resource key. Seed 0
    // has grassland at the origin, so forest is a valid terrain-only override.
    let v1 = r#"{
        "version": 1, "seed": 0, "tick": 4, "rng_state": 0,
        "width": 512, "height": 512, "entities": [],
        "edits": [{"x": 0, "y": 0, "terrain": "forest"}], "pending": []
    }"#;
    let dir = tempdir().unwrap();
    let path = dir.path().join("upgrade.sqlite");
    save(&path, v1).unwrap();
    let reopen = |slot| {
        let from_disk: Snapshot = serde_json::from_str(&load(&path, slot).unwrap()).unwrap();
        Simulation::restore(from_disk).unwrap()
    };
    let mut sim = reopen(Slot::Current);
    let original = sim.tile_at(0, 0).unwrap();
    assert_eq!(original.terrain, Terrain::Forest);
    assert!(original.deposit.is_none());
    assert_eq!(sim.tick(), 4);
    let area = EditArea::Brush {
        x: 0,
        y: 0,
        radius: 0,
    };
    sim.edit(MapEdit {
        area,
        operation: EditOperation::SetElevation(12),
    })
    .unwrap();
    let stone = Deposit {
        resource: Resource::Stone,
        amount: 700,
    };
    sim.edit(MapEdit {
        area,
        operation: EditOperation::SetDeposit(Some(stone)),
    })
    .unwrap();
    let current = sim.snapshot();
    assert_eq!(current.version, genesis_core::SNAPSHOT_VERSION);
    save(&path, &serde_json::to_string(&current).unwrap()).unwrap();
    let restored = reopen(Slot::Current);
    assert_eq!(restored.snapshot(), current);
    let tile = restored.tile_at(0, 0).unwrap();
    assert_eq!(
        (tile.terrain, tile.elevation, tile.deposit),
        (Terrain::Forest, 12, Some(stone))
    );
    assert_eq!(load(&path, Slot::Previous).unwrap(), v1);
    assert_eq!(reopen(Slot::Previous).tile_at(0, 0), Some(original));
}

#[test]
fn v2_sqlite_lifecycle_migration_keeps_previous_generation() {
    use genesis_core::{Simulation, Snapshot};
    let v2 = r#"{
        "version": 2, "seed": 42, "tick": 25, "rng_state": 19, "width": 32, "height": 32,
        "entities": [{"id":1,"species":"dwarf","x":1,"y":1}], "edits":[], "pending":[]
    }"#;
    let root = tempdir().unwrap();
    let path = root.path().join("legacy-editor.sqlite");
    save(&path, v2).unwrap();
    let mut world = Simulation::restore(
        serde_json::from_str::<Snapshot>(&load(&path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(world.residents()[0].age_ticks, 0);
    assert_eq!(world.residents()[0].health, 100);
    world.step();
    let current = serde_json::to_string(&world.snapshot()).unwrap();
    save(&path, &current).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), v2);
    let reopened = Simulation::restore(
        serde_json::from_str::<Snapshot>(&load(&path, Slot::Current).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(reopened.snapshot(), world.snapshot());
}
