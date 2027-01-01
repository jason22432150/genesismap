use genesis_core::{
    CivilizationChoice, Command, DiplomaticAction, DiplomaticEvent, DiplomaticKind, EventKind,
    ModelAction, RelationStatus, Simulation,
};

#[test]
fn tick_83_native_pact_stays_neutral_until_two_sides_deliberate() {
    let mut sim = Simulation::civilization_demo().unwrap();
    while sim.tick() < 82 {
        sim.step();
    }
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Neutral);
    let events = sim.step();
    assert_eq!(sim.tick(), 83);
    assert_eq!(
        sim.relation_status(1, 2),
        RelationStatus::Neutral,
        "the local civic opportunity must propose, not settle a pact"
    );
    assert!(!events.iter().any(|e| matches!(
        e.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed { .. }
        }
    )));
}

#[test]
fn direct_model_pact_and_legacy_command_cannot_mutate_relations_immediately() {
    let mut sim = Simulation::civilization_demo().unwrap();
    let target = sim
        .civic_expected_target(1, CivilizationChoice::Pact)
        .unwrap();
    assert!(sim
        .settle_civic_target(1, CivilizationChoice::Pact, target)
        .is_some());
    assert_eq!(
        sim.relation_status(1, target),
        RelationStatus::Neutral,
        "direct model proposal is not bilateral consent"
    );
    let mut legacy = Simulation::civilization_demo().unwrap();
    legacy
        .queue(Command::ModelProposal {
            serial: 1,
            action: ModelAction::Civilization {
                tribe_id: 1,
                choice: CivilizationChoice::Pact,
            },
        })
        .unwrap();
    legacy.step();
    assert_eq!(
        legacy.relation_status(1, target),
        RelationStatus::Neutral,
        "legacy command must not bypass deliberation"
    );
}

#[test]
fn neutral_food_dispute_does_not_declare_war_without_deliberation() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
    }
    let mut sim = Simulation::restore(snap).unwrap();
    let target = sim.food_dispute_quote(1).unwrap().target.unwrap();
    sim.queue(Command::ModelProposal {
        serial: 1,
        action: ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: target,
        },
    })
    .unwrap();
    sim.step();
    assert_eq!(
        sim.relation_status(1, target),
        RelationStatus::Neutral,
        "food pressure requests a hearing; it is not war authorization"
    );
    assert!(sim.civilization().unwrap().disputes.pending.is_empty());
}

#[test]
fn explicit_player_diplomacy_remains_immediate() {
    let mut sim = Simulation::civilization_demo().unwrap();
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    sim.step();
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
}

#[test]
fn native_discussion_contains_alternating_real_turns_before_exact_alliance() {
    use genesis_core::{DiplomaticIntentStatus, DiplomaticNativeTurnKind, DiplomaticOrigin};
    let mut s = Simulation::civilization_demo().unwrap();
    while s.tick() < 83 {
        s.step();
    }
    let intent = s
        .diplomatic_intents()
        .into_iter()
        .find(|i| i.action.actor == 1 && i.action.target == 2)
        .unwrap();
    assert_eq!(intent.status, DiplomaticIntentStatus::Pending);
    for _ in 0..14 {
        s.step();
        assert_eq!(s.relation_status(1, 2), RelationStatus::Neutral);
    }
    let before = s
        .diplomatic_intents()
        .into_iter()
        .find(|i| i.id == intent.id)
        .unwrap();
    assert_eq!(
        before.turns.iter().map(|t| t.speaker).collect::<Vec<_>>(),
        vec![1, 2, 1, 2]
    );
    assert_eq!(before.turns[0].kind, DiplomaticNativeTurnKind::Reason);
    assert_eq!(before.turns[1].kind, DiplomaticNativeTurnKind::Response);
    assert_eq!(before.turns[2].kind, DiplomaticNativeTurnKind::Clarify);
    let events = s.step();
    assert_eq!(s.relation_status(1, 2), RelationStatus::Allied);
    let result = s
        .diplomatic_intents()
        .into_iter()
        .find(|i| i.id == intent.id)
        .unwrap();
    assert_eq!(result.status, DiplomaticIntentStatus::Confirmed);
    assert!(result
        .turns
        .iter()
        .enumerate()
        .all(|(i, t)| t.speaker == [1, 2][i % 2]
            && t.evidence.id == t.speaker
            && t.evidence.living > 0));
    assert_eq!(result.turns.len(), 5);
    assert!(
        matches!(result.result.as_ref().unwrap().kind,EventKind::Diplomacy{event:DiplomaticEvent::Changed{action,origin:DiplomaticOrigin::LocalRules,..}} if action==intent.action)
    );
    assert!(events.contains(result.result.as_ref().unwrap()));
    assert!(!s.claim_diplomatic_intent(intent.id));
}

#[test]
fn territorial_peer_can_decline_a_pact_without_relation_change() {
    use genesis_core::{DiplomaticIntentStatus, DiplomaticNativeTurnKind};
    let mut s = Simulation::civilization_demo().unwrap();
    s.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    s.step();
    assert!(s
        .settle_civic_target(1, CivilizationChoice::Pact, 3)
        .is_some());
    let id = s.diplomatic_intents().last().unwrap().id;
    for _ in 0..15 {
        s.step();
    }
    let result = s
        .diplomatic_intents()
        .into_iter()
        .find(|i| i.id == id)
        .unwrap();
    assert_eq!(result.status, DiplomaticIntentStatus::Declined);
    assert_eq!(
        result.turns.last().unwrap().kind,
        DiplomaticNativeTurnKind::Reject
    );
    assert_eq!(result.turns.last().unwrap().speaker, 3);
    assert_eq!(s.relation_status(1, 3), RelationStatus::Neutral);
    assert!(result.result.is_none());
}

#[test]
fn claimed_intent_requires_exact_resolution_and_cannot_replay_after_cancel_or_restore() {
    use genesis_core::{DiplomaticEndReason, DiplomaticIntentStatus, DiplomaticResolution};
    let mut s = Simulation::civilization_demo().unwrap();
    s.settle_civic_target(1, CivilizationChoice::Pact, 2)
        .unwrap();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    assert!(!s.claim_diplomatic_intent(intent.id));
    let before = s.snapshot();
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            DiplomaticAction {
                target: 3,
                ..intent.action
            },
            DiplomaticResolution::BilateralAccepted
        )
        .is_none());
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::EscalationAfterResponse
        )
        .is_none());
    assert_eq!(s.snapshot(), before);
    let mut restored = Simulation::restore(before).unwrap();
    assert!(restored.diplomatic_intents().is_empty());
    assert!(restored
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::BilateralAccepted
        )
        .is_none());
    assert!(s.cancel_diplomatic_intent(intent.id, DiplomaticEndReason::Deadline));
    for _ in 0..20 {
        s.step();
    }
    assert_eq!(s.relation_status(1, 2), RelationStatus::Neutral);
    assert_eq!(
        s.diplomatic_intents()[0].status,
        DiplomaticIntentStatus::Expired
    );
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::BilateralAccepted
        )
        .is_none());
}

#[test]
fn manual_transition_invalidates_open_intent_and_legacy_pending_is_not_reauthorized() {
    use genesis_core::{DiplomaticIntentStatus, DiplomaticResolution};
    let mut s = Simulation::civilization_demo().unwrap();
    let action = ModelAction::Civilization {
        tribe_id: 1,
        choice: CivilizationChoice::Pact,
    };
    s.queue(Command::ModelProposal { serial: 4, action })
        .unwrap();
    let mut restored = Simulation::restore(s.snapshot()).unwrap();
    let events = restored.step();
    assert!(events.iter().any(|e| matches!(
        e.kind,
        EventKind::ModelResolved {
            serial: 4,
            applied: false
        }
    )));
    assert!(restored.diplomatic_intents().is_empty());
    s.step();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    s.queue(Command::Diplomacy {
        action: intent.action,
    })
    .unwrap();
    s.step();
    assert_eq!(
        s.diplomatic_intents()[0].status,
        DiplomaticIntentStatus::Cancelled
    );
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::BilateralAccepted
        )
        .is_none());
}

#[test]
fn claimed_war_needs_escalation_proof_and_timeout_never_declares_it() {
    use genesis_core::{DiplomaticEndReason, DiplomaticOrigin, DiplomaticResolution};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .faith = genesis_core::Faith::Sovereignty;
    let mut s = Simulation::restore(snap.clone()).unwrap();
    s.settle_civic_target(1, CivilizationChoice::DeclareWar, 2)
        .unwrap();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::BilateralAccepted
        )
        .is_none());
    assert!(s.cancel_diplomatic_intent(intent.id, DiplomaticEndReason::ModelFailed));
    for _ in 0..25 {
        s.step();
    }
    assert_eq!(s.relation_status(1, 2), RelationStatus::Neutral);
    let mut s = Simulation::restore(snap).unwrap();
    s.settle_civic_target(1, CivilizationChoice::DeclareWar, 2)
        .unwrap();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    assert!(matches!(
        s.settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::EscalationAfterResponse
        )
        .unwrap()
        .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::Model,
                to: RelationStatus::Hostile,
                ..
            }
        }
    ));
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::EscalationAfterResponse
        )
        .is_none());
}

#[test]
fn changed_model_civic_cooldown_rejects_claimed_settlement_without_mutation() {
    use genesis_core::{DiplomaticIntentStatus, DiplomaticRejection, DiplomaticResolution};
    let mut s = Simulation::civilization_demo().unwrap();
    s.settle_civic_target(1, CivilizationChoice::Pact, 2)
        .unwrap();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    assert!(s.claimed_diplomatic_readiness(intent.id));
    assert_eq!(s.claimed_diplomatic_ready_tick(intent.id), Some(s.tick()));
    s.queue(Command::ModelProposal {
        serial: 7,
        action: ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Faith,
        },
    })
    .unwrap();
    assert!(s.step().iter().any(|e| matches!(
        e.kind,
        EventKind::ModelResolved {
            serial: 7,
            applied: true
        }
    )));
    assert!(!s.claimed_diplomatic_readiness(intent.id));
    assert!(s
        .claimed_diplomatic_ready_tick(intent.id)
        .is_some_and(|t| t > s.tick()));
    let event = s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::BilateralAccepted,
        )
        .unwrap();
    assert!(matches!(
        event.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Rejected {
                reason: DiplomaticRejection::Cooldown,
                ..
            }
        }
    ));
    assert_eq!(s.relation_status(1, 2), RelationStatus::Neutral);
    assert_eq!(
        s.diplomatic_intents()[0].status,
        DiplomaticIntentStatus::Rejected
    );
}

#[test]
fn failed_food_quote_cancels_opening_and_no_dispute_or_war_is_started() {
    use genesis_core::{DiplomaticIntentStatus, DiplomaticResolution};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.food = 0;
            r.hunger = 80;
        }
    }
    let mut s = Simulation::restore(snap).unwrap();
    s.settle_food_dispute_target(1, 2).unwrap();
    let intent = s.diplomatic_intents().pop().unwrap();
    assert!(s.claim_diplomatic_intent(intent.id));
    s.queue(Command::SetCombatEnabled { enabled: false })
        .unwrap();
    s.step();
    assert_eq!(
        s.diplomatic_intents()[0].status,
        DiplomaticIntentStatus::Cancelled
    );
    assert!(s
        .settle_claimed_diplomacy(
            intent.id,
            intent.action,
            DiplomaticResolution::EscalationAfterResponse
        )
        .is_none());
    assert_eq!(s.relation_status(1, 2), RelationStatus::Neutral);
    assert!(s.civilization().unwrap().disputes.pending.is_empty());
}

#[test]
fn legacy_model_cannot_retarget_after_earlier_manual_command() {
    let mut s = Simulation::civilization_demo().unwrap();
    s.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    s.queue(Command::ModelProposal {
        serial: 8,
        action: ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Pact,
        },
    })
    .unwrap();
    let events = s.step();
    assert!(events.iter().any(|e| matches!(
        e.kind,
        EventKind::ModelResolved {
            serial: 8,
            applied: false
        }
    )));
    assert!(s.diplomatic_intents().is_empty());
    assert_eq!(s.relation_status(1, 2), RelationStatus::Allied);
    assert_eq!(s.relation_status(1, 3), RelationStatus::Neutral);
}

#[test]
fn unclaimed_model_war_cannot_inherit_territorial_mandate_without_native_pressure() {
    use genesis_core::{DiplomaticEndReason, DiplomaticIntentStatus, DiplomaticOrigin};
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&1)
        .unwrap()
        .faith = genesis_core::Faith::Sovereignty;
    for tribe in &mut snap.tribes {
        tribe.economy.stock.food = 80;
        tribe.economy.stock.wood = 20;
        tribe.economy.stock.stone = 20;
    }
    let mut sim = Simulation::restore(snap).unwrap();
    sim.settle_civic_target(1, CivilizationChoice::DeclareWar, 2)
        .expect("the initial model mandate admits a proposal, not a native war");
    let intent = sim.diplomatic_intents().pop().unwrap();
    assert_eq!(intent.origin, DiplomaticOrigin::Model);
    assert!(!intent.claimed_by_model);
    // Deliberately leave unclaimed: equivalent to a host lacking authority
    // for the second party; the core must not perform model-only escalation.
    for _ in 0..30 {
        sim.step();
        assert_eq!(sim.relation_status(1, 2), RelationStatus::Neutral);
    }
    let result = sim
        .diplomatic_intents()
        .into_iter()
        .find(|i| i.id == intent.id)
        .unwrap();
    assert_eq!(result.status, DiplomaticIntentStatus::Cancelled);
    assert_eq!(
        result.reason,
        Some(DiplomaticEndReason::WorldConditionsChanged)
    );
    assert!(result.result.is_none());
    assert!(result.turns.is_empty());
}
