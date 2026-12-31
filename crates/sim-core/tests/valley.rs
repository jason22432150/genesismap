use genesis_core::{Command, GranaryChoice, ModelAction, Simulation};

fn decide(s: &mut Simulation, id: u64, choice: GranaryChoice) {
    s.queue(Command::ModelProposal {
        serial: id,
        action: ModelAction::Granary {
            tribe_id: id,
            choice,
        },
    })
    .unwrap();
}
#[test]
fn two_tribes_choose_differently_and_the_ledger_survives_reload() {
    let mut share = Simulation::valley_demo().unwrap();
    let mut hold = Simulation::restore(share.snapshot()).unwrap();
    decide(&mut share, 1, GranaryChoice::Share);
    decide(&mut hold, 1, GranaryChoice::Keep);
    while share.tick() < 60 {
        share.step();
        hold.step();
    }
    let council = share.valley().unwrap().history.last().unwrap();
    assert_eq!(council.donor, 1);
    assert!(council.gift > 0 && council.model && council.choice == GranaryChoice::Share);
    assert_eq!(hold.valley().unwrap().history.last().unwrap().gift, 0);
    assert_eq!(share.valley().unwrap().balance, i32::from(council.gift));
    let restored = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&share.snapshot()).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(share.snapshot(), restored.snapshot());
    decide(&mut share, 2, GranaryChoice::Reciprocate);
    while share.tick() < 120 {
        share.step();
    }
    let reply = share.valley().unwrap().history.last().unwrap();
    assert_eq!(reply.donor, 2);
    assert!(reply.gift > 0 && reply.model);
    while share.tick() < 240 {
        share.step();
    }
    assert!(!share.valley().unwrap().history.last().unwrap().model);
}

#[test]
fn ordinary_world_does_not_hold_councils() {
    let mut sim = Simulation::new(2);
    decide(&mut sim, 1, GranaryChoice::Share);
    assert!(sim.step().iter().any(|e| matches!(
        e.kind,
        genesis_core::EventKind::ModelResolved { applied: false, .. }
    )));
    assert!(sim.valley().is_none());
}

#[test]
fn legacy_and_corrupt_records_are_rejected_and_history_is_bounded() {
    let mut sim = Simulation::valley_demo().unwrap();
    while sim.tick() < 840 {
        sim.step();
    }
    let snapshot = sim.snapshot();
    assert_eq!(snapshot.valley.as_ref().unwrap().history.len(), 12);
    let mut archived = Simulation::restore(snapshot.clone()).unwrap();
    for _ in 0..60 {
        assert_eq!(sim.step(), archived.step());
    }
    assert_eq!(sim.snapshot(), archived.snapshot());
    let mut corrupt = snapshot.clone();
    corrupt.valley.as_mut().unwrap().history[0].gift = 120;
    assert!(Simulation::restore(corrupt).is_err());
    let mut old = snapshot;
    old.version = 10;
    assert!(Simulation::restore(old).is_err());
}

#[test]
fn council_forecast_is_native_and_wrong_donor_is_rejected() {
    let mut s = Simulation::valley_demo().unwrap();
    let quote = s.valley_forecast().unwrap();
    assert_eq!(quote.round, 1);
    assert_eq!(quote.donor, 1);
    assert_eq!(quote.settle_tick, 60);
    assert_eq!(quote.stock_before_harvest, [10, 2]);
    assert_eq!(quote.harvest, 18);
    assert_eq!(quote.spoiled, 2);
    assert_eq!(quote.stock_after_harvest, [28, 0]);
    assert_eq!(quote.gift_if_share, 6);
    assert_eq!(quote.gift_if_reciprocate, 0);
    decide(&mut s, 2, GranaryChoice::Share);
    assert!(s.step().iter().any(|e| matches!(
        e.kind,
        genesis_core::EventKind::ModelResolved { applied: false, .. }
    )));
    assert!(s.valley().unwrap().mandates[1].is_none());
    assert!(s.valley_forecast().is_some());
}
