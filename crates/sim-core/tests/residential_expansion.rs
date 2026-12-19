use genesis_core::{
    Building, Command, Commodity, Deposit, EconomyEvent, EconomyRejection, EditArea, EditError,
    EditOperation, EventKind, MapEdit, PlacedBuilding, Rect, ResidentialExpansion, Resource,
    Simulation, Species, Stock, Terrain, TribeAction,
};

fn tile(x: u32, y: u32, operation: EditOperation) -> MapEdit {
    MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation,
    }
}

fn flat(sim: &mut Simulation, terrain: Terrain) {
    let area = EditArea::Rectangle(Rect {
        x0: 0,
        y0: 0,
        x1: sim.width() - 1,
        y1: sim.height() - 1,
    });
    for operation in [
        EditOperation::SetTerrain(terrain),
        EditOperation::SetElevation(0),
    ] {
        sim.edit(MapEdit { area, operation }).unwrap();
    }
}

fn deposit(sim: &mut Simulation, x: u32, y: u32, resource: Resource, amount: u16) {
    sim.edit(tile(
        x,
        y,
        EditOperation::SetDeposit(Some(Deposit { resource, amount })),
    ))
    .unwrap();
}

fn found(sim: &mut Simulation, count: u16, x: u32, y: u32) {
    sim.queue(Command::FoundTribe {
        species: Species::Elf,
        count,
        x,
        y,
    })
    .unwrap();
    assert!(sim
        .step()
        .iter()
        .any(|e| matches!(e.kind, EventKind::TribeFounded { .. })));
}

fn apply(sim: &mut Simulation, action: TribeAction) -> EconomyEvent {
    sim.queue(Command::TribeAction { action }).unwrap();
    sim.step()
        .into_iter()
        .find_map(|event| match event.kind {
            EventKind::Economy { event } => Some(event),
            _ => None,
        })
        .unwrap()
}

fn construct(sim: &mut Simulation, kind: Building, x: u32, y: u32) -> PlacedBuilding {
    let placement = sim.check_build_at(1, kind, x, y).unwrap();
    assert_eq!(
        apply(
            sim,
            TribeAction::BuildAt {
                tribe_id: 1,
                building: kind,
                x,
                y,
            },
        ),
        EconomyEvent::BuiltAt {
            tribe_id: 1,
            placement,
        },
    );
    placement
}

fn move_workers(sim: Simulation, at: (u32, u32)) -> Simulation {
    let mut snapshot = sim.snapshot();
    for resident in &mut snapshot.entities {
        if resident.tribe_id == Some(1) {
            (resident.x, resident.y) = at;
            resident.nav = Default::default();
        }
    }
    Simulation::restore(snapshot).unwrap()
}

fn manual_center(count: u16, terrain: Terrain) -> Simulation {
    let mut sim = Simulation::with_dimensions(24, 38, 32).unwrap();
    flat(&mut sim, terrain);
    found(&mut sim, count, 10, 10);
    let mut snapshot = sim.snapshot();
    snapshot.tribes[0].economy.stock = Stock {
        wood: 22,
        stone: 16,
        ..Stock::default()
    };
    let mut sim = Simulation::restore(snapshot).unwrap();
    construct(&mut sim, Building::Settlement, 11, 10);
    sim
}

fn supplied_town(count: u16) -> Simulation {
    let mut sim = Simulation::with_ecology(24, 40, 34).unwrap();
    flat(&mut sim, Terrain::Grassland);
    let (x, y) = (12, 12);
    deposit(&mut sim, x - 1, y, Resource::Wood, 500);
    deposit(&mut sim, x + 1, y, Resource::Stone, 500);
    for (dx, dy) in [(0, 0), (-2, 0), (2, 0), (0, -3), (0, 3)] {
        deposit(
            &mut sim,
            x.checked_add_signed(dx).unwrap(),
            y.checked_add_signed(dy).unwrap(),
            Resource::Food,
            1_000,
        );
    }
    found(&mut sim, count, x, y);
    sim
}

#[test]
fn residents_actually_build_three_housing_structures_from_finite_gathered_material() {
    let mut sim = supplied_town(52);
    let mut wood = 0u32;
    let mut stone = 0u32;
    let mut houses = Vec::new();
    let mut population_at_last_house = 0;
    for _ in 0..220 {
        let before: Vec<_> = sim.residents();
        for event in sim.step() {
            let EventKind::Economy { event } = event.kind else {
                continue;
            };
            match event {
                EconomyEvent::Harvested {
                    resource: Commodity::Wood,
                    amount,
                    ..
                } => wood += u32::from(amount),
                EconomyEvent::Harvested {
                    resource: Commodity::Stone,
                    amount,
                    ..
                } => stone += u32::from(amount),
                EconomyEvent::BuiltAt { placement, .. }
                    if matches!(
                        placement.building,
                        Building::Settlement | Building::Residence
                    ) =>
                {
                    assert!(wood >= 4 * (houses.len() as u32 + 1));
                    assert!(stone >= 3 * (houses.len() as u32 + 1));
                    if placement.building == Building::Residence {
                        // Demand is living residents, not how many happened to sleep.
                        assert!(before.len() > 20 * houses.len());
                    }
                    houses.push(placement);
                    population_at_last_house = sim.population();
                }
                _ => {}
            }
        }
        if houses.len() >= 3 {
            break;
        }
    }
    assert_eq!(
        houses.len(),
        3,
        "actual steps must build a center and at least two homes: {:?}",
        sim.tribes()
    );
    assert_eq!(houses[0].building, Building::Settlement);
    assert!(houses[1..]
        .iter()
        .all(|p| p.building == Building::Residence));
    assert!(population_at_last_house > 40 && population_at_last_house <= 60);
    let econ = &sim.tribes()[0].economy;
    assert_eq!(econ.residence_count(), 2);
    assert_eq!(econ.lodging_capacity(), 60);
    assert_eq!(
        sim.residential_status(1),
        Some(ResidentialExpansion::EnoughHousing)
    );
    let mut footprint = std::collections::BTreeSet::new();
    for placement in houses {
        for y in placement.y..placement.y + 2 {
            for x in placement.x..placement.x + 2 {
                assert!(footprint.insert((x, y)));
                assert_eq!(sim.building_at(x, y), Some((1, placement)));
            }
        }
    }
    assert_eq!(footprint.len(), 12);
    let encoded = serde_json::to_vec(&sim.snapshot()).unwrap();
    let mut replay = Simulation::restore(serde_json::from_slice(&encoded).unwrap()).unwrap();
    for _ in 0..30 {
        assert_eq!(sim.step(), replay.step());
        if sim.population() <= 60 {
            assert_eq!(sim.tribes()[0].economy.residence_count(), 2);
        }
    }
    assert_eq!(sim.snapshot(), replay.snapshot());
}

#[test]
fn a_small_tribe_does_not_overbuild_with_large_available_stock() {
    let mut sim = supplied_town(12);
    for _ in 0..150 {
        sim.step();
        assert!(sim.population() <= 20);
    }
    let econ = &sim.tribes()[0].economy;
    assert!(econ.settlement);
    assert_eq!((econ.lodging_capacity(), econ.residence_count()), (20, 0));
    assert_eq!(
        sim.residential_status(1),
        Some(ResidentialExpansion::EnoughHousing)
    );
    assert!(sim.tile_at(11, 12).unwrap().deposit.unwrap().amount < 500);
}

#[test]
fn explicit_buildings_extend_the_existing_village_but_not_to_isolated_land() {
    use EconomyRejection as E;
    let mut sim = manual_center(6, Terrain::Grassland);
    sim = move_workers(sim, (14, 10));
    let first = construct(&mut sim, Building::Residence, 14, 10);
    assert_eq!(sim.building_at(15, 11), Some((1, first)));
    assert_eq!(
        sim.check_build_at(1, Building::Residence, 22, 10),
        Err(E::FootprintDisconnected)
    );
    assert_eq!(
        sim.check_build_at(1, Building::Residence, 24, 10),
        Err(E::FootprintOutOfReach)
    );
    assert_eq!(
        sim.check_build_at(1, Building::Residence, 14, 10),
        Err(E::FootprintOverlap)
    );
    let compact = TribeAction::Build {
        tribe_id: 1,
        building: Building::Residence,
    };
    let stock = sim.tribes()[0].economy.stock;
    assert_eq!(
        apply(&mut sim, compact),
        EconomyEvent::Rejected {
            action: compact,
            reason: E::ResidenceRequiresPlot,
        }
    );
    assert_eq!(sim.tribes()[0].economy.stock, stock);
    sim = move_workers(sim, (17, 10));
    let next = construct(&mut sim, Building::Residence, 17, 10);
    assert_eq!(sim.building_at(18, 11), Some((1, next)));
    assert_eq!(sim.tribes()[0].economy.lodging_capacity(), 60);
    // Editing cannot destroy a built plot, but opening a river in an old
    // passage does not erase the historical construction on load.
    assert_eq!(
        sim.edit(tile(18, 11, EditOperation::SetTerrain(Terrain::River))),
        Err(EditError::ProtectedFootprint)
    );
    sim.edit(tile(16, 10, EditOperation::SetTerrain(Terrain::River)))
        .unwrap();
    sim.edit(tile(16, 11, EditOperation::SetTerrain(Terrain::River)))
        .unwrap();
    assert_eq!(
        Simulation::restore(sim.snapshot())
            .unwrap()
            .building_at(18, 11),
        Some((1, next))
    );
}

#[test]
fn unsuitable_claimed_land_is_rejected_without_retroactively_destroying_old_housing() {
    use genesis_core::{Nation, NationPolicy, Territory};
    let mut sim = manual_center(6, Terrain::Grassland);
    sim = move_workers(sim, (14, 10));
    construct(&mut sim, Building::Residence, 14, 10);
    found(&mut sim, 5, 19, 12);
    sim = move_workers(sim, (17, 10));
    let unclaimed = sim.snapshot();
    let claim = Nation {
        policy: NationPolicy::Subsistence,
        territory: Territory {
            min_x: 18,
            min_y: 11,
            max_x: 20,
            max_y: 13,
        },
    };
    fn claim_for_neighbor(snapshot: &mut genesis_core::Snapshot, claim: Nation) {
        let foreign = &mut snapshot.tribes[1].economy;
        foreign.settlement = true;
        foreign.warehouse = true;
        foreign.nation = Some(claim);
    }
    let mut after = unclaimed.clone();
    claim_for_neighbor(&mut after, claim);
    let rival = Simulation::restore(after).unwrap();
    assert_eq!(
        rival.check_build_at(1, Building::Residence, 17, 10),
        Err(EconomyRejection::FootprintForeignClaim)
    );

    let placement = construct(&mut sim, Building::Residence, 17, 10);
    let mut later = sim.snapshot();
    claim_for_neighbor(&mut later, claim);
    let preserved = Simulation::restore(later).unwrap();
    assert_eq!(preserved.building_at(18, 11), Some((1, placement)));
}

#[test]
fn missing_wood_prevents_expansion_even_with_living_demands_and_legal_space() {
    let mut sim = manual_center(32, Terrain::Snow);
    for (x, y) in [(9, 10), (10, 10), (10, 8), (10, 12)] {
        deposit(&mut sim, x, y, Resource::Food, 1_000);
    }
    let mut snapshot = sim.snapshot();
    snapshot.tribes[0].economy.stock = Stock::default();
    let mut sim = Simulation::restore(snapshot).unwrap();
    assert!(sim.enable_ecology());
    assert_eq!(
        sim.residential_status(1),
        Some(ResidentialExpansion::NeedsMaterials)
    );
    for _ in 0..72 {
        sim.step();
        assert_eq!(sim.tribes()[0].economy.residence_count(), 0);
    }
    assert!(sim.population() > 20);
    assert!(sim.tribes()[0].economy.settlement);
    assert_eq!(sim.tribes()[0].economy.stock.wood, 0);
}

#[test]
fn housing_capacity_is_conserved_per_actual_house_and_other_homes_are_used() {
    let mut sim = manual_center(40, Terrain::Grassland);
    sim = move_workers(sim, (14, 10));
    let first = construct(&mut sim, Building::Residence, 14, 10);
    sim = move_workers(sim, (17, 10));
    let second = construct(&mut sim, Building::Residence, 17, 10);
    assert!(sim.enable_ecology());
    let mut fixture = sim.snapshot();
    fixture.tick = 20;
    for (i, resident) in fixture.entities.iter_mut().enumerate() {
        (resident.x, resident.y) = if i < 32 { (14, 10) } else { (17, 10) };
        resident.age_ticks = 40;
        resident.hunger = 0;
        resident.energy = 60;
        resident.nav = Default::default();
    }
    let mut sim = Simulation::restore(fixture).unwrap();
    let rested: Vec<u64> = sim
        .step()
        .into_iter()
        .filter_map(|event| match event.kind {
            EventKind::Economy {
                event: EconomyEvent::Lodged { resident_id, .. },
            } => Some(resident_id),
            _ => None,
        })
        .collect();
    let now = sim.residents();
    let first_inside = now.iter().filter(|r| first.contains(r.x, r.y)).count();
    let second_inside = now.iter().filter(|r| second.contains(r.x, r.y)).count();
    assert!(first_inside > 20 && second_inside > 0);
    assert_eq!(
        usize::from(sim.tribes()[0].economy.lodging_used),
        20 + second_inside.min(20),
        "an overcrowded house cannot consume another house's beds"
    );
    assert!(now
        .iter()
        .any(|r| rested.contains(&r.id) && first.contains(r.x, r.y)));
    assert!(now
        .iter()
        .any(|r| rested.contains(&r.id) && second.contains(r.x, r.y)));
}

#[test]
fn population_cap_never_borrows_other_tribes_builders_or_scans_the_whole_map_for_plots() {
    let mut sim = Simulation::with_dimensions(24, 512, 512).unwrap();
    let area = EditArea::Rectangle(Rect {
        x0: 0,
        y0: 0,
        x1: 95,
        y1: 95,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(0),
    ] {
        sim.edit(MapEdit { area, operation }).unwrap();
    }
    found(&mut sim, 30, 20, 20);
    let mut init = sim.snapshot();
    init.tribes[0].economy.stock = Stock {
        wood: 22,
        stone: 16,
        ..Stock::default()
    };
    sim = Simulation::restore(init).unwrap();
    construct(&mut sim, Building::Settlement, 21, 20);
    // Found ten real ECS tribes near the village to make sure workers from
    // other tribes cannot satisfy the first tribe's housing requirement.
    for i in 0..10 {
        sim.queue(Command::FoundTribe {
            species: Species::Dwarf,
            count: if i == 9 { 70 } else { 100 },
            x: 13 + i,
            y: 23,
        })
        .unwrap();
    }
    sim.step();
    assert_eq!(sim.population(), genesis_core::POPULATION_LIMIT);
    let mut scattered = sim.snapshot();
    for resident in &mut scattered.entities {
        resident.age_ticks = 30;
        if resident.tribe_id == Some(1) {
            (resident.x, resident.y) = (85, 85);
        }
    }
    let mut sim = Simulation::restore(scattered).unwrap();
    assert!(sim.enable_ecology());
    let snapshot = sim.snapshot();
    let start = std::time::Instant::now();
    for _ in 0..128 {
        assert_eq!(
            sim.residential_status(1),
            Some(ResidentialExpansion::NeedsWorker)
        );
    }
    assert_eq!(sim.snapshot(), snapshot);
    eprintln!(
        "1,000 residents / 512²: 128 repeated selected-tribe housing status checks in {:?}",
        start.elapsed()
    );
    for _ in 0..12 {
        assert!(sim.step().iter().all(|e| !matches!(e.kind,
            EventKind::Economy { event: EconomyEvent::BuiltAt { tribe_id: 1, placement } }
                if placement.building == Building::Residence
        )));
    }
    assert_eq!(sim.tribes()[0].economy.residence_count(), 0);
}
