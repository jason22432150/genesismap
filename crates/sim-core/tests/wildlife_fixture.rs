use genesis_core::{EditArea, EditOperation, MapEdit, Rect, Simulation, Terrain};

#[test]
fn native_wildlife_snapshot_contains_independent_living_animals() {
    let mut sim = Simulation::with_ecology(27, 32, 32).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 31,
            y1: 15,
        }),
        operation: EditOperation::SetTerrain(Terrain::River),
    })
    .unwrap();
    for _ in 0..800 {
        sim.step();
    }
    let snapshot = serde_json::to_value(sim.snapshot()).unwrap();
    assert_eq!(snapshot["version"], genesis_core::SNAPSHOT_VERSION);
    let animals = snapshot["wildlife"]["animals"]
        .as_array()
        .expect("independent wildlife state");
    assert!(!animals.is_empty());
    assert!(animals.len() <= 512);
    assert!(animals.iter().any(|a| a["species"] == "fish"));
    for animal in animals {
        let x = animal["x"].as_u64().unwrap() as u32;
        let y = animal["y"].as_u64().unwrap() as u32;
        assert_eq!(
            sim.tile_at(x, y).unwrap().terrain == Terrain::River,
            animal["species"] == "fish"
        );
    }
}

fn river_fixture() -> Simulation {
    let mut s = Simulation::with_ecology(27, 32, 32).unwrap();
    for (terrain, y0, y1) in [(Terrain::Desert, 0, 31), (Terrain::River, 15, 15)] {
        s.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0,
                x1: 31,
                y1,
            }),
            operation: EditOperation::SetTerrain(terrain),
        })
        .unwrap();
    }
    for _ in 0..1000 {
        s.step();
    }
    s
}
#[test]
fn resident_harvests_fish_once_only_from_shore_and_replays() {
    use genesis_core::{AnimalEventType, AnimalSpecies, Command, Species};
    let mut s = river_fixture();
    let fish = s
        .wildlife()
        .unwrap()
        .animals
        .iter()
        .find(|a| a.species == AnimalSpecies::Fish)
        .unwrap()
        .clone();
    s.queue(Command::SpawnAt {
        species: Species::Human,
        x: fish.x,
        y: fish.y - 1,
    })
    .unwrap();
    s.step();
    let mut snap = s.snapshot();
    snap.entities[0].hunger = 80;
    snap.entities[0].age_ticks = 20;
    snap.entities[0].energy = 100;
    snap.entities[0].food = 0;
    let mut s = Simulation::restore(snap).unwrap();
    let mut replay = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&s.snapshot()).unwrap()).unwrap(),
    )
    .unwrap();
    let mut first_hit = false;
    let mut harvested = false;
    for _ in 0..100 {
        assert_eq!(s.step(), replay.step());
        assert_eq!(s.snapshot(), replay.snapshot());
        let w = s.wildlife().unwrap();
        if let Some(e) = w.events.back().filter(|e| e.tick == s.tick()) {
            assert_eq!(e.species, AnimalSpecies::Fish);
            assert!(s
                .residents()
                .iter()
                .all(|r| s.terrain_at(r.x, r.y) != Some(Terrain::River)));
            if e.kind == AnimalEventType::Hit {
                assert_eq!(e.food, 0);
                assert_eq!(s.residents()[0].food, 0);
                assert!(w.animals.iter().any(|a| a.id == e.animal_id
                    && a.health < a.max_health
                    && a.state == genesis_core::AnimalState::Fleeing));
                first_hit = true;
            } else {
                assert!(first_hit);
                assert_eq!(s.residents()[0].food, e.food);
                assert!(!w.animals.iter().any(|a| a.id == e.animal_id));
                assert_eq!(
                    w.events
                        .iter()
                        .filter(
                            |r| r.animal_id == e.animal_id && r.kind == AnimalEventType::Harvested
                        )
                        .count(),
                    1
                );
                harvested = true;
                break;
            }
        }
    }
    assert!(
        first_hit && harvested,
        "native hungry resident must actually obtain fish"
    );
}

#[test]
fn invalidated_habitat_removes_animals_without_food_event() {
    let mut s = river_fixture();
    assert!(!s.wildlife().unwrap().animals.is_empty());
    s.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 15,
            x1: 31,
            y1: 15,
        }),
        operation: EditOperation::SetTerrain(Terrain::Desert),
    })
    .unwrap();
    assert!(s.wildlife().unwrap().animals.is_empty());
    assert!(s.wildlife().unwrap().events.is_empty());
    assert_eq!(
        Simulation::restore(s.snapshot()).unwrap().snapshot(),
        s.snapshot()
    );
}
#[test]
fn version_20_rejects_duplicate_invalid_and_missing_wildlife_state() {
    let s = river_fixture();
    let snap = s.snapshot();
    let mut missing = snap.clone();
    missing.wildlife = None;
    assert!(Simulation::restore(missing.clone()).is_err());
    assert!(serde_json::from_value::<genesis_core::Snapshot>(
        serde_json::to_value(missing).unwrap()
    )
    .is_err());
    let mut duplicate = snap.clone();
    let w = duplicate.wildlife.as_mut().unwrap();
    w.animals.push(w.animals[0].clone());
    assert!(Simulation::restore(duplicate).is_err());
    let mut bad = snap;
    bad.wildlife.as_mut().unwrap().animals[0].health = 0;
    assert!(Simulation::restore(bad).is_err());
}

#[test]
fn ordinary_resident_harvests_real_land_animal_into_bounded_food() {
    use genesis_core::{
        AnimalEventType, AnimalSpecies, Command, Deposit, EcologyKind, Resource, Species,
        MAX_CARRIED_FOOD,
    };
    let mut s = Simulation::with_ecology(27, 32, 32).unwrap();
    s.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 31,
            y1: 31,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    // Isolate the animal action from fruit without bypassing native movement or harvest.
    let fruit: Vec<_> = (0..32)
        .flat_map(|y| (0..32).map(move |x| (x, y)))
        .filter(|&(x, y)| {
            s.ecology_at(x, y)
                .is_some_and(|v| v.kind == EcologyKind::Fruit)
        })
        .collect();
    for (x, y) in fruit {
        s.edit(MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Wood,
                amount: 1,
            })),
        })
        .unwrap();
    }
    for _ in 0..400 {
        s.step();
    }
    let animal = s
        .wildlife()
        .unwrap()
        .animals
        .iter()
        .find(|a| a.species != AnimalSpecies::Fish)
        .unwrap()
        .clone();
    s.queue(Command::SpawnAt {
        species: Species::Human,
        x: animal.x,
        y: animal.y,
    })
    .unwrap();
    s.step();
    let mut snap = s.snapshot();
    snap.entities[0].hunger = 80;
    snap.entities[0].energy = 100;
    snap.entities[0].age_ticks = 20;
    let mut s = Simulation::restore(snap).unwrap();
    let mut hit_ids = std::collections::BTreeSet::new();
    for _ in 0..130 {
        s.step();
        let w = s.wildlife().unwrap();
        if let Some(e) = w.events.back().filter(|e| e.tick == s.tick()) {
            assert_ne!(e.species, AnimalSpecies::Fish);
            if e.kind == AnimalEventType::Hit {
                assert_eq!(e.food, 0);
                hit_ids.insert(e.animal_id);
                assert_eq!(s.residents()[0].food, 0);
            } else {
                assert!(hit_ids.contains(&e.animal_id));
                assert_eq!(s.residents()[0].food, e.food);
                assert!(e.food > 0 && e.food <= MAX_CARRIED_FOOD);
                assert!(!w.animals.iter().any(|a| a.id == e.animal_id));
                assert_eq!(
                    w.events
                        .iter()
                        .filter(
                            |r| r.animal_id == e.animal_id && r.kind == AnimalEventType::Harvested
                        )
                        .count(),
                    1
                );
                return;
            }
        }
    }
    panic!("normal foraging must harvest an actual land animal, not only fish");
}

#[test]
fn v19_partial_wildlife_converts_only_remaining_yield() {
    use genesis_core::{EcologyChange, EcologyKind, Snapshot};
    let mut sim = Simulation::with_ecology(27, 32, 32).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 31,
            y1: 31,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    let p = (0..32)
        .flat_map(|y| (0..32).map(move |x| (x, y)))
        .find(|&(x, y)| {
            sim.ecology_at(x, y)
                .is_some_and(|v| v.kind == EcologyKind::Wildlife && v.available > 3)
        })
        .unwrap();
    let mut snap = sim.snapshot();
    snap.version = 19;
    snap.wildlife = None;
    snap.ecology.changes.push(EcologyChange {
        x: p.0,
        y: p.1,
        remaining: 3,
        exhausted_at: None,
    });
    let old = serde_json::to_string(&snap).unwrap();
    let mut sim = Simulation::restore(serde_json::from_str::<Snapshot>(&old).unwrap()).unwrap();
    assert_eq!(sim.ecology_at(p.0, p.1).unwrap().available, 3);
    for _ in 0..300 {
        sim.step();
        let val = serde_json::to_value(sim.snapshot()).unwrap();
        if let Some(a) = val["wildlife"]["animals"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| {
                a["species"] != "fish" && a["origin"] == serde_json::json!([p.0 / 8, p.1 / 8])
            })
        {
            assert_eq!(a["food"], 3);
            return;
        }
    }
    panic!("remaining regional yield must be converted without minting food");
}
