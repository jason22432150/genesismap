use genesis_core::{
    Building, Command, Deposit, EditArea, EditOperation, EventKind, MapEdit, Rect, Resource,
    Simulation, Species, Terrain,
};

fn workshop_site(sim: &mut Simulation, count: u16) {
    let plot = EditArea::Rectangle(Rect {
        x0: 1,
        y0: 1,
        x1: 30,
        y1: 22,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(2),
    ] {
        sim.edit(MapEdit {
            area: plot,
            operation,
        })
        .unwrap();
    }
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count,
        x: 12,
        y: 12,
    })
    .unwrap();
}

fn deposit(sim: &mut Simulation, x: u32, y: u32, resource: Resource, amount: u16) {
    sim.edit(MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation: EditOperation::SetDeposit(Some(Deposit { resource, amount })),
    })
    .unwrap();
}

#[test]
fn residents_build_live_housing_and_craft_only_abstract_inventory() {
    let mut sim = Simulation::with_ecology(24, 32, 24).unwrap();
    workshop_site(&mut sim, 8);
    deposit(&mut sim, 11, 12, Resource::Wood, 500);
    deposit(&mut sim, 13, 12, Resource::Stone, 500);
    deposit(&mut sim, 12, 12, Resource::Food, 1_000);
    // Provision food in multiple neighboring cells without reserving all of the
    // available clear housing/working plots.
    for (x, y) in [(10, 12), (14, 12), (12, 15), (12, 9)] {
        deposit(&mut sim, x, y, Resource::Food, 250);
    }
    let mut story = vec![];
    let mut saw_initial_center = false;
    for _ in 0..650 {
        for e in sim.step() {
            if let EventKind::Economy { event } = e.kind {
                story.push(serde_json::to_value(event).unwrap());
            }
        }
        let econ = &sim.tribes()[0].economy;
        if !saw_initial_center
            && econ
                .placed
                .iter()
                .any(|p| p.building == Building::Settlement)
        {
            assert_eq!(econ.lodging_capacity(), 20);
            assert_eq!(econ.residence_count(), 0);
            saw_initial_center = true;
        }
        assert!(econ.lodging_used <= econ.lodging_capacity());
        assert!(u32::from(econ.equipment.work_kits) + u32::from(econ.equipment.guard_kits) <= 12);
        if econ.equipment.work_kits > 0
            && econ.equipment.guard_kits > 0
            && story.iter().any(|e| e["type"] == "lodged")
        {
            break;
        }
    }
    let tribes = sim.tribes();
    let econ = &tribes[0].economy;
    assert!(
        sim.population() > 0,
        "stocked residents should continue to live"
    );
    assert!(
        econ.placed
            .iter()
            .any(|p| p.building == Building::Settlement && (p.width, p.height) == (2, 2)),
        "{econ:?}"
    );
    assert!(
        econ.placed.iter().any(|p| p.building == Building::Workshop),
        "{econ:?}"
    );
    let warehouse = econ
        .placed
        .iter()
        .find(|p| p.building == Building::Warehouse)
        .expect("residents must autonomously build a native warehouse");
    assert_eq!((warehouse.width, warehouse.height), (2, 2));
    for y in warehouse.y..warehouse.y + 2 {
        for x in warehouse.x..warehouse.x + 2 {
            assert_eq!(sim.building_at(x, y), Some((tribes[0].id, *warehouse)));
        }
    }
    assert!(saw_initial_center);
    assert_eq!(
        usize::from(econ.lodging_capacity()),
        20 + 20 * econ.residence_count()
    );
    assert!(story.iter().any(|e| e["type"] == "lodged"), "{econ:?}");
    assert!(
        econ.equipment.work_kits > 0 && econ.equipment.guard_kits > 0,
        "{econ:?}"
    );
    assert!(story
        .iter()
        .filter(|e| e["type"] == "equipment_crafted")
        .all(|e| e["resident_id"].as_u64().is_some_and(|id| id > 0)));
    let end = sim.snapshot();
    let text = serde_json::to_string(&end).unwrap();
    let mut reopened = Simulation::restore(serde_json::from_str(&text).unwrap()).unwrap();
    for _ in 0..80 {
        assert_eq!(sim.step(), reopened.step());
    }
    assert_eq!(sim.snapshot(), reopened.snapshot());
}

#[test]
fn bare_camp_has_no_lodging_or_free_equipment() {
    let mut sim = Simulation::with_dimensions(24, 32, 24).unwrap();
    workshop_site(&mut sim, 4);
    for _ in 0..400 {
        sim.step();
    }
    let tribes = sim.tribes();
    let econ = &tribes[0].economy;
    assert!(!econ.settlement && !econ.workshop && econ.placed.is_empty());
    assert_eq!((econ.lodging_used, econ.lodging_capacity()), (0, 0));
    assert!(econ.equipment.is_empty());
}

#[test]
fn sampled_natural_camp_reaches_workshop_shelter_and_both_equipment_types() {
    let sim = Simulation::with_ecology_generation(
        24,
        96,
        96,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    verify_unpainted_natural_camp(sim, 47, 15);
}

#[test]
fn v3_natural_camp_reaches_the_same_workshop_shelter_and_equipment_acceptance() {
    // A natural valley with reachable resources (no painting or free inventory).
    let sim = Simulation::with_ecology(1, 96, 96).unwrap();
    assert_eq!(
        sim.terrain_generation(),
        genesis_core::TerrainGeneration::NaturalReliefV3
    );
    verify_unpainted_natural_camp(sim, 23, 62);
}

fn verify_unpainted_natural_camp(mut sim: Simulation, x: u32, y: u32) {
    use genesis_core::{Commodity, EconomyEvent};
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 6,
        x,
        y,
    })
    .unwrap();
    let (mut food, mut wood, mut stone, mut lodged) = (false, false, false, false);
    for _ in 0..800 {
        for event in sim.step() {
            if let EventKind::Economy { event } = event.kind {
                match event {
                    EconomyEvent::Harvested {
                        resource: Commodity::Food,
                        ..
                    } => food = true,
                    EconomyEvent::Harvested {
                        resource: Commodity::Wood,
                        ..
                    } => wood = true,
                    EconomyEvent::Harvested {
                        resource: Commodity::Stone,
                        ..
                    } => stone = true,
                    EconomyEvent::Lodged { .. } => lodged = true,
                    _ => {}
                }
            }
        }
        let tribes = sim.tribes();
        let economy = &tribes[0].economy;
        if food
            && wood
            && stone
            && lodged
            && economy.equipment.work_kits > 0
            && economy.equipment.guard_kits > 0
        {
            assert!(sim.population() > 0);
            assert!(economy
                .placed
                .iter()
                .any(|p| p.building == Building::Settlement && (p.width, p.height) == (2, 2)));
            assert!(economy
                .placed
                .iter()
                .any(|p| p.building == Building::Workshop));
            assert!(
                sim.snapshot().edits.is_empty(),
                "test must not paint or replace natural terrain/resources"
            );
            return;
        }
    }
    panic!("seeded natural camp failed to progress: {:?}", sim.tribes());
}
