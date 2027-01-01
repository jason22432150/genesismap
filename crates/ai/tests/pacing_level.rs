use genesis_ai::{
    AgentConfig, AgentId, DecisionTiming, ScheduleError, Scheduler, ThinkingMode, Ticket,
};
use genesis_core::{Nation, NationPolicy, Simulation, Territory};

fn assign(s: &mut Scheduler, actor: AgentId, alias: &str) {
    let mut config = AgentConfig::local(actor);
    config.profile = alias.into();
    s.configure_with_timing(config, DecisionTiming::LlamaCpp)
        .unwrap();
    s.set_backend_capacity(alias, alias.into(), 1);
}
fn setup() -> Scheduler {
    let mut s = Scheduler::new();
    s.set_action_filter_enabled(true);
    s
}
fn level(s: &Scheduler, w: &Simulation, ms: u64, running: &[Ticket], meeting: &[Ticket]) -> i64 {
    s.pacing_level(w, ms, |t| running.contains(&t), |t| meeting.contains(&t))
}

#[test]
fn ordinary_only_counts_exact_running_ticket_until_short_deadline_and_never_probe_or_queue() {
    let mut w = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Resident(w.residents()[0].id);
    let mut s = setup();
    assign(&mut s, actor, "ordinary");
    assert_eq!(level(&s, &w, 0, &[], &[]), 0);
    assert!(s.charge_manual_probe("ordinary", false).is_ok());
    assert_eq!(level(&s, &w, 0, &[], &[]), 0);
    s.trigger(actor).unwrap();
    assert_eq!(level(&s, &w, 0, &[], &[]), 0);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    assert_eq!(s.physical_workers(), 1);
    assert_eq!(level(&s, &w, 1_000, &[], &[]), 0);
    for ms in [1_000, 5_000] {
        assert_eq!(level(&s, &w, ms, &[req.ticket], &[]), 1);
    }
    for ms in [12_000, 15_000, 30_000] {
        assert_eq!(level(&s, &w, ms, &[req.ticket], &[]), 0);
    }
    assert_eq!(
        s.physical_workers(),
        1,
        "read-only classifier must not retire physical lease"
    );
    assert_eq!(s.total_attempts(), 2);
    assert_eq!(
        s.complete(&mut w, req.ticket, 12_000, r#"{"action":"wait"}"#),
        Err(ScheduleError::Timeout)
    );
    assert_eq!(s.physical_workers(), 0);
    assert_eq!(level(&s, &w, 12_001, &[req.ticket], &[]), 0);
}

#[test]
fn immutable_strategy_and_ordinary_classification_mixed_and_state_invalidates_strategy() {
    let mut snapshot = Simulation::civilization_demo().unwrap().snapshot();
    let tribe = &mut snapshot.tribes[0];
    tribe.economy.nation = Some(Nation {
        policy: NationPolicy::Subsistence,
        territory: Territory {
            min_x: tribe.x - 1,
            max_x: tribe.x + 1,
            min_y: tribe.y - 1,
            max_y: tribe.y + 1,
        },
    });
    let mut world = Simulation::restore(snapshot.clone()).unwrap();
    let resident = AgentId::Resident(world.residents()[0].id);
    let mut s = setup();
    assign(&mut s, AgentId::Tribe(1), "strategy");
    assign(&mut s, resident, "ordinary");
    s.set_thinking_mode(ThinkingMode::Deep);
    let reqs = s.poll_with_backend_reservations(&world, 0, &[]);
    let strategy = reqs
        .iter()
        .find(|r| r.agent == AgentId::Tribe(1))
        .unwrap()
        .ticket;
    let ordinary = reqs.iter().find(|r| r.agent == resident).unwrap().ticket;
    assert_eq!(
        level(&s, &world, 1_000, &[ordinary], &[]),
        1,
        "fixed Deep resident is not major"
    );
    for ms in [1_000, 5_000, 15_000, 30_000] {
        assert_eq!(level(&s, &world, ms, &[ordinary, strategy], &[]), 2);
    }
    s.set_thinking_mode(ThinkingMode::Fast);
    assert_eq!(
        level(&s, &world, 30_000, &[strategy], &[]),
        2,
        "live decision policy immutable"
    );
    // Remove captured strategy validity while keeping actor and world identity.
    let mut changed = snapshot;
    changed.tribes[0].economy.nation.as_mut().unwrap().policy = NationPolicy::Craft;
    changed.combat_enabled = false;
    world = Simulation::restore(changed).unwrap();
    assert_eq!(level(&s, &world, 30_000, &[strategy], &[]), 0);
    assert_eq!(s.physical_workers(), 2);
    assert_eq!(level(&s, &world, 45_000, &[strategy], &[]), 0);
}

#[test]
fn cancelled_or_dead_actor_and_actual_meeting_binding_are_not_guessed() {
    let world = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut s = setup();
    assign(&mut s, actor, "meeting");
    s.set_meeting_expected(&[actor]);
    let request = s
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(
        level(&s, &world, 1_000, &[request.ticket], &[request.ticket]),
        0,
        "unbound expected meeting"
    );
    s.bind_meeting_ticket(request.ticket).unwrap();
    assert_eq!(
        level(&s, &world, 1_000, &[request.ticket], &[]),
        0,
        "host meeting invalid"
    );
    for ms in [1_000, 5_000, 15_000, 30_000] {
        assert_eq!(
            level(&s, &world, ms, &[request.ticket], &[request.ticket]),
            2
        );
    }
    assert_eq!(
        level(&s, &world, 45_000, &[request.ticket], &[request.ticket]),
        0
    );
    s.remove(actor);
    assert_eq!(s.physical_workers(), 1);
    assert_eq!(
        level(&s, &world, 2_000, &[request.ticket], &[request.ticket]),
        0
    );
    assign(&mut s, actor, "replacement");
    assert_eq!(
        level(&s, &world, 2_001, &[request.ticket], &[request.ticket]),
        0
    );
    let mut old_snapshot = world.snapshot();
    let resident = AgentId::Resident(old_snapshot.entities[0].id);
    let dying = &mut old_snapshot.entities[0];
    dying.age_ticks = dying.species.lifespan_ticks() - 1;
    let mut dying_world = Simulation::restore(old_snapshot).unwrap();
    let mut resident_scheduler = setup();
    assign(&mut resident_scheduler, resident, "resident");
    let req = resident_scheduler
        .poll_with_backend_reservations(&dying_world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(
        level(&resident_scheduler, &dying_world, 1_000, &[req.ticket], &[]),
        1
    );
    // Real native death preserves civilization history consistency.
    dying_world.step();
    assert!(!dying_world
        .residents()
        .iter()
        .any(|r| r.id == resident.subject()));
    assert_eq!(
        level(&resident_scheduler, &dying_world, 1_001, &[req.ticket], &[]),
        0
    );
}

#[test]
fn short_tick_gate_stops_pacing_after_100_ticks_and_all_exact_targets_lost() {
    use genesis_ai::{available_proposals_for, Proposal};
    let mut original = Simulation::civilization_demo().unwrap().snapshot();
    let actor = AgentId::Resident(original.entities[0].id);
    original.combat_enabled = false;
    original.entities[0].energy = 100;
    original.entities[0].food = 0;
    let world = Simulation::restore(original.clone()).unwrap();
    let mut scheduler = setup();
    assign(&mut scheduler, actor, "short");
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert!(request
        .available_proposals()
        .unwrap()
        .iter()
        .any(|proposal| matches!(proposal, Proposal::Social { .. })));
    assert_eq!(level(&scheduler, &world, 1_000, &[request.ticket], &[]), 1);
    let mut too_late = original.clone();
    too_late.tick += 101;
    let stale = Simulation::restore(too_late).unwrap();
    // No monotonic deadline reached and every native candidate remains present.
    assert_eq!(world.tick() + 101, stale.tick());
    assert_eq!(level(&scheduler, &stale, 1_000, &[request.ticket], &[]), 0);
    assert_eq!(scheduler.physical_workers(), 1);

    let actor_tribe = original.entities[0].tribe_id;
    let distant = (original.tribes[1].x, original.tribes[1].y);
    for peer in &mut original.entities {
        if peer.id != actor.subject() && peer.tribe_id == actor_tribe {
            peer.x = distant.0;
            peer.y = distant.1;
            peer.nav = Default::default();
        }
    }
    let changed = Simulation::restore(original).unwrap();
    assert_eq!(
        available_proposals_for(&changed, actor),
        vec![Proposal::Wait]
    );
    assert_eq!(
        level(&scheduler, &changed, 1_000, &[request.ticket], &[]),
        0
    );
    assert_eq!(scheduler.physical_workers(), 1);
}

#[test]
fn report_native_pacing_cost_1000_residents_four_ordinary_flights() {
    let base = Simulation::civilization_demo().unwrap().snapshot();
    let mut snapshot = base.clone();
    while snapshot.entities.len() < 1000 {
        let mut r = base.entities[0].clone();
        r.id = snapshot.next_resident_id;
        snapshot.next_resident_id += 1;
        let person = base.civilization.as_ref().unwrap().people[&base.entities[0].id].clone();
        snapshot
            .civilization
            .as_mut()
            .unwrap()
            .people
            .insert(r.id, person);
        snapshot.entities.push(r);
    }
    let world = Simulation::restore(snapshot).unwrap();
    let mut scheduler = setup();
    for resident in world.residents().iter().take(4) {
        assign(
            &mut scheduler,
            AgentId::Resident(resident.id),
            &format!("resident-{}", resident.id),
        );
    }
    let tickets = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .into_iter()
        .map(|r| r.ticket)
        .collect::<Vec<_>>();
    assert_eq!(tickets.len(), 4);
    assert_eq!(level(&scheduler, &world, 1_000, &tickets, &[]), 1);
    let before = world.snapshot();
    let start = std::time::Instant::now();
    for _ in 0..100 {
        std::hint::black_box(level(&scheduler, &world, 1_000, &tickets, &[]));
    }
    println!(
        "GENESIS_PACING_METRIC residents=1000 flights=4 calls=100 avg_us={:.2}",
        start.elapsed().as_secs_f64() * 10_000.0
    );
    assert_eq!(world.snapshot(), before);
    assert_eq!(scheduler.physical_workers(), 4);
}
