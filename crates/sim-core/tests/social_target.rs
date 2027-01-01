use genesis_core::{Bond, Simulation, SocialChoice, StoryAction};

#[test]
fn care_cannot_redirect_to_a_new_hungrier_resident() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    let actor = snap.entities[0].id;
    let b = snap.entities[1].id;
    let c = snap.entities[2].id;
    let (x, y) = (snap.entities[0].x, snap.entities[0].y);
    for r in &mut snap.entities {
        r.hunger = 5;
        if r.id == b || r.id == c {
            r.x = x;
            r.y = y;
            r.food = 0;
            r.hunger = if r.id == b { 85 } else { 55 };
        }
    }
    let sim = Simulation::restore(snap).unwrap();
    assert_eq!(
        sim.social_expected_target(actor, SocialChoice::Care),
        Some(b)
    );
    let mut snap = sim.snapshot();
    snap.entities.iter_mut().find(|r| r.id == c).unwrap().hunger = 95;
    let mut sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    assert_eq!(
        sim.social_expected_target(actor, SocialChoice::Care),
        Some(c)
    );
    assert!(sim
        .settle_social_target(actor, SocialChoice::Care, b)
        .is_none());
    assert_eq!(sim.snapshot(), before);
    assert!(sim
        .settle_social_target(actor, SocialChoice::Care, c)
        .is_some());
    let after = sim.snapshot();
    let food =
        |s: &genesis_core::Snapshot, id| s.entities.iter().find(|r| r.id == id).unwrap().food;
    assert_eq!(food(&after, actor), food(&before, actor) - 1);
    assert_eq!(food(&after, c), food(&before, c) + 1);
    assert_eq!(food(&after, b), food(&before, b));
    assert_eq!(before.pending, after.pending);
    let last = after.civilization.as_ref().unwrap().history.last().unwrap();
    assert_eq!(
        (
            last.actor,
            last.target,
            last.action,
            last.amount,
            last.model
        ),
        (actor, c, StoryAction::Care, 1, true)
    );
    assert!(sim
        .settle_social_target(actor, SocialChoice::Care, c)
        .is_none());
    assert_eq!(sim.snapshot(), after);
}

#[test]
fn relationships_share_exact_selector_and_have_no_arbitrary_effect() {
    let mut snap = Simulation::civilization_demo().unwrap().snapshot();
    let a = snap.entities[0].id;
    let b = snap.entities[1].id;
    let c = snap.entities[2].id;
    let (x, y) = (snap.entities[0].x, snap.entities[0].y);
    for r in &mut snap.entities {
        if r.id == b || r.id == c {
            r.x = x;
            r.y = y;
        }
    }
    snap.civilization.as_mut().unwrap().bonds =
        vec![Bond { a, b, trust: 40 }, Bond { a, b: c, trust: 30 }];
    let mut sim = Simulation::restore(snap).unwrap();
    let before = sim.snapshot();
    for (choice, story) in [
        (SocialChoice::Befriend, StoryAction::Befriend),
        (SocialChoice::Court, StoryAction::Court),
        (SocialChoice::Betray, StoryAction::Betray),
    ] {
        assert_eq!(sim.social_expected_target(a, choice), Some(b));
        assert!(sim.settle_social_target(a, choice, c).is_none());
        assert_eq!(sim.snapshot(), before);
        let mut applied = Simulation::restore(before.clone()).unwrap();
        assert!(applied.settle_social_target(a, choice, b).is_some());
        let snapshot = applied.snapshot();
        let last = snapshot.civilization.unwrap().history.pop().unwrap();
        assert_eq!(
            (last.actor, last.target, last.action, last.model),
            (a, b, story, true)
        );
    }
    for choice in [SocialChoice::Guard, SocialChoice::Flee] {
        assert_eq!(sim.social_expected_target(a, choice), None);
        assert!(sim.settle_social_target(a, choice, b).is_none());
    }
    assert_eq!(sim.snapshot(), before);
}
