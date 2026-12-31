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

#[test]
fn crisis_requires_an_eligible_receiver_and_round_and_cannot_duplicate() {
    use genesis_core::{CrisisChoice, EventKind};
    let mut snap = Simulation::valley_demo().unwrap().snapshot();
    for r in &mut snap.entities {
        if r.tribe_id == Some(2) {
            r.food = 0;
            r.hunger = 85;
        }
    }
    snap.tribes[0].economy.stock.food = 20;
    snap.tribes[1].economy.stock.food = 0;
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(sim.valley_crisis().unwrap().eligible);
    for (serial, tribe_id, round) in [(1, 1, 1), (2, 2, 2), (3, 2, 1), (4, 2, 1)] {
        sim.queue(Command::ModelProposal {
            serial,
            action: ModelAction::Crisis {
                tribe_id,
                round,
                choice: CrisisChoice::Raid,
            },
        })
        .unwrap();
    }
    let accepted: Vec<_> = sim
        .step()
        .into_iter()
        .filter_map(|e| match e.kind {
            EventKind::ModelResolved {
                serial,
                applied: true,
            } => Some(serial),
            _ => None,
        })
        .collect();
    assert_eq!(accepted, vec![3]);
    assert!(sim.valley().unwrap().crisis_mandate.is_some());
    let mut invalid_old = sim.snapshot();
    invalid_old.version = 16;
    invalid_old.ecology.random = None;
    invalid_old.wildlife = None;
    assert!(Simulation::restore(invalid_old).is_err());
}

#[test]
fn ordinary_eight_season_benchmark_preserves_peace_and_v16_legacy() {
    let mut world = Simulation::valley_demo().unwrap();
    let mut old = world.snapshot();
    old.version = 16;
    old.ecology.random = None;
    old.wildlife = None;
    let old: genesis_core::Snapshot =
        serde_json::from_str(&serde_json::to_string(&old).unwrap()).unwrap();
    let mut loaded = Simulation::restore(old).unwrap();
    assert_eq!(world.snapshot(), loaded.snapshot());
    while world.tick() < 480 {
        assert_eq!(world.step(), loaded.step());
    }
    let valley = world.valley().unwrap();
    assert_eq!(valley.history.len(), 8);
    assert!(valley.crisis_history.is_empty());
    assert_eq!(valley.tension_until, 0);
    println!(
        "PEACEFUL_EIGHT_SEASONS {:?}",
        valley.history.iter().map(|c| c.living).collect::<Vec<_>>()
    );
    assert!(valley
        .history
        .iter()
        .all(|c| c.living.iter().all(|n| *n > 0)));
}
