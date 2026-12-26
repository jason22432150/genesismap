//! A real SQLite round trip for personal memories, kinship and civilization events.
use genesis_core::{Simulation, Snapshot};
use genesis_storage::{load, save, Slot};

#[test]
fn chronicle_survives_sqlite_and_keeps_living_after_reopening() {
    let mut world = Simulation::civilization_demo().unwrap();
    for _ in 0..240 {
        world.step();
    }
    let snapshot = world.snapshot();
    assert!(snapshot.civilization.as_ref().unwrap().history.len() > 10);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("chronicle.sqlite");
    save(&path, &serde_json::to_string(&snapshot).unwrap()).unwrap();
    let payload = load(&path, Slot::Current).unwrap();
    let mut restored =
        Simulation::restore(serde_json::from_str::<Snapshot>(&payload).unwrap()).unwrap();
    assert_eq!(restored.snapshot(), snapshot);
    for _ in 0..180 {
        world.step();
        restored.step();
    }
    assert_eq!(world.snapshot(), restored.snapshot());
}
