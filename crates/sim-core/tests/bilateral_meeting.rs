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
