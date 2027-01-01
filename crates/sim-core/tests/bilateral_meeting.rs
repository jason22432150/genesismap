use genesis_core::{
    BilateralAgreement, Command, DiplomaticAction, DiplomaticEvent, DiplomaticKind,
    DiplomaticOrigin, EventKind, RelationStatus, Simulation, StoryAction,
};

#[test]
fn exact_pair_settlement_records_native_outcome_without_queued_command() {
    let mut sim = Simulation::civilization_demo().unwrap();
    // Keep the proof independent of the legacy nearest-target selector: 1+2
    // are the explicitly consenting pair, not the third tribe.
    let before = sim.snapshot();
    let event = sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Pact);
    assert!(matches!(
        event.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                action: DiplomaticAction {
                    actor: 1,
                    target: 2,
                    kind: DiplomaticKind::Pact
                },
                origin: DiplomaticOrigin::Model,
                from: RelationStatus::Neutral,
                to: RelationStatus::Allied,
                ..
            }
        }
    ));
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
    assert_eq!(
        sim.relation_status(1, 3),
        before
            .relations
            .iter()
            .find(|r| r.a == 1 && r.b == 3)
            .map_or(RelationStatus::Neutral, |r| r.status)
    );
    assert_eq!(sim.snapshot().pending, before.pending);
    assert_eq!(
        sim.snapshot().tribes,
        before.tribes,
        "meeting must conserve resources"
    );
    let story = sim.civilization().unwrap().history.last().unwrap();
    assert_eq!(
        (story.actor, story.target, story.action, story.model),
        (1, 2, StoryAction::Pact, true)
    );
    let after = sim.snapshot();
    assert_eq!(
        Simulation::restore(after.clone()).unwrap().snapshot(),
        after
    );
    // Same agreement can never replay; reject without changing state.
    let rejected = sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Pact);
    assert!(matches!(
        rejected.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected {
                action: DiplomaticAction {
                    actor: 1,
                    target: 2,
                    ..
                },
                ..
            }
        }
    ));
    assert_eq!(sim.snapshot(), after);
}

#[test]
fn invalid_pair_does_not_retry_with_another_tribe_and_cooldown_holds() {
    let mut sim = Simulation::civilization_demo().unwrap();
    let before = sim.snapshot();
    for (actor, peer) in [(0, 2), (1, 1), (1, 99), (1, 3)] {
        let event = sim.settle_bilateral_agreement(actor, peer, BilateralAgreement::Pact);
        assert!(matches!(
            event.kind,
            EventKind::Diplomacy {
                event: DiplomaticEvent::Rejected { .. }
            }
        ));
        assert_eq!(sim.snapshot(), before);
    }
    // Neutral cannot accept peace. After a real native relation change,
    // cooldown prevents reversing the exact relation.
    let event = sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Peace);
    assert!(matches!(
        event.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected { .. }
        }
    ));
    assert_eq!(sim.snapshot(), before);
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::DeclareWar,
        },
    })
    .unwrap();
    sim.step();
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Hostile);
    let before = sim.snapshot();
    let event = sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Peace);
    assert!(matches!(
        event.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected { .. }
        }
    ));
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn ordinary_world_never_accepts_bilateral_meeting() {
    let mut sim = Simulation::new(17);
    let before = sim.snapshot();
    assert!(matches!(
        sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Pact)
            .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected { .. }
        }
    ));
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn peace_only_changes_consented_pair_and_preserves_other_hostilities() {
    let sim = Simulation::civilization_demo().unwrap();
    let mut snapshot = sim.snapshot();
    use genesis_core::{BattleStance, Relation};
    snapshot.relations = vec![
        Relation {
            a: 1,
            b: 2,
            status: RelationStatus::Hostile,
            cooldown_until: snapshot.tick,
        },
        Relation {
            a: 1,
            b: 3,
            status: RelationStatus::Hostile,
            cooldown_until: snapshot.tick,
        },
    ];
    let c = snapshot.civilization.as_mut().unwrap();
    for &id in &[1, 2] {
        c.cultures.get_mut(&id).unwrap().stance = BattleStance::Defending;
    }
    let mut sim = Simulation::restore(snapshot).unwrap();
    let event = sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Peace);
    assert!(matches!(
        event.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                action: DiplomaticAction {
                    actor: 1,
                    target: 2,
                    kind: DiplomaticKind::Peace
                },
                from: RelationStatus::Hostile,
                to: RelationStatus::Neutral,
                ..
            }
        }
    ));
    assert_eq!(sim.relation_status(1, 3), RelationStatus::Hostile);
    let c = sim.civilization().unwrap();
    assert_eq!(c.cultures[&1].stance, BattleStance::Defending);
    assert_eq!(c.cultures[&2].stance, BattleStance::Peaceful);
    assert_eq!(c.history.last().unwrap().action, StoryAction::Peace);
    assert_eq!(
        Simulation::restore(sim.snapshot()).unwrap().snapshot(),
        sim.snapshot()
    );
}

#[test]
fn preflight_reports_maximum_native_cooldown_without_mutation() {
    use genesis_core::{BilateralReadiness, DiplomaticRejection, Relation};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tick = 61;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .last_decision = 50;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .last_model_decision = 50;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&2)
        .unwrap()
        .last_decision = 60;
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&2)
        .unwrap()
        .last_model_decision = 60;
    snap.relations = vec![Relation {
        a: 1,
        b: 2,
        status: RelationStatus::Hostile,
        cooldown_until: 110,
    }];
    let mut sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    assert_eq!(
        sim.bilateral_agreement_readiness(1, 2, BilateralAgreement::Peace),
        BilateralReadiness::CoolingDown { ready_tick: 160 }
    );
    assert_eq!(
        sim.bilateral_agreement_readiness(1, 2, BilateralAgreement::Pact),
        BilateralReadiness::Rejected {
            reason: DiplomaticRejection::InvalidTransition
        }
    );
    assert!(matches!(
        sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Peace)
            .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected {
                reason: DiplomaticRejection::Cooldown,
                ..
            }
        }
    ));
    assert_eq!(sim.snapshot(), before);
    let mut snap = before;
    for culture in snap.civilization.as_mut().unwrap().cultures.values_mut() {
        culture.last_model_decision = 0;
    }
    let mut sim = Simulation::restore(snap).unwrap();
    assert_eq!(
        sim.bilateral_agreement_readiness(1, 2, BilateralAgreement::Peace),
        BilateralReadiness::CoolingDown { ready_tick: 110 }
    );
    while sim.tick() < 110 {
        sim.step_with_ai_control([false, false], &[1, 2, 3]);
    }
    assert_eq!(
        sim.bilateral_agreement_readiness(1, 2, BilateralAgreement::Peace),
        BilateralReadiness::Ready
    );
    assert!(matches!(
        sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Peace)
            .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed { .. }
        }
    ));
}

#[test]
fn impossible_civic_tick_overflow_never_reports_ready() {
    use genesis_core::{BilateralReadiness, DiplomaticRejection};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tick = u64::MAX;
    let culture = snap
        .civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&2)
        .unwrap();
    culture.last_decision = u64::MAX - 1;
    culture.last_model_decision = u64::MAX - 1;
    let mut sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    assert_eq!(
        sim.bilateral_agreement_readiness(1, 2, BilateralAgreement::Pact),
        BilateralReadiness::Rejected {
            reason: DiplomaticRejection::Cooldown
        }
    );
    assert!(matches!(
        sim.settle_bilateral_agreement(1, 2, BilateralAgreement::Pact)
            .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected {
                reason: DiplomaticRejection::Cooldown,
                ..
            }
        }
    ));
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn bilateral_trade_exact_terms_conserved_and_cooldown() {
    use genesis_core::{
        BilateralTradeReadiness, BilateralTradeRejection, BilateralTradeTerms, Commodity,
        EconomyEvent, Stock,
    };
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock = Stock {
        wood: 30,
        food: 2,
        stone: 0,
        planks: 0,
    };
    snap.tribes[1].economy.stock = Stock {
        food: 25,
        wood: 2,
        stone: 0,
        planks: 0,
    };
    let mut sim = Simulation::restore(snap).unwrap();
    let terms = BilateralTradeTerms {
        offer: Commodity::Wood,
        offer_count: 10,
        request: Commodity::Food,
        request_count: 5,
    };
    let before = sim.snapshot();
    let options = sim.bilateral_trade_candidates(1, 2);
    assert!(!options.is_empty() && options.len() <= 8 && options.contains(&terms));
    assert_eq!(
        sim.bilateral_trade_readiness(1, 2, terms),
        BilateralTradeReadiness::Ready
    );
    assert_eq!(sim.snapshot(), before);
    let event = sim.settle_bilateral_trade(1, 2, terms).unwrap();
    assert!(matches!(
        event.kind,
        EventKind::Economy {
            event: EconomyEvent::Traded {
                from: 1,
                to: 2,
                offer: Commodity::Wood,
                offer_count: 10,
                request: Commodity::Food,
                request_count: 5
            }
        }
    ));
    let after = sim.snapshot();
    assert_eq!(
        after.tribes[0].economy.stock,
        Stock {
            wood: 20,
            food: 7,
            stone: 0,
            planks: 0
        }
    );
    assert_eq!(
        after.tribes[1].economy.stock,
        Stock {
            wood: 12,
            food: 20,
            stone: 0,
            planks: 0
        }
    );
    assert_eq!(after.tribes[2], before.tribes[2]);
    assert_eq!(after.relations, before.relations);
    assert_eq!(after.pending, before.pending);
    let civ = sim.civilization().unwrap();
    for id in [1, 2] {
        assert_eq!(civ.cultures[&id].last_model_decision, sim.tick());
        assert_eq!(civ.cultures[&id].last_decision, sim.tick());
    }
    let story = civ.history.last().unwrap();
    assert_eq!(
        (story.actor, story.target, story.action, story.model),
        (1, 2, StoryAction::Trade, true)
    );
    let retry = BilateralTradeTerms {
        offer_count: 2,
        request_count: 2,
        ..terms
    };
    assert_eq!(
        sim.bilateral_trade_readiness(1, 2, retry),
        BilateralTradeReadiness::CoolingDown {
            ready_tick: sim.tick() + 100
        }
    );
    assert_eq!(
        sim.settle_bilateral_trade(1, 2, retry),
        Err(BilateralTradeRejection::Cooldown)
    );
    assert_eq!(sim.snapshot(), after);
    assert_eq!(
        Simulation::restore(after.clone()).unwrap().snapshot(),
        after
    );
}

#[test]
fn bilateral_trade_invalidated_terms_are_pure_and_do_not_retarget() {
    use genesis_core::{
        BilateralTradeReadiness, BilateralTradeRejection as R, BilateralTradeTerms, Commodity,
        EconomyRejection as E, Relation, Stock,
    };
    let demo = Simulation::civilization_demo().unwrap();
    let mut snap = demo.snapshot();
    snap.tribes[0].economy.stock = Stock {
        wood: 30,
        food: 2,
        stone: 0,
        planks: 0,
    };
    snap.tribes[1].economy.stock = Stock {
        food: 25,
        wood: 2,
        stone: 0,
        planks: 0,
    };
    let terms = BilateralTradeTerms {
        offer: Commodity::Wood,
        offer_count: 5,
        request: Commodity::Food,
        request_count: 10,
    };
    for scenario in [
        "hostile",
        "stock",
        "capacity",
        "noncomplementary",
        "quantity",
        "samecommodity",
        "wrong_pair",
    ] {
        let mut fixture = snap.clone();
        let mut quote = terms;
        let mut target = 2;
        let rejection = match scenario {
            "hostile" => {
                fixture.relations = vec![Relation {
                    a: 1,
                    b: 2,
                    status: RelationStatus::Hostile,
                    cooldown_until: fixture.tick,
                }];
                R::Hostile
            }
            "stock" => {
                fixture.tribes[1].economy.stock.food = 2;
                R::Economy(E::NotEnoughStock)
            }
            "capacity" => {
                fixture.tribes[0].economy.stock.stone = fixture.tribes[0].economy.capacity() - 32;
                R::Economy(E::InventoryFull)
            }
            "noncomplementary" => {
                fixture.tribes[1].economy.stock.wood = 24;
                R::NotComplementary
            }
            "quantity" => {
                quote.offer_count = 3;
                R::Economy(E::InvalidQuantity)
            }
            "samecommodity" => {
                quote.request = Commodity::Wood;
                R::Economy(E::TradeSameCommodity)
            }
            _ => {
                target = 99;
                R::NotContactable
            }
        };
        let mut sim = Simulation::restore(fixture).unwrap();
        let before = sim.snapshot();
        assert_eq!(
            sim.bilateral_trade_readiness(1, target, quote),
            BilateralTradeReadiness::Rejected { reason: rejection },
            "{scenario}"
        );
        assert_eq!(
            sim.settle_bilateral_trade(1, target, quote),
            Err(rejection),
            "{scenario}"
        );
        assert_eq!(sim.snapshot(), before, "{scenario} changed world");
    }
}
