use genesis_core::{
    Command, Commodity, EditArea, EditOperation, MapEdit, MarketEventKind, MarketTown,
    OrganizationKind, Rect, Simulation, Species, Terrain,
};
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
fn funded_native_organizations_form_and_move_actual_currency_and_inventory() {
    let mut snap = complementary_villages().snapshot();
    let d = snap.economic_development.as_mut().unwrap();
    for t in &mut snap.tribes {
        t.economy.stock.food = 35;
        t.economy.stock.wood = 25;
        t.economy.stock.stone = 20;
        t.economy.stock.planks = 12;
        let mut town = MarketTown {
            issued: 100,
            bank: 20,
            completed_trades: 4,
            ..Default::default()
        };
        town.wallet.insert(t.id, 40);
        town.wallet.insert(if t.id == 1 { 2 } else { 1 }, 5);
        town.treasury.insert(t.id, 35);
        d.commerce.towns.insert(t.id, town);
    }
    let mut sim = Simulation::restore(snap).unwrap();
    let mut merchant = false;
    let mut guild = false;
    let mut chamber = false;
    let mut purchased = false;
    let mut processed = false;
    for _ in 0..480 {
        for event in sim.step() {
            if let genesis_core::EventKind::Market { event: e } = event.kind {
                purchased |= e.kind == MarketEventKind::OrganizationBought
                    && e.item == Some(Commodity::Food);
                processed |= e.kind == MarketEventKind::OrganizationProcessed
                    && e.item == Some(Commodity::Planks);
            }
        }
        let c = &sim.economic_development().unwrap().commerce;
        for market in c.towns.values() {
            for org in &market.organizations {
                merchant |= org.kind == OrganizationKind::MerchantCooperative;
                guild |= org.kind == OrganizationKind::ArtisanGuild;
                chamber |= org.kind == OrganizationKind::ChamberOfCommerce;
                assert!(org.stock.total() <= 12);
                if let Some(leader) = org.leader {
                    assert!(sim.residents().iter().any(|r| r.id == leader));
                }
            }
        }
        assert!(c.money_conserved());
        if merchant && guild && chamber && purchased && processed {
            break;
        }
    }
    assert!(
        merchant && guild && chamber,
        "all institutions must arise from real funds and members"
    );
    assert!(
        purchased && processed,
        "organizations must actually acquire goods and process resources"
    );
    assert_eq!(
        Simulation::restore(sim.snapshot()).unwrap().snapshot(),
        sim.snapshot()
    );
}

#[test]
fn manually_chosen_tax_is_persistent_and_cannot_be_reset_by_native_policy() {
    let mut sim = complementary_villages();
    assert!(sim.set_economic_tax(1, Some(1250)));
    assert!(!sim.set_economic_tax(1, Some(2001)));
    for _ in 0..60 {
        sim.step();
    }
    assert_eq!(
        sim.economic_development().unwrap().commerce.towns[&1].tax_basis_points,
        1250
    );
    let mut restored = Simulation::restore(sim.snapshot()).unwrap();
    assert_eq!(
        restored.economic_development().unwrap().commerce.towns[&1].tax_override,
        Some(1250)
    );
    assert!(restored.set_economic_tax(1, None));
    for _ in 0..12 {
        restored.step();
    }
    assert_eq!(
        restored.economic_development().unwrap().commerce.towns[&1].tax_override,
        None
    );
    assert_ne!(
        restored.economic_development().unwrap().commerce.towns[&1].tax_basis_points,
        1250
    );
}

#[test]
fn embargo_blocks_regular_trade_but_real_food_crisis_can_trigger_game_black_market() {
    use genesis_core::{MarketPolicy, MarketRoute, Organization};
    let mut snap = complementary_villages().snapshot();
    snap.tribes[1].economy.stock.food = 0;
    let mut blocked = Simulation::restore(snap.clone()).unwrap();
    assert!(blocked.set_market_policy(2, Some(MarketPolicy::Embargo)));
    for _ in 0..24 {
        blocked.step();
    }
    assert!(blocked
        .economic_development()
        .unwrap()
        .commerce
        .shipments
        .is_empty());
    let leader = snap
        .entities
        .iter()
        .find(|r| r.tribe_id == Some(2) && r.is_adult())
        .unwrap()
        .id;
    let mut town = MarketTown {
        issued: 100,
        bank: 20,
        completed_trades: 2,
        ..Default::default()
    };
    town.wallet.insert(2, 40);
    town.treasury.insert(2, 35);
    town.organizations.push(Organization {
        kind: OrganizationKind::MerchantCooperative,
        leader: Some(leader),
        members: vec![leader],
        funds: std::collections::BTreeMap::from([(2, 5)]),
        stock: Default::default(),
        founded_tick: 1,
        transactions: 0,
        process: None,
    });
    snap.economic_development
        .as_mut()
        .unwrap()
        .commerce
        .towns
        .insert(2, town);
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(sim.set_market_policy(2, Some(MarketPolicy::Embargo)));
    for _ in 0..120 {
        sim.step();
        let c = &sim.economic_development().unwrap().commerce;
        assert!(c.money_conserved());
        if let Some(s) = c
            .shipments
            .iter()
            .find(|s| s.market_route == MarketRoute::Unlicensed)
        {
            assert_eq!(s.cargo.item, Commodity::Food);
            assert_eq!(s.cargo.receiver, 2);
            assert_eq!(c.towns[&2].policy_override, Some(MarketPolicy::Embargo));
            return;
        }
    }
    panic!("food crisis with an actual merchant can open an unlicensed in-game shipment");
}

#[test]
fn native_artisans_can_invent_a_valid_bounded_process_from_real_input_costs() {
    use genesis_core::{Organization, ProcessRecipe, Stock};
    let mut snap = complementary_villages().snapshot();
    let owner = 1;
    let leader = snap
        .entities
        .iter()
        .find(|r| {
            r.tribe_id == Some(owner)
                && r.is_adult()
                && r.combat_duty == genesis_core::CombatDuty::Civilian
        })
        .unwrap()
        .id;
    snap.tribes[0].economy.stock.wood = 3;
    snap.tribes[0].economy.stock.stone = 35;
    let mut town = MarketTown {
        issued: 100,
        bank: 20,
        completed_trades: 3,
        ..Default::default()
    };
    town.wallet.insert(1, 25);
    town.treasury.insert(1, 35);
    town.organizations.push(Organization {
        kind: OrganizationKind::ArtisanGuild,
        leader: Some(leader),
        members: vec![leader],
        funds: std::collections::BTreeMap::from([(1, 20)]),
        stock: Stock {
            food: 0,
            wood: 4,
            stone: 2,
            planks: 0,
        },
        founded_tick: 1,
        transactions: 2,
        process: None,
    });
    snap.economic_development
        .as_mut()
        .unwrap()
        .commerce
        .towns
        .insert(1, town);
    let mut sim = Simulation::restore(snap).unwrap();
    for _ in 0..120 {
        sim.step();
        let c = &sim.economic_development().unwrap().commerce;
        if let Some(recipe) = c.towns[&1]
            .organizations
            .iter()
            .find(|o| o.kind == OrganizationKind::ArtisanGuild)
            .and_then(|o| o.process)
        {
            assert!(recipe.valid());
            assert_ne!(recipe, ProcessRecipe::baseline());
            assert!(c
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::OrganizationInvented));
            assert!(c
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::OrganizationProcessed));
            assert!(c.money_conserved());
            return;
        }
    }
    panic!("native artisans should discover and execute a cost-effective bounded recipe");
}
