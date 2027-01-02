use genesis_core::{
    Command, EconomyDevelopment, EditArea, EditOperation, MapEdit, Rect, Simulation, Species,
    Terrain,
};

fn village() -> Simulation {
    let mut sim = Simulation::with_dimensions(31, 24, 24).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 23,
            y1: 23,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    assert!(sim.enable_economic_development());
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 8,
        x: 10,
        y: 10,
    })
    .unwrap();
    sim.step();
    let mut snapshot = sim.snapshot();
    let t = &mut snapshot.tribes[0];
    t.economy.settlement = true;
    t.economy.warehouse = true;
    t.economy.workshop = true;
    t.economy.stock.food = 30;
    t.economy.stock.wood = 30;
    t.economy.stock.stone = 20;
    for resident in &mut snapshot.entities {
        resident.age_ticks = 100;
        resident.food = 10;
        resident.hunger = 0;
        resident.energy = 100;
    }
    Simulation::restore(snapshot).unwrap()
}

#[test]
fn economy_is_an_opt_in_new_world_with_strict_legacy_compatibility() {
    let mut old = Simulation::with_dimensions(31, 24, 24).unwrap();
    old.step();
    assert!(old.economic_development().is_none());
    assert!(!old.enable_economic_development());
    let mut older = old.snapshot();
    older.version = 21;
    assert!(Simulation::restore(older.clone())
        .unwrap()
        .economic_development()
        .is_none());
    older.economic_development = Some(EconomyDevelopment::default());
    assert!(Simulation::restore(older).is_err());
}

#[test]
fn a_village_uses_real_stock_workers_and_land_to_grow_food_and_replays() {
    let mut live = village();
    let mut restored = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&live.snapshot()).unwrap()).unwrap(),
    )
    .unwrap();
    for _ in 0..180 {
        assert_eq!(live.step(), restored.step());
        assert_eq!(live.snapshot(), restored.snapshot());
    }
    let dev = live.economic_development().unwrap();
    let town = &dev.towns[&1];
    assert!(town.farm.is_some(), "a suitable settled village should sow");
    assert!(
        town.harvested_food > 0,
        "a mature farm must yield real food"
    );
    assert!(dev
        .history
        .iter()
        .any(|event| event.tribe == 1 && event.kind == genesis_core::IndustryEventKind::Sowed));
}

fn complementary_villages() -> Simulation {
    use genesis_core::{Nation, NationPolicy, Territory};
    let mut sim = Simulation::with_dimensions(88, 32, 24).unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 31,
            y1: 23,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    assert!(sim.enable_economic_development());
    for (x, species) in [(8, Species::Human), (19, Species::Elf)] {
        sim.queue(Command::FoundTribe {
            species,
            count: 8,
            x,
            y: 10,
        })
        .unwrap();
    }
    sim.step();
    let mut snap = sim.snapshot();
    for t in &mut snap.tribes {
        t.economy.settlement = true;
        t.economy.warehouse = true;
        t.economy.workshop = true;
        t.economy.nation = Some(Nation {
            policy: NationPolicy::Subsistence,
            territory: Territory {
                min_x: t.x - 1,
                max_x: t.x + 1,
                min_y: 9,
                max_y: 11,
            },
        });
        t.economy.stock.food = if t.id == 1 { 40 } else { 2 };
        t.economy.stock.wood = if t.id == 1 { 3 } else { 40 };
        t.economy.stock.stone = 20;
        t.economy.stock.planks = 2;
    }
    for r in &mut snap.entities {
        r.age_ticks = 100;
        r.food = 16;
        r.hunger = 0;
        r.energy = 100;
    }
    Simulation::restore(snap).unwrap()
}

#[test]
fn complementary_villages_exchange_only_after_real_delivery_and_mint_is_conserved() {
    use genesis_core::{Commodity, MarketEventKind};
    let mut sim = complementary_villages();
    let mut saw_transit = false;
    let mut saw_delivery = false;
    for _ in 0..360 {
        sim.step();
        let market = &sim.economic_development().unwrap().commerce;
        if market
            .shipments
            .iter()
            .any(|s| s.cargo.item == Commodity::Food)
        {
            saw_transit = true;
        }
        saw_delivery |= market
            .history
            .iter()
            .any(|e| e.kind == MarketEventKind::Delivered);
        assert!(market.money_conserved());
    }
    assert!(saw_transit, "food needs must trigger a real transport");
    assert!(saw_delivery, "delivery requires actual travel and capacity");
    let market = &sim.economic_development().unwrap().commerce;
    assert!(
        market.towns.values().any(|t| t.issued > 0),
        "a nation with established exchange can issue currency"
    );
    let replay = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&sim.snapshot()).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(replay.snapshot(), sim.snapshot());
}

#[test]
fn independent_hazards_persist_and_old_world_cannot_be_changed() {
    let mut sim = village();
    assert!(sim.set_economic_hazards(false, true));
    let loaded = Simulation::restore(sim.snapshot()).unwrap();
    let d = loaded.economic_development().unwrap();
    assert!(!d.disease_enabled);
    assert!(d.famine_enabled);
    assert!(sim.set_economic_hazards(true, false));
    let d = sim.economic_development().unwrap();
    assert!(d.disease_enabled);
    assert!(!d.famine_enabled);
    let mut legacy = Simulation::new(31);
    assert!(!legacy.set_economic_hazards(false, false));
}

#[test]
fn in_transit_cargo_cannot_claim_delivery_at_wrong_tile_or_create_money() {
    let mut sim = complementary_villages();
    for _ in 0..120 {
        sim.step();
        let snap = sim.snapshot();
        if let Some(ref d) = snap.economic_development {
            if d.commerce.shipments.iter().any(|s| !s.cargo.arrived) {
                let mut forged = snap.clone();
                let cargo = &mut forged
                    .economic_development
                    .as_mut()
                    .unwrap()
                    .commerce
                    .shipments
                    .iter_mut()
                    .find(|s| !s.cargo.arrived)
                    .unwrap()
                    .cargo;
                cargo.path.clear();
                cargo.arrived = true;
                assert!(Simulation::restore(forged).is_err());
                let mut forged = snap;
                let town = forged
                    .economic_development
                    .as_mut()
                    .unwrap()
                    .commerce
                    .towns
                    .entry(1)
                    .or_default();
                *town.wallet.entry(1).or_default() += 1;
                assert!(Simulation::restore(forged).is_err());
                return;
            }
        }
    }
    panic!("fixture must have real in-transit cargo");
}

#[test]
fn bank_repayments_and_overdue_credit_do_not_create_money() {
    use genesis_core::{Loan, MarketEventKind, MarketTown, Nation, NationPolicy, Territory};
    for (cash, treasury, expected_repaid) in [(53, 35, true), (1, 87, false)] {
        let mut snapshot = village().snapshot();
        snapshot.tribes[0].economy.nation = Some(Nation {
            policy: NationPolicy::Subsistence,
            territory: Territory {
                min_x: 9,
                max_x: 11,
                min_y: 9,
                max_y: 11,
            },
        });
        let mut town = MarketTown {
            issued: 100,
            bank: 12,
            completed_trades: 1,
            loan: Some(Loan {
                principal: 8,
                interest: 1,
                due: 12,
                overdue: false,
            }),
            ..MarketTown::default()
        };
        town.wallet.insert(1, cash);
        town.treasury.insert(1, treasury);
        snapshot
            .economic_development
            .as_mut()
            .unwrap()
            .commerce
            .towns
            .insert(1, town);
        let mut sim = Simulation::restore(snapshot).unwrap();
        while sim.tick() < 24 {
            sim.step();
        }
        let market = &sim.economic_development().unwrap().commerce;
        assert!(market.money_conserved());
        if expected_repaid {
            assert!(market.towns[&1].loan.is_none());
            assert!(market
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::LoanRepaid && e.amount == 9));
        } else {
            assert!(market.towns[&1].loan.as_ref().unwrap().overdue);
            assert!(market
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::LoanOverdue));
        }
    }
}
