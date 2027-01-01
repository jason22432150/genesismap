use genesis_core::{CivilizationChoice, Command, EventKind, ModelAction, Simulation, SocialChoice};

fn submit(sim: &mut Simulation, action: ModelAction) -> bool {
    sim.queue(Command::ModelProposal { serial: 1, action })
        .unwrap();
    sim.step()
        .iter()
        .any(|e| matches!(e.kind, EventKind::ModelResolved { applied: true, .. }))
}
#[test]
fn life_and_civilization_choices_are_real_and_saved() {
    let mut sim = Simulation::civilization_demo().unwrap();
    assert_eq!(sim.tribes().len(), 3);
    let actor = sim.residents()[0].id;
    assert!(submit(
        &mut sim,
        ModelAction::Social {
            resident_id: actor,
            choice: SocialChoice::Befriend
        }
    ));
    assert!(sim
        .civilization()
        .unwrap()
        .bonds
        .iter()
        .any(|b| (b.a == actor || b.b == actor) && b.trust > 0));
    assert!(submit(
        &mut sim,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Pact
        }
    ));
    assert!(
        sim.snapshot().relations.is_empty(),
        "proposal is not settlement"
    );
    let pending = sim.diplomatic_intents().pop().unwrap();
    assert!(sim.claim_diplomatic_intent(pending.id));
    assert!(matches!(
        sim.settle_claimed_diplomacy(
            pending.id,
            pending.action,
            genesis_core::DiplomaticResolution::BilateralAccepted
        )
        .unwrap()
        .kind,
        EventKind::Diplomacy {
            event: genesis_core::DiplomaticEvent::Changed { .. }
        }
    ));
    assert!(!sim.snapshot().relations.is_empty());
    for _ in 0..300 {
        sim.step();
    }
    let chronicle = sim.civilization().unwrap();
    assert!(chronicle.history.iter().any(|s| !s.model));
    assert!(chronicle.people.values().any(|p| p.parents.is_some()) || sim.population() > 0);
    let restored = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&sim.snapshot()).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(restored.snapshot(), sim.snapshot());
    let mut corrupt = sim.snapshot();
    corrupt.version = 11;
    assert!(Simulation::restore(corrupt).is_err());
}
#[test]
fn ordinary_world_rejects_new_model_actions() {
    let mut sim = Simulation::new(17);
    assert!(!submit(
        &mut sim,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Faith
        }
    ));
}

#[test]
fn offline_population_maintains_multiple_living_villages_and_different_social_outcomes() {
    let mut sim = Simulation::civilization_demo().unwrap();
    let mut seen = std::collections::BTreeSet::new();
    let mut births = 0;
    for _ in 0..480 {
        for e in sim.step() {
            if matches!(e.kind, EventKind::Born { .. }) {
                births += 1;
            }
        }
        for s in &sim.civilization().unwrap().history {
            seen.insert(format!("{:?}", s.action));
        }
    }
    println!(
        "living={} births={} events={:?}",
        sim.population(),
        births,
        seen
    );
    assert!(sim.population() >= 12);
    assert!(
        sim.residents()
            .iter()
            .filter_map(|r| r.tribe_id)
            .collect::<std::collections::BTreeSet<_>>()
            .len()
            >= 2
    );
    assert!(seen.contains("Court") && seen.contains("Befriend") && seen.contains("Pact"));
    assert!(births > 0);
    assert!(seen.contains("Trade") && seen.contains("FoundNation") && seen.contains("Faith"));
    assert!(sim
        .civilization()
        .unwrap()
        .people
        .values()
        .any(|p| p.parents.is_some()));
    let saved = sim.snapshot();
    assert_eq!(
        Simulation::restore(saved.clone()).unwrap().snapshot(),
        saved
    );
}

#[test]
fn competing_model_civic_choices_trigger_real_trade_nation_and_faith() {
    let seed = Simulation::civilization_demo().unwrap().snapshot();
    let mut trader = Simulation::restore(seed.clone()).unwrap();
    let mut founder = Simulation::restore(seed.clone()).unwrap();
    let mut believer = Simulation::restore(seed).unwrap();
    let before = trader.tribes()[0].economy.stock;
    assert!(submit(
        &mut trader,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Trade
        }
    ));
    assert!(trader
        .civilization()
        .unwrap()
        .history
        .iter()
        .any(|s| s.model && s.action == genesis_core::StoryAction::Trade && s.amount == 2));
    assert_ne!(trader.tribes()[0].economy.stock, before);
    assert!(submit(
        &mut founder,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::FoundNation
        }
    ));
    assert!(founder.tribes()[0].economy.nation.is_some());
    assert!(trader.tribes()[0].economy.nation.is_none());
    assert!(submit(
        &mut believer,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Faith
        }
    ));
    assert_eq!(
        believer.civilization().unwrap().cultures[&1].faith,
        genesis_core::Faith::Exchange
    );
    assert!(!submit(
        &mut believer,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Faith
        }
    ));
}

#[test]
fn model_betrayal_breaks_an_existing_partnership_and_reduces_trust() {
    let mut fixture = Simulation::civilization_demo().unwrap();
    let actor = fixture.residents()[0].id;
    assert!(submit(
        &mut fixture,
        ModelAction::Social {
            resident_id: actor,
            choice: SocialChoice::Befriend
        }
    ));
    let mut snap = fixture.snapshot();
    let bond = snap
        .civilization
        .as_mut()
        .unwrap()
        .bonds
        .iter_mut()
        .find(|b| b.a == actor || b.b == actor)
        .unwrap();
    let target = if bond.a == actor { bond.b } else { bond.a };
    bond.trust = 70;
    let c = snap.civilization.as_mut().unwrap();
    c.people.get_mut(&actor).unwrap().partner = Some(target);
    c.people.get_mut(&target).unwrap().partner = Some(actor);
    // Put the established couple at their camp, clear the prior cooldown.
    c.people.get_mut(&actor).unwrap().memories.clear();
    c.people.get_mut(&actor).unwrap().last_model_decision = 0;
    c.people.get_mut(&actor).unwrap().last_decision = 0;
    let home = (snap.tribes[0].x, snap.tribes[0].y);
    for r in snap
        .entities
        .iter_mut()
        .filter(|r| r.id == actor || r.id == target)
    {
        r.x = home.0;
        r.y = home.1;
    }
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(submit(
        &mut sim,
        ModelAction::Social {
            resident_id: actor,
            choice: SocialChoice::Betray
        }
    ));
    let state = sim.civilization().unwrap();
    assert_eq!(state.people[&actor].partner, None);
    assert_eq!(state.people[&target].partner, None);
    assert_eq!(
        state
            .bonds
            .iter()
            .find(|b| b.a == actor && b.b == target)
            .unwrap()
            .trust,
        35
    );
    assert!(state
        .history
        .iter()
        .any(|s| s.model && s.action == genesis_core::StoryAction::Betray));
    assert!(!submit(
        &mut sim,
        ModelAction::Social {
            resident_id: u64::MAX,
            choice: SocialChoice::Care
        }
    ));
}

#[test]
fn diplomatic_history_attributes_model_and_offline_civic_decisions() {
    use genesis_core::{DiplomaticEvent, DiplomaticOrigin};
    let mut sim = Simulation::civilization_demo().unwrap();
    sim.queue(Command::ModelProposal {
        serial: 1,
        action: ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Pact,
        },
    })
    .unwrap();
    assert!(sim
        .step()
        .iter()
        .any(|e| matches!(e.kind, EventKind::DiplomaticIntentOpened { .. })));
    assert!(sim.snapshot().relations.is_empty());
    let pending = sim.diplomatic_intents().pop().unwrap();
    assert_eq!(pending.origin, DiplomaticOrigin::Model);
    assert!(sim.claim_diplomatic_intent(pending.id));
    // Core trusted-host settlement fixture; actual ticket/turn proof covered by bridge tests.
    assert!(matches!(
        sim.settle_claimed_diplomacy(
            pending.id,
            pending.action,
            genesis_core::DiplomaticResolution::BilateralAccepted
        )
        .unwrap()
        .kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::Model,
                ..
            }
        }
    ));
    let mut local = false;
    for _ in 0..240 {
        local |= sim.step().iter().any(|e| {
            matches!(
                e.kind,
                EventKind::Diplomacy {
                    event: DiplomaticEvent::Changed {
                        origin: DiplomaticOrigin::LocalRules,
                        ..
                    }
                }
            )
        });
    }
    assert!(local);
}

#[test]
fn restore_rejects_a_cross_tribe_or_underage_partnership() {
    let s = Simulation::civilization_demo().unwrap();
    let mut snap = s.snapshot();
    let a = snap.entities[0].id;
    let b = snap.entities[12].id;
    let core = snap.civilization.as_mut().unwrap();
    core.people.get_mut(&a).unwrap().partner = Some(b);
    core.people.get_mut(&b).unwrap().partner = Some(a);
    assert!(Simulation::restore(snap).is_err());

    let mut snap = s.snapshot();
    let b = snap.entities[1].id;
    snap.entities[1].age_ticks = 0;
    let core = snap.civilization.as_mut().unwrap();
    core.people.get_mut(&a).unwrap().partner = Some(b);
    core.people.get_mut(&b).unwrap().partner = Some(a);
    assert!(Simulation::restore(snap).is_err());
}
