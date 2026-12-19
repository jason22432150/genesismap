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
