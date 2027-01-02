use genesis_core::{Command, Simulation, Snapshot, Species, SNAPSHOT_VERSION};
use genesis_storage::{load, save, Slot};
use serde_json::{json, Value};
use tempfile::tempdir;

fn v13_payload() -> Value {
    let mut sim = Simulation::with_terrain_generation(
        42,
        32,
        32,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    sim.queue(Command::Spawn {
        species: Species::Human,
    })
    .unwrap();
    sim.step();
    let mut payload = serde_json::to_value(sim.snapshot()).unwrap();
    payload["version"] = json!(13);
    for resident in payload["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    payload
}

#[test]
fn legacy_v13_load_preserves_bytes_then_canonically_saves_as_current() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("v13.sqlite");
    let old = serde_json::to_string(&v13_payload()).unwrap();
    save(&path, &old).unwrap();
    let prior = std::fs::read(&path).unwrap();
    let decoded: Snapshot = serde_json::from_str(&load(&path, Slot::Current).unwrap()).unwrap();
    assert_eq!(decoded.version, 13);
    let actual = Simulation::restore(decoded).unwrap().snapshot();
    assert_eq!(actual.version, SNAPSHOT_VERSION);
    assert_eq!(SNAPSHOT_VERSION, 22);
    assert_eq!(std::fs::read(&path).unwrap(), prior);
    assert_eq!(load(&path, Slot::Current).unwrap(), old);
    let current = serde_json::to_string(&actual).unwrap();
    save(&path, &current).unwrap();
    assert_eq!(load(&path, Slot::Previous).unwrap(), old);
    let reopened =
        Simulation::restore(serde_json::from_str(&load(&path, Slot::Current).unwrap()).unwrap())
            .unwrap();
    assert_eq!(reopened.snapshot(), actual);
}

fn known_food() -> Value {
    json!({
        "observed": [{"point": [2, 3], "seen": 1, "available": true}],
        "visited": [[1, 2]],
        "goal": {"point": [2, 3], "food": true},
        "bearing": 1
    })
}

fn v14_with_food() -> Value {
    let mut payload = v13_payload();
    payload["version"] = json!(14);
    payload["entities"][0]["food_knowledge"] = known_food();
    payload
}

#[test]
fn v14_food_knowledge_survives_sqlite_roundtrip() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("v14.sqlite");
    let mut snapshot: Snapshot = serde_json::from_value(v14_with_food()).unwrap();
    let mut original = Simulation::restore(snapshot.clone()).unwrap();
    snapshot.version = SNAPSHOT_VERSION;
    assert_eq!(original.snapshot(), snapshot);
    let serialized = serde_json::to_string(&snapshot).unwrap();
    save(&path, &serialized).unwrap();
    let mut restored =
        Simulation::restore(serde_json::from_str(&load(&path, Slot::Current).unwrap()).unwrap())
            .unwrap();
    assert_eq!(restored.snapshot(), snapshot);
    assert_eq!(
        serde_json::to_value(restored.snapshot()).unwrap()["entities"][0]["food_knowledge"],
        known_food()
    );
    for _ in 0..32 {
        assert_eq!(restored.step(), original.step());
        assert_eq!(restored.snapshot(), original.snapshot());
    }
}

#[test]
fn legacy_snapshot_rejects_nonempty_food_memory_on_wire_and_typed_restore() {
    let mut legacy = v14_with_food();
    legacy["version"] = json!(13);
    assert!(serde_json::from_value::<Snapshot>(legacy).is_err());
    let mut valid: Snapshot = serde_json::from_value(v14_with_food()).unwrap();
    valid.version = 13;
    let Err(reason) = Simulation::restore(valid) else {
        panic!("old schema accepted food memory");
    };
    assert!(
        reason.contains("legacy snapshot contains food knowledge"),
        "{reason}"
    );
}

#[test]
fn malformed_food_memory_rejects_out_of_bounds_duplicate_excess_and_future_values() {
    let mut invalid = Vec::new();
    let mut knowledge = known_food();
    knowledge["observed"][0]["point"] = json!([32, 3]);
    invalid.push(("observation bounds", knowledge.clone()));
    knowledge = known_food();
    knowledge["observed"][0]["seen"] = json!(2);
    invalid.push(("future observation", knowledge.clone()));
    knowledge = known_food();
    knowledge["visited"] = json!([[1, 32]]);
    invalid.push(("visited bounds", knowledge.clone()));
    knowledge = known_food();
    knowledge["goal"]["point"] = json!([2, 32]);
    invalid.push(("goal bounds", knowledge.clone()));
    knowledge = known_food();
    knowledge["bearing"] = json!(4);
    invalid.push(("bearing bounds", knowledge.clone()));
    knowledge = known_food();
    knowledge["observed"] = json!([
        {"point":[2,3],"seen":1,"available":true},
        {"point":[2,3],"seen":1,"available":true}
    ]);
    invalid.push(("duplicate observations", knowledge.clone()));
    knowledge = known_food();
    knowledge["visited"] = json!([[1, 2], [1, 2]]);
    invalid.push(("duplicate visits", knowledge.clone()));
    knowledge = known_food();
    knowledge["observed"] = json!((0..9)
        .map(|x| json!({"point":[x,0],"seen":1,"available":true}))
        .collect::<Vec<_>>());
    invalid.push(("observations capacity", knowledge.clone()));
    knowledge = known_food();
    knowledge["visited"] = json!((0..33)
        .map(|index| [index % 32, index / 32])
        .collect::<Vec<_>>());
    invalid.push(("visited capacity", knowledge));

    let mut knowledge = known_food();
    knowledge["survey_origin"] = json!([32, 0]);
    invalid.push(("survey origin bounds", knowledge));
    let mut knowledge = known_food();
    knowledge["survey_leg"] = json!(5);
    invalid.push(("survey leg bounds", knowledge));

    for (label, knowledge) in invalid {
        let mut wire = v14_with_food();
        wire["entities"][0]["food_knowledge"] = knowledge;
        // Validation can happen at either the closed serde boundary or restore.
        if let Ok(value) = serde_json::from_value::<Snapshot>(wire) {
            let Err(reason) = Simulation::restore(value) else {
                panic!("accepted invalid food knowledge: {label}");
            };
            assert!(
                reason.contains("invalid resident food knowledge"),
                "{label}: {reason}"
            );
        }
    }

    let mut wire = v14_with_food();
    wire["entities"][0]["food_knowledge"]["unknown"] = json!(1);
    assert!(serde_json::from_value::<Snapshot>(wire).is_err());
}

#[test]
fn omitted_and_explicit_empty_food_memory_have_one_canonical_snapshot() {
    let mut omitted = v13_payload();
    omitted["version"] = json!(14);
    let mut empty = omitted.clone();
    empty["entities"][0]["food_knowledge"] = json!({
        "observed": [], "visited": [], "goal": null, "bearing":0
    });
    let restore = |wire| {
        Simulation::restore(serde_json::from_value::<Snapshot>(wire).unwrap())
            .unwrap()
            .snapshot()
    };
    let canonical = restore(omitted);
    assert_eq!(restore(empty), canonical);
    assert_eq!(canonical.entities[0].food_knowledge, Default::default());
    assert!(serde_json::to_value(canonical).unwrap()["entities"][0]
        .get("food_knowledge")
        .is_none());
}
