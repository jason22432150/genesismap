use genesis_core::{
    CivilizationChoice, Command, DiplomaticAction, DiplomaticEvent, DiplomaticKind, EconomyEvent,
    EventKind, RelationStatus, Simulation, Stock, StoryAction,
};

#[test]
fn stale_directed_diplomacy_cannot_retarget_a_third_tribe() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    // The replacement peer is explicitly cooperative so this fixture can
    // verify the exact pair's successful agenda, not predetermined consent.
    snap.civilization
        .as_mut()
        .unwrap()
        .cultures
        .get_mut(&3)
        .unwrap()
        .faith = genesis_core::Faith::Exchange;
    let mut sim = Simulation::restore(snap).unwrap();
    assert_eq!(
        sim.civic_expected_target(1, CivilizationChoice::Pact),
        Some(2)
    );
    // Native player action changes the original candidate while a host
    // proposal is pending. The ordinary native selector now prefers tribe 3.
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    sim.step();
    assert_eq!(
        sim.civic_expected_target(1, CivilizationChoice::Pact),
        Some(3)
    );
    let before = sim.snapshot();
    assert!(sim
        .settle_civic_target(1, CivilizationChoice::Pact, 2)
        .is_none());
    assert_eq!(sim.snapshot(), before);
    let events = sim
        .settle_civic_target(1, CivilizationChoice::Pact, 3)
        .unwrap();
    let intent_id = events
        .iter()
        .find_map(|e| match e.kind {
            EventKind::DiplomaticIntentOpened {
                intent_id,
                action:
                    DiplomaticAction {
                        actor: 1,
                        target: 3,
                        kind: DiplomaticKind::Pact,
                    },
            } => Some(intent_id),
            _ => None,
        })
        .expect("exact proposal");
    assert_eq!(sim.relation_status(1, 3), RelationStatus::Neutral);
    // #3 is in native envoy range but outside the formal model meeting range.
    let mut events = vec![];
    for _ in 0..15 {
        events.extend(sim.step());
    }
    assert!(events.iter().any(|e| matches!(
        e.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                action: DiplomaticAction {
                    actor: 1,
                    target: 3,
                    kind: DiplomaticKind::Pact
                },
                ..
            }
        }
    )));
    assert_eq!(
        sim.diplomatic_intents()
            .iter()
            .find(|i| i.id == intent_id)
            .unwrap()
            .turns
            .len(),
        5
    );
    assert_eq!(sim.relation_status(1, 3), RelationStatus::Allied);
    assert_eq!(sim.snapshot().pending, before.pending);
    assert_eq!(
        sim.civilization().unwrap().history.last().unwrap().target,
        3
    );
}

#[test]
fn resource_trade_is_bound_to_dispatch_candidate_and_conserves_stock() {
    let sim = Simulation::civilization_demo().unwrap();
    let mut fixture = sim.snapshot();
    fixture.tribes[0].economy.stock = Stock {
        wood: 12,
        ..Default::default()
    };
    fixture.tribes[1].economy.stock = Stock {
        stone: 8,
        ..Default::default()
    };
    fixture.tribes[2].economy.stock = Stock {
        food: 10,
        ..Default::default()
    };
    let mut sim = Simulation::restore(fixture).unwrap();
    assert_eq!(
        sim.civic_expected_target(1, CivilizationChoice::Trade),
        Some(2)
    );
    // Same world identity, but the original target's surplus is consumed.
    let mut changed = sim.snapshot();
    changed.tribes[1].economy.stock = Stock::default();
    sim = Simulation::restore(changed).unwrap();
    assert_eq!(
        sim.civic_expected_target(1, CivilizationChoice::Trade),
        Some(3)
    );
    let before = sim.snapshot();
    assert!(sim
        .settle_civic_target(1, CivilizationChoice::Trade, 2)
        .is_none());
    assert_eq!(sim.snapshot(), before);
    let events = sim
        .settle_civic_target(1, CivilizationChoice::Trade, 3)
        .unwrap();
    assert!(events.iter().any(|e| matches!(
        e.kind,
        EventKind::Economy {
            event: EconomyEvent::Traded { from: 1, to: 3, .. }
        }
    )));
    assert_eq!(
        sim.tribes()[1].economy.stock,
        before.tribes[1].economy.stock
    );
    assert_eq!(
        sim.tribes()
            .iter()
            .map(|t| t.economy.stock.total())
            .sum::<u64>(),
        before
            .tribes
            .iter()
            .map(|t| t.economy.stock.total())
            .sum::<u64>()
    );
    let history = sim.civilization().unwrap().history.last().unwrap();
    assert_eq!(
        (history.actor, history.target, history.action),
        (1, 3, StoryAction::Trade)
    );
    assert_eq!(sim.snapshot().pending, before.pending);
    // Same copy on a new call cannot repeat due to civic cooldown.
    assert!(sim
        .settle_civic_target(1, CivilizationChoice::Trade, 3)
        .is_none());
}

#[test]
fn unsupported_or_malformed_targets_fail_closed() {
    let mut sim = Simulation::civilization_demo().unwrap();
    let before = sim.snapshot();
    for (actor, choice, target) in [
        (0, CivilizationChoice::Trade, 2),
        (1, CivilizationChoice::Trade, 0),
        (1, CivilizationChoice::Pact, 1),
        (1, CivilizationChoice::Peace, 99),
        (1, CivilizationChoice::Faith, 2),
        (1, CivilizationChoice::FoodDispute, 2),
    ] {
        assert!(sim.settle_civic_target(actor, choice, target).is_none());
        assert_eq!(sim.snapshot(), before);
    }
    assert!(sim
        .civic_expected_target(1, CivilizationChoice::Faith)
        .is_none());
}
