use genesis_core::{
    Building, CivilizationChoice, Command, EventKind, ModelAction, NationPolicy, Simulation,
    SocialChoice, Stock,
};

#[test]
fn unavailable_actions_are_not_advertised_and_preview_is_pure() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    let actor = snap.entities[0].id;
    snap.entities[0].food = 0;
    for r in &mut snap.entities {
        if r.id != actor {
            r.hunger = 55;
        }
    }
    for tribe in &mut snap.tribes {
        tribe.economy.stock = Stock::default();
    }
    let sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    let unavailable = [
        ModelAction::Social {
            resident_id: actor,
            choice: SocialChoice::Care,
        },
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Trade,
        },
        ModelAction::Build {
            tribe_id: 1,
            building: Building::Residence,
        },
        ModelAction::Craft {
            tribe_id: 1,
            batches: 0,
        },
        ModelAction::SetPolicy {
            tribe_id: 999,
            policy: NationPolicy::Craft,
        },
        ModelAction::Rest { resident_id: 999 },
    ];
    for action in unavailable {
        assert!(!sim.model_action_is_available(&action), "{action:?}");
    }
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn available_actions_match_real_native_application() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    let actor = snap.entities[0].id;
    let (x, y, tribe) = (
        snap.entities[0].x,
        snap.entities[0].y,
        snap.entities[0].tribe_id,
    );
    let target = snap
        .entities
        .iter_mut()
        .find(|r| r.id != actor && r.tribe_id == tribe)
        .unwrap();
    target.x = x;
    target.y = y;
    target.hunger = 55;
    target.food = 0;
    snap.tribes[0].economy.stock = Stock {
        wood: 12,
        ..Stock::default()
    };
    snap.tribes[1].economy.stock = Stock {
        stone: 8,
        ..Stock::default()
    };
    let sim = Simulation::restore(snap).unwrap();
    for action in [
        ModelAction::Social {
            resident_id: actor,
            choice: SocialChoice::Care,
        },
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Trade,
        },
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Pact,
        },
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::Faith,
        },
    ] {
        assert!(sim.model_action_is_available(&action), "{action:?}");
        let mut copy = Simulation::restore(sim.snapshot()).unwrap();
        copy.queue(Command::ModelProposal { serial: 1, action })
            .unwrap();
        assert!(
            copy.step().iter().any(|event| matches!(
                event.kind,
                EventKind::ModelResolved {
                    serial: 1,
                    applied: true
                }
            )),
            "{action:?}"
        );
    }
}

fn assert_mask(sim: &Simulation, action: ModelAction, expected: bool) {
    let snapshot = sim.snapshot();
    assert_eq!(
        sim.model_action_is_available(&action),
        expected,
        "{action:?}"
    );
    assert_eq!(sim.snapshot(), snapshot);
    let mut copy = Simulation::restore(snapshot).unwrap();
    copy.queue(Command::ModelProposal { serial: 1, action })
        .unwrap();
    let applied = copy.step().iter().any(|e| {
        matches!(
            e.kind,
            EventKind::ModelResolved {
                serial: 1,
                applied: true
            }
        )
    });
    assert_eq!(applied, expected, "native {action:?}");
}

#[test]
fn economy_and_civic_masks_match_native_stock_and_policy() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    snap.tribes[0].economy.stock = Stock {
        wood: 20,
        stone: 10,
        ..Default::default()
    };
    let mut sim = Simulation::restore(snap).unwrap();
    let build = ModelAction::Build {
        tribe_id: 1,
        building: Building::Workshop,
    };
    let craft = ModelAction::Craft {
        tribe_id: 1,
        batches: 2,
    };
    let found = ModelAction::Civilization {
        tribe_id: 1,
        choice: CivilizationChoice::FoundNation,
    };
    let policy = ModelAction::SetPolicy {
        tribe_id: 1,
        policy: NationPolicy::Craft,
    };
    assert_mask(&sim, build, true);
    assert_mask(&sim, craft, false);
    assert_mask(&sim, policy, false);
    assert_mask(&sim, found, true);
    sim.queue(Command::ModelProposal {
        serial: 1,
        action: build,
    })
    .unwrap();
    sim.queue(Command::ModelProposal {
        serial: 2,
        action: found,
    })
    .unwrap();
    sim.step();
    assert_mask(&sim, build, false);
    assert_mask(&sim, craft, true);
    assert_mask(
        &sim,
        ModelAction::Craft {
            tribe_id: 1,
            batches: 5,
        },
        false,
    );
    assert_mask(&sim, policy, true);
    assert_mask(
        &sim,
        ModelAction::SetPolicy {
            tribe_id: 1,
            policy: NationPolicy::Subsistence,
        },
        false,
    );
    assert_mask(&sim, found, false);
}

#[test]
fn social_and_rest_masks_observe_real_constraints() {
    use genesis_core::Bond;
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    let actor = snap.entities[0].id;
    let target = snap.entities[1].id;
    let (x, y) = (snap.entities[0].x, snap.entities[0].y);
    snap.entities[1].x = x;
    snap.entities[1].y = y;
    snap.entities[0].food = 0;
    let choice = |choice| ModelAction::Social {
        resident_id: actor,
        choice,
    };
    let sim = Simulation::restore(snap.clone()).unwrap();
    assert_mask(&sim, choice(SocialChoice::Court), false);
    assert_mask(&sim, choice(SocialChoice::Betray), false);
    snap.civilization.as_mut().unwrap().bonds = vec![Bond {
        a: actor.min(target),
        b: actor.max(target),
        trust: 30,
    }];
    let sim = Simulation::restore(snap.clone()).unwrap();
    assert_mask(&sim, choice(SocialChoice::Court), true);
    assert_mask(&sim, choice(SocialChoice::Betray), true);
    let person = snap
        .civilization
        .as_mut()
        .unwrap()
        .people
        .get_mut(&actor)
        .unwrap();
    person.last_decision = snap.tick;
    person.last_model_decision = snap.tick;
    let sim = Simulation::restore(snap.clone()).unwrap();
    assert_mask(&sim, choice(SocialChoice::Befriend), false);

    // Pick the resident whose next tick is an action interval.
    let r = snap
        .entities
        .iter_mut()
        .find(|r| (snap.tick + 1 + r.id).is_multiple_of(4))
        .unwrap();
    r.energy = 55;
    r.hunger = 5;
    r.food = 1;
    let id = r.id;
    let rest = ModelAction::Rest { resident_id: id };
    let sim = Simulation::restore(snap.clone()).unwrap();
    assert_mask(&sim, rest, true);
    let r = snap.entities.iter_mut().find(|r| r.id == id).unwrap();
    r.hunger = 80;
    assert_mask(&Simulation::restore(snap).unwrap(), rest, false);
}

#[test]
fn valley_and_exact_dispute_masks_use_native_round_and_target() {
    use genesis_core::{CrisisChoice, GranaryChoice};
    let mut snap = Simulation::valley_demo().unwrap().snapshot();
    for r in &mut snap.entities {
        if r.tribe_id == Some(2) {
            r.food = 0;
            r.hunger = 85;
        }
    }
    snap.tribes[0].economy.stock.food = 20;
    snap.tribes[1].economy.stock.food = 0;
    let sim = Simulation::restore(snap).unwrap();
    assert_mask(
        &sim,
        ModelAction::Granary {
            tribe_id: 1,
            choice: GranaryChoice::Share,
        },
        true,
    );
    assert_mask(
        &sim,
        ModelAction::Granary {
            tribe_id: 2,
            choice: GranaryChoice::Share,
        },
        false,
    );
    assert_mask(
        &sim,
        ModelAction::Crisis {
            tribe_id: 2,
            round: 1,
            choice: CrisisChoice::Abstain,
        },
        true,
    );
    assert_mask(
        &sim,
        ModelAction::Crisis {
            tribe_id: 2,
            round: 2,
            choice: CrisisChoice::Abstain,
        },
        false,
    );
    let sim = Simulation::civilization_demo().unwrap();
    assert_mask(
        &sim,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 2,
        },
        false,
    );
    assert_mask(
        &sim,
        ModelAction::Civilization {
            tribe_id: 1,
            choice: CivilizationChoice::FoodDispute,
        },
        false,
    );
    let mut snap = sim.snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for resident in &mut snap.entities {
        if resident.tribe_id == Some(1) {
            resident.food = 0;
            resident.hunger = 80;
        }
    }
    let sim = Simulation::restore(snap).unwrap();
    let target = sim.food_dispute_quote(1).unwrap().target.unwrap();
    assert_mask(
        &sim,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: target,
        },
        true,
    );
    assert_mask(
        &sim,
        ModelAction::FoodDispute {
            tribe_id: 1,
            expected_target: 999,
        },
        false,
    );
}

#[test]
fn bounded_preview_work_at_100_500_1000_residents() {
    let base = Simulation::civilization_demo().unwrap().snapshot();
    for population in [100, 500, 1000] {
        let mut snap = base.clone();
        while snap.entities.len() < population {
            let mut r = base.entities[0].clone();
            r.id = snap.next_resident_id;
            snap.next_resident_id += 1;
            let person = base.civilization.as_ref().unwrap().people[&base.entities[0].id].clone();
            snap.civilization
                .as_mut()
                .unwrap()
                .people
                .insert(r.id, person);
            snap.entities.push(r);
        }
        let sim = Simulation::restore(snap).unwrap();
        let before = sim.snapshot();
        let start = std::time::Instant::now();
        for _ in 0..20 {
            for choice in [
                SocialChoice::Care,
                SocialChoice::Befriend,
                SocialChoice::Betray,
                SocialChoice::Court,
            ] {
                std::hint::black_box(sim.model_action_is_available(&ModelAction::Social {
                    resident_id: 1,
                    choice,
                }));
            }
            for choice in [
                CivilizationChoice::Trade,
                CivilizationChoice::Pact,
                CivilizationChoice::Faith,
                CivilizationChoice::FoundNation,
            ] {
                std::hint::black_box(sim.model_action_is_available(&ModelAction::Civilization {
                    tribe_id: 1,
                    choice,
                }));
            }
        }
        println!(
            "GENESIS_MASK_METRIC residents={population} previews=160 ms={:.3}",
            start.elapsed().as_secs_f64() * 1000.0
        );
        assert_eq!(sim.snapshot(), before);
        // Deliberately broad guard against accidental per-preview full world stepping/cloning.
        assert!(start.elapsed() < std::time::Duration::from_secs(5));
    }
}
