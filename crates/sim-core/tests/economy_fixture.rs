use genesis_core::{
    Building, Command, Commodity, Deposit, EconomyEvent, EconomyRejection, EditArea, EditOperation,
    EventKind, MapEdit, NationPolicy, Rect, Resource, Simulation, Species, Terrain, TribeAction,
};

fn paint(sim: &mut Simulation, x: u32, y: u32, resource: Resource, amount: u16) {
    sim.edit(MapEdit {
        area: EditArea::Brush { x, y, radius: 0 },
        operation: EditOperation::SetDeposit(Some(Deposit { resource, amount })),
    })
    .unwrap();
}

fn prepared_sim() -> Simulation {
    let mut sim = Simulation::with_dimensions(5, 32, 16).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 31,
            y1: 15,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    for (x, species) in [(6, Species::Human), (26, Species::Elf)] {
        paint(&mut sim, x - 1, 7, Resource::Wood, 100);
        paint(&mut sim, x + 1, 7, Resource::Stone, 100);
        paint(&mut sim, x, 7, Resource::Food, 100);
        sim.queue(Command::FoundTribe {
            species,
            count: 10,
            x,
            y: 7,
        })
        .unwrap();
    }
    sim.step();
    sim
}

fn command(sim: &mut Simulation, action: TribeAction) {
    sim.queue(Command::TribeAction { action }).unwrap();
}

fn step_economy(sim: &mut Simulation) -> Vec<EconomyEvent> {
    sim.step()
        .into_iter()
        .filter_map(|e| match e.kind {
            EventKind::Economy { event } => Some(event),
            _ => None,
        })
        .collect()
}

#[test]
fn manual_transactions_are_atomic_and_consume_finite_materials() {
    let mut sim = prepared_sim();
    let harvest = |tribe_id, x, resource, amount| TribeAction::Harvest {
        tribe_id,
        x,
        y: 7,
        resource,
        amount,
    };
    for (id, x) in [(1, 6), (2, 26)] {
        command(&mut sim, harvest(id, x - 1, Commodity::Wood, 12));
        command(&mut sim, harvest(id, x - 1, Commodity::Wood, 8));
        command(&mut sim, harvest(id, x + 1, Commodity::Stone, 12));
        command(
            &mut sim,
            TribeAction::Build {
                tribe_id: id,
                building: Building::Settlement,
            },
        );
    }
    command(
        &mut sim,
        TribeAction::Build {
            tribe_id: 1,
            building: Building::Warehouse,
        },
    );
    command(
        &mut sim,
        TribeAction::Build {
            tribe_id: 1,
            building: Building::Workshop,
        },
    );
    command(
        &mut sim,
        TribeAction::Craft {
            tribe_id: 1,
            batches: 2,
        },
    );
    let events = step_economy(&mut sim);
    assert!(events.contains(&EconomyEvent::Crafted {
        tribe_id: 1,
        batches: 2
    }));
    assert_eq!(sim.tribes()[0].economy.stock.wood, 2);
    assert_eq!(sim.tribes()[0].economy.stock.stone, 1);
    assert_eq!(sim.tribes()[0].economy.stock.planks, 2);
    assert_eq!(sim.tile_at(5, 7).unwrap().deposit.unwrap().amount, 80);
    assert_eq!(sim.tile_at(7, 7).unwrap().deposit.unwrap().amount, 88);
    assert!(sim.undo().is_err());

    let before = sim.tribes();
    let unaffordable = TribeAction::Trade {
        from: 1,
        to: 2,
        offer: Commodity::Planks,
        offer_count: 1,
        request: Commodity::Wood,
        request_count: 17,
    };
    let duplicate = TribeAction::Build {
        tribe_id: 1,
        building: Building::Workshop,
    };
    command(&mut sim, unaffordable);
    command(&mut sim, duplicate);
    let events = step_economy(&mut sim);
    assert!(events.contains(&EconomyEvent::Rejected {
        action: unaffordable,
        reason: EconomyRejection::NotEnoughStock
    }));
    assert!(events.contains(&EconomyEvent::Rejected {
        action: duplicate,
        reason: EconomyRejection::AlreadyBuilt
    }));
    assert_eq!(before, sim.tribes());

    let swap = TribeAction::Trade {
        from: 1,
        to: 2,
        offer: Commodity::Planks,
        offer_count: 1,
        request: Commodity::Wood,
        request_count: 3,
    };
    command(&mut sim, swap);
    let events = step_economy(&mut sim);
    assert!(events.contains(&EconomyEvent::Traded {
        from: 1,
        to: 2,
        offer: Commodity::Planks,
        offer_count: 1,
        request: Commodity::Wood,
        request_count: 3
    }));
    let after = sim.tribes();
    assert_eq!(after[0].economy.stock.wood, 5);
    assert_eq!(after[1].economy.stock.wood, 13);
    assert_eq!(after[0].economy.stock.planks, 1);
    assert_eq!(after[1].economy.stock.planks, 1);
    assert_eq!(
        after.iter().map(|t| t.economy.stock.total()).sum::<u64>(),
        before.iter().map(|t| t.economy.stock.total()).sum::<u64>()
    );
}

#[test]
fn each_tribe_can_form_a_nation_and_restart_with_replay_equivalence() {
    let mut sim = prepared_sim();
    let unready = TribeAction::FoundNation { tribe_id: 1 };
    command(&mut sim, unready);
    assert!(step_economy(&mut sim).contains(&EconomyEvent::Rejected {
        action: unready,
        reason: EconomyRejection::MissingBuilding
    }));

    let mut founded = [false, false];
    for _ in 0..180 {
        for event in step_economy(&mut sim) {
            if let EconomyEvent::Founded { tribe_id, .. } = event {
                founded[(tribe_id - 1) as usize] = true;
            }
        }
        if sim
            .tribes()
            .iter()
            .all(|t| t.economy.nation.is_some() && t.economy.stock.planks > 0)
        {
            break;
        }
    }
    assert_eq!(founded, [true, true], "{:?}", sim.tribes());
    assert!(
        sim.tribes().iter().all(|t| t.economy.stock.planks > 0),
        "{:?}",
        sim.tribes()
    );
    let nations = sim.tribes();
    assert!(!nations[0]
        .economy
        .nation
        .unwrap()
        .territory
        .intersects(nations[1].economy.nation.unwrap().territory));
    let p = TribeAction::SetPolicy {
        tribe_id: 1,
        policy: NationPolicy::Craft,
    };
    command(&mut sim, p);
    assert!(
        step_economy(&mut sim).contains(&EconomyEvent::PolicyChanged {
            tribe_id: 1,
            policy: NationPolicy::Craft
        })
    );

    let snapshot = serde_json::to_string(&sim.snapshot()).unwrap();
    let mut replay = Simulation::restore(serde_json::from_str(&snapshot).unwrap()).unwrap();
    for _ in 0..100 {
        assert_eq!(sim.step(), replay.step());
    }
    assert_eq!(sim.snapshot(), replay.snapshot());
}
