use genesis_core::{Command, EditArea, EditOperation, MapEdit, Rect, Simulation, Species, Terrain};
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
fn actual_trade_routes_fund_roads_and_replay() {
    let mut sim = complementary_villages();
    let mut road_seen = false;
    for _ in 0..360 {
        sim.step();
        let commerce = &sim.economic_development().unwrap().commerce;
        road_seen |= !commerce.roads().is_empty();
        for road in commerce.roads() {
            assert!(!sim
                .economic_development()
                .unwrap()
                .towns
                .values()
                .any(|t| t.pasture == Some(road.position)
                    || t.farm.as_ref().is_some_and(|f| f.position == road.position)));
        }
        assert!(commerce.money_conserved());
        if road_seen {
            break;
        }
    }
    assert!(
        road_seen,
        "a funded courier must build a physical road segment"
    );
    let snapshot = sim.snapshot();
    let mut loaded = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&snapshot).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(snapshot, loaded.snapshot());
    for _ in 0..60 {
        assert_eq!(sim.step(), loaded.step());
    }
    assert_eq!(sim.snapshot(), loaded.snapshot());
}

#[test]
fn roads_are_traceable_and_disappear_when_ground_becomes_impassable() {
    use genesis_core::{Commodity, MarketEventKind};
    let mut sim = complementary_villages();
    let mut first = None;
    for _ in 0..360 {
        sim.step();
        let c = &sim.economic_development().unwrap().commerce;
        if let Some(r) = c.roads().first() {
            first = Some(*r);
            assert!(c
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::RoadBuilt
                    && e.item == Some(Commodity::Stone)
                    && e.amount == 1
                    && e.from == r.owner));
            break;
        }
    }
    let r = first.expect("funded trade created a road");
    sim.edit(MapEdit {
        area: EditArea::Brush {
            x: r.position.0,
            y: r.position.1,
            radius: 0,
        },
        operation: EditOperation::SetTerrain(Terrain::River),
    })
    .unwrap();
    for _ in 0..4 {
        sim.step();
    }
    let c = &sim.economic_development().unwrap().commerce;
    assert!(!c.roads().iter().any(|road| road.position == r.position));
    assert!(c
        .history
        .iter()
        .any(|e| e.kind == MarketEventKind::RoadLost));
}

#[test]
fn an_established_workshop_builds_a_funded_resident_transport_tool() {
    use genesis_core::{Commodity, MarketEventKind};
    let mut snapshot = complementary_villages().snapshot();
    for t in &mut snapshot.tribes {
        t.economy.stock.planks = 12;
    }
    let mut sim = Simulation::restore(snapshot).unwrap();
    for _ in 0..360 {
        sim.step();
        let commerce = &sim.economic_development().unwrap().commerce;
        if let Some((&owner, market)) = commerce
            .towns
            .iter()
            .find(|(_, t)| !t.transport_kits.is_empty())
        {
            assert_eq!(market.transport_kits.len(), 1);
            let holder = *market.transport_kits.iter().next().unwrap();
            assert!(sim
                .residents()
                .iter()
                .any(|r| r.id == holder && r.tribe_id == Some(owner)));
            assert!(commerce
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::TransportBuilt
                    && e.from == owner
                    && e.item == Some(Commodity::Planks)
                    && e.amount == 2));
            assert!(commerce
                .history
                .iter()
                .any(|e| e.kind == MarketEventKind::TransportMaterial
                    && e.from == owner
                    && e.item == Some(Commodity::Wood)
                    && e.amount == 1));
            assert!(commerce.money_conserved());
            return;
        }
    }
    panic!("established trade and available materials must fund an actual transport tool");
}

#[test]
fn production_chain_tracks_only_actual_native_processing() {
    use genesis_core::{EconomyEvent, EventKind, TribeAction};
    let mut sim = complementary_villages();
    sim.queue(Command::TribeAction {
        action: TribeAction::Craft {
            tribe_id: 1,
            batches: 1,
        },
    })
    .unwrap();
    let mut crafted = 0;
    for _ in 0..60 {
        for entry in sim.step() {
            if let EventKind::Economy {
                event:
                    EconomyEvent::Crafted {
                        tribe_id: 1,
                        batches,
                    },
            } = entry.kind
            {
                crafted += u64::from(batches);
            }
        }
    }
    assert!(crafted > 0);
    let production = &sim.economic_development().unwrap().towns[&1].production;
    assert_eq!(production.planks, crafted);
    assert_eq!(production.wood_for_planks, crafted * 2);
    let restored = Simulation::restore(sim.snapshot()).unwrap();
    assert_eq!(restored.snapshot(), sim.snapshot());
}

#[test]
fn legacy_v22_without_infrastructure_loads_but_forged_v22_road_is_rejected() {
    let mut sim = complementary_villages();
    let mut old = sim.snapshot();
    old.version = 22;
    assert_eq!(genesis_core::SNAPSHOT_VERSION, 24);
    let restored =
        Simulation::restore(serde_json::from_str(&serde_json::to_string(&old).unwrap()).unwrap())
            .unwrap();
    assert!(restored
        .economic_development()
        .unwrap()
        .commerce
        .roads()
        .is_empty());

    for _ in 0..360 {
        sim.step();
        if !sim
            .economic_development()
            .unwrap()
            .commerce
            .roads()
            .is_empty()
        {
            let mut forged = sim.snapshot();
            forged.version = 22;
            assert!(Simulation::restore(forged.clone()).is_err());
            assert!(serde_json::from_str::<genesis_core::Snapshot>(
                &serde_json::to_string(&forged).unwrap()
            )
            .is_err());
            return;
        }
    }
    panic!("fixture must build a road");
}

#[test]
fn custom_crop_grows_from_its_actual_seed_and_harvest_rules() {
    use genesis_core::{CropRecipe, IndustryEventKind};
    let mut sim = complementary_villages();
    assert!(CropRecipe::custom(1, 3, 50).is_none());
    let recipe = CropRecipe::custom(1, 3, 7).unwrap();
    assert!(sim.set_crop_recipe(1, recipe));
    let mut sow = false;
    let mut harvest = false;
    for _ in 0..240 {
        sim.step();
        let d = sim.economic_development().unwrap();
        for entry in &d.history {
            if entry.tribe == 1 {
                sow |= entry.kind == IndustryEventKind::Sowed && entry.amount == 1;
                harvest |= entry.kind == IndustryEventKind::Harvested && entry.amount == 7;
            }
        }
        if sow && harvest {
            break;
        }
    }
    assert!(
        sow && harvest,
        "custom seeds, work cycles and harvest actually execute"
    );
    let d = sim.economic_development().unwrap();
    assert_eq!(d.towns[&1].farm.as_ref().unwrap().recipe, recipe);
    let restored = Simulation::restore(sim.snapshot()).unwrap();
    assert_eq!(restored.snapshot(), sim.snapshot());
}
