use genesis_ai::{
    AgentConfig, AgentId, DecisionTiming, Fallback, Proposal, PublicOutcome, ScheduleError,
    Scheduler, Ticket, MAX_GLOBAL_ATTEMPTS, MAX_IN_FLIGHT, MAX_PROFILE_ATTEMPTS,
};
use genesis_core::{
    Building, Command, EconomyEvent, EconomyRejection, EditArea, EditOperation, Event, EventKind,
    MapEdit, ModelAction, Simulation, Species, Terrain,
};

fn setup() -> Simulation {
    let mut world = Simulation::with_dimensions(57, 3, 3).unwrap();
    world
        .edit(MapEdit {
            area: EditArea::Brush {
                x: 1,
                y: 1,
                radius: 0,
            },
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
    world
        .queue(Command::FoundTribe {
            species: Species::Human,
            count: 1,
            x: 1,
            y: 1,
        })
        .unwrap();
    world.step();
    world
}
fn config(id: AgentId, profile: &str, budget: u32) -> AgentConfig {
    AgentConfig {
        id,
        profile: profile.into(),
        period_ticks: 60,
        budget,
        fallback: Fallback::LocalRules,
    }
}

#[test]
fn strict_proposals_reject_unapproved_tags_ids_types_and_payloads() {
    assert_eq!(Proposal::parse(r#"{"action":"wait"}"#), Ok(Proposal::Wait));
    for json in [
        r#"{"action":"wait","extra":true}"#,
        r#"{"action":"rest","id":1}"#,
        r#"{"action":"build","building":{"name":"settlement"}}"#,
        r#"{"action":"build","building":"settlement","tribe_id":2}"#,
        r#"{"action":"build","building":"residence"}"#,
        r#"{"action":"craft","batches":5}"#,
        r#"{"action":"craft","batches":1.0}"#,
        r#"{"action":"craft","batches":1,"batches":2}"#,
        r#"{"action":"trade"}"#,
        r#"{"action":"execute"}"#,
        r#"{"action":"wait"} trailing"#,
    ] {
        assert_eq!(
            Proposal::parse(json),
            Err(ScheduleError::InvalidProposal),
            "{json}"
        );
    }
    let huge = " ".repeat(1024) + r#"{"action":"wait"}"#;
    assert_eq!(Proposal::parse(&huge), Err(ScheduleError::InvalidProposal));
}

#[test]
fn provider_proposal_passes_through_game_economy_and_never_bypasses_cost() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    scheduler
        .configure(config(AgentId::Tribe(1), "test-provider", 6))
        .unwrap();
    let req = scheduler.poll(&world, 0).pop().unwrap();
    let json = r#"{"action":"build","building":"settlement"}"#;
    assert!(scheduler.complete(&mut world, req.ticket, 1, json).is_ok());
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Queued
    );
    let events = world.step();
    scheduler.notify_events(&world, &events);
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Rejected
    );
    assert!(events.iter().any(|event| matches!(
        event.kind,
        EventKind::Economy {
            event: EconomyEvent::Rejected {
                reason: EconomyRejection::NotEnoughStock,
                ..
            }
        }
    )));
    assert!(!world.tribes()[0].economy.settlement);
    let mut stocked = world.snapshot();
    stocked.tribes[0].economy.stock.wood = 4;
    stocked.tribes[0].economy.stock.stone = 3;
    let mut world = Simulation::restore(stocked).unwrap();
    scheduler.clear_world();
    scheduler
        .configure(config(AgentId::Tribe(1), "test-provider", 6))
        .unwrap();
    let req = scheduler.poll(&world, 300).pop().unwrap();
    scheduler
        .complete(&mut world, req.ticket, 301, json)
        .unwrap();
    let events = world.step();
    scheduler.notify_events(&world, &events);
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Executed
    );
    let before = scheduler.public_reports().len();
    scheduler.notify_events(&world, &events);
    assert_eq!(scheduler.public_reports().len(), before);
    assert!(events.iter().any(|event| matches!(
        event.kind,
        EventKind::Economy {
            event: EconomyEvent::Built {
                tribe_id: 1,
                building: Building::Settlement
            }
        }
    )));
    assert_eq!(world.tribes()[0].economy.stock.total(), 0);
}

#[test]
fn even_a_native_legacy_provider_action_cannot_create_housing_without_a_plot() {
    let mut saved = setup().snapshot();
    let economy = &mut saved.tribes[0].economy;
    economy.settlement = true;
    economy.stock.wood = 10;
    economy.stock.stone = 10;
    let original_stock = economy.stock;
    let mut world = Simulation::restore(saved).unwrap();
    world
        .queue(Command::ModelProposal {
            serial: 1,
            action: ModelAction::Build {
                tribe_id: 1,
                building: Building::Residence,
            },
        })
        .unwrap();
    assert!(world.step().iter().any(|event| matches!(
        event.kind,
        EventKind::ModelResolved {
            serial: 1,
            applied: false
        }
    )));
    let tribe = &world.tribes()[0];
    assert_eq!(tribe.economy.stock, original_stock);
    assert_eq!(tribe.economy.residence_count(), 0);
}

#[test]
fn resident_only_rest_cannot_command_tribe_and_uses_normal_action_slot() {
    let mut world = setup();
    world.step();
    let mut tired = world.snapshot();
    tired.entities[0].energy = 60;
    let mut world = Simulation::restore(tired).unwrap();
    let mut scheduler = Scheduler::new();
    let agent = AgentId::Resident(1);
    scheduler.configure(config(agent, "provider", 6)).unwrap();
    let req = scheduler.poll(&world, 0).pop().unwrap();
    assert_eq!(
        scheduler.complete(
            &mut world,
            req.ticket,
            1,
            r#"{"action":"build","building":"settlement"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
    assert!(world.snapshot().pending.is_empty());
    scheduler.trigger(agent).unwrap();
    let req = scheduler.poll(&world, 250).pop().unwrap();
    scheduler
        .complete(&mut world, req.ticket, 251, r#"{"action":"rest"}"#)
        .unwrap();
    assert!(world
        .step()
        .iter()
        .any(|event| event.kind == EventKind::Rested { id: 1 }));
    assert_eq!(world.residents()[0].energy, 88);
}

#[test]
fn retry_is_charged_and_late_duplicates_cannot_replace_retry() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let actor = AgentId::Tribe(1);
    scheduler.configure(config(actor, "provider", 2)).unwrap();
    let first = scheduler.poll(&world, 0).pop().unwrap();
    assert!(scheduler.poll(&world, 5000).is_empty());
    assert!(scheduler.poll(&world, 5249).is_empty());
    assert!(scheduler.poll(&world, 5250).is_empty());
    assert_eq!(scheduler.total_attempts(), 1);
    assert!(scheduler.public_agents()[0].waiting_for_worker);
    assert_eq!(
        scheduler.complete(&mut world, first.ticket, 5251, r#"{"action":"wait"}"#),
        Err(ScheduleError::Timeout)
    );
    let retry = scheduler.poll(&world, 5251).pop().unwrap();
    assert_eq!(retry.attempt, 2);
    assert_eq!(retry.ticket.revision, first.ticket.revision);
    assert_ne!(retry.ticket.serial, first.ticket.serial);
    assert_eq!(
        scheduler.complete(&mut world, first.ticket, 5251, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    scheduler.fail(&world, retry.ticket, 5252, true).unwrap();
    scheduler.trigger(actor).unwrap();
    assert!(scheduler.poll(&world, 6000).is_empty());
    assert_eq!(scheduler.total_attempts(), 2);
    assert_eq!(
        scheduler.public_reports().last().unwrap().reason,
        Some(ScheduleError::Budget)
    );
}

#[test]
fn stale_world_and_reset_both_block_previous_requests() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let actor = AgentId::Tribe(1);
    scheduler.configure(config(actor, "provider", 6)).unwrap();
    let req = scheduler.poll(&world, 0).pop().unwrap();
    for _ in 0..101 {
        world.step();
    }
    assert_eq!(
        scheduler.complete(&mut world, req.ticket, 1, r#"{"action":"wait"}"#),
        Err(ScheduleError::Stale)
    );
    scheduler.trigger(actor).unwrap();
    let req = scheduler.poll(&world, 400).pop().unwrap();
    scheduler.clear_world();
    scheduler.configure(config(actor, "provider", 6)).unwrap();
    assert!(scheduler.poll(&world, 401).is_empty());
    assert_eq!(scheduler.total_attempts(), 2);
    assert_eq!(
        scheduler.complete(&mut world, req.ticket, 402, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    let newer = scheduler.poll(&world, 402).pop().unwrap();
    assert_ne!(newer.ticket.serial, req.ticket.serial);
    assert_eq!(scheduler.total_attempts(), 3);
}

#[test]
fn local_mode_coalesces_explicit_event_triggers_without_provider_attempts() {
    let world = setup();
    let mut scheduler = Scheduler::new();
    let actor = AgentId::Tribe(1);
    scheduler.configure(AgentConfig::local(actor)).unwrap();
    assert!(scheduler.poll(&world, 0).is_empty());
    assert_eq!(scheduler.public_reports().len(), 1);
    let event = Event {
        tick: world.tick(),
        kind: EventKind::TribeFounded { id: 1, count: 1 },
    };
    scheduler.notify_events(&world, &[event.clone(), event]);
    assert!(scheduler.poll(&world, 249).is_empty());
    assert_eq!(scheduler.public_reports().len(), 1);
    assert!(scheduler.poll(&world, 250).is_empty());
    assert_eq!(scheduler.public_reports().len(), 2);
    assert_eq!(scheduler.total_attempts(), 0);
    assert!(scheduler
        .public_reports()
        .iter()
        .all(|report| report.outcome == PublicOutcome::LocalRules));
}

#[test]
fn disabled_provider_never_leaks_provider_name_arguments_or_invalid_body() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let mut config = config(AgentId::Tribe(1), "private-profile-name", 6);
    config.fallback = Fallback::PauseAgent;
    scheduler.configure(config).unwrap();
    let req = scheduler.poll(&world, 0).pop().unwrap();
    let invalid = r#"{"action":"wait","private":"secret-message"}"#;
    assert_eq!(
        scheduler.complete(&mut world, req.ticket, 2, invalid),
        Err(ScheduleError::InvalidProposal)
    );
    let public = serde_json::to_string(&scheduler.public_reports()).unwrap();
    for secret in [
        "private-profile-name",
        "secret-message",
        "observation",
        "building",
    ] {
        assert!(!public.contains(secret));
    }
    assert!(scheduler.public_agents()[0].paused);
}

#[test]
fn total_and_profile_request_budgets_survive_world_reset_and_reconfiguration() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let id = AgentId::Tribe(1);
    let mut now = 0;
    for (profile, cap) in [
        ("one", MAX_PROFILE_ATTEMPTS),
        ("two", MAX_PROFILE_ATTEMPTS),
        ("three", MAX_GLOBAL_ATTEMPTS - 2 * MAX_PROFILE_ATTEMPTS),
    ] {
        scheduler.clear_world();
        scheduler.configure(config(id, profile, 100)).unwrap();
        for _ in 0..cap {
            scheduler.trigger(id).unwrap();
            let req = scheduler.poll(&world, now).pop().unwrap();
            scheduler
                .complete(&mut world, req.ticket, now + 1, r#"{"action":"wait"}"#)
                .unwrap();
            now += 250;
        }
        scheduler.trigger(id).unwrap();
        assert!(scheduler.poll(&world, now).is_empty());
        assert_eq!(
            scheduler.public_reports().last().unwrap().reason,
            Some(ScheduleError::Budget)
        );
    }
    assert_eq!(scheduler.total_attempts(), MAX_GLOBAL_ATTEMPTS);
}

#[test]
fn saved_pending_receipts_do_not_collide_with_fresh_scheduler_tickets() {
    let mut world = setup();
    let actor = AgentId::Tribe(1);
    let mut old = Scheduler::new();
    old.configure(config(actor, "provider", 3)).unwrap();
    let request = old.poll(&world, 0).pop().unwrap();
    old.complete(
        &mut world,
        request.ticket,
        1,
        r#"{"action":"build","building":"settlement"}"#,
    )
    .unwrap();
    let saved = serde_json::to_string(&world.snapshot()).unwrap();
    let mut world = Simulation::restore(serde_json::from_str(&saved).unwrap()).unwrap();
    let mut new = Scheduler::new();
    new.configure(config(actor, "provider", 3)).unwrap();
    let newer = new.poll(&world, 0).pop().unwrap();
    assert!(newer.ticket.serial > request.ticket.serial);
    new.complete(&mut world, newer.ticket, 1, r#"{"action":"wait"}"#)
        .unwrap();
    let reply = world.step();
    new.notify_events(&world, &reply);
    assert_eq!(
        new.public_reports().last().unwrap().outcome,
        PublicOutcome::Wait
    );
}

#[test]
fn slow_workers_retain_global_capacity_without_charging_while_blocked() {
    use std::{sync::mpsc, thread, time::Duration};

    let mut world = setup();
    for _ in 0..5 {
        world
            .queue(Command::SpawnAt {
                species: Species::Human,
                x: 1,
                y: 1,
            })
            .unwrap();
    }
    world.step();
    let mut scheduler = Scheduler::new();
    for id in 1..=6 {
        scheduler
            .configure(config(AgentId::Resident(id), "shared-model", 6))
            .unwrap();
    }
    let first = scheduler.poll(&world, 0);
    assert_eq!(first.len(), MAX_IN_FLIGHT);
    assert_eq!(first[0].deadline_ms, 5_000);
    let (done, finished) = mpsc::channel();
    let (release, wait) = mpsc::channel();
    let late = first[0].ticket;
    let worker = thread::spawn(move || {
        // The underlying worker ignores the logical deadline. The handshake is
        // deliberately explicit; none of these checks depend on OS sleep length.
        wait.recv_timeout(Duration::from_secs(3)).unwrap();
        done.send(late).unwrap();
    });
    assert!(scheduler.poll(&world, 5_000).is_empty());
    assert!(scheduler.poll(&world, 6_000).is_empty());
    for request in &first {
        scheduler.trigger(request.agent).unwrap();
    }
    assert!(scheduler.poll(&world, 6_500).is_empty());
    assert_eq!(scheduler.total_attempts(), MAX_IN_FLIGHT as u32);
    assert_eq!(
        scheduler
            .public_agents()
            .iter()
            .filter(|agent| agent.waiting_for_worker)
            .count(),
        MAX_IN_FLIGHT
    );
    assert!(finished.try_recv().is_err());
    // A fabricated or duplicate completion cannot release another actor's flight.
    assert_eq!(
        scheduler.fail(
            &world,
            Ticket {
                revision: late.revision + 1,
                ..late
            },
            6_500,
            true
        ),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(scheduler.poll(&world, 6_500).is_empty());
    release.send(()).unwrap();
    let ticket = finished.recv_timeout(Duration::from_secs(3)).unwrap();
    worker.join().unwrap();
    assert_eq!(
        scheduler.complete(&mut world, ticket, 6_501, r#"{"action":"rest"}"#),
        Err(ScheduleError::Timeout)
    );
    assert!(world.snapshot().pending.is_empty());
    // The other ready actor gets this global slot first via round-robin. Its
    // eventual acknowledgement can then make room for the timed-out retry.
    let next = scheduler.poll(&world, 6_501);
    assert_eq!(next.len(), 1);
    assert!(!first.iter().any(|job| job.agent == next[0].agent));
    assert!(scheduler.poll(&world, 7_000).is_empty());
    assert_eq!(scheduler.total_attempts(), MAX_IN_FLIGHT as u32 + 1);
}

#[test]
fn scoped_timing_has_hard_limits_for_attempts_and_whole_decision() {
    let world = setup();
    let actor = AgentId::Tribe(1);
    let mut scheduler = Scheduler::new();
    scheduler
        .configure_with_timing(config(actor, "slow-model", 4), DecisionTiming::LlamaCpp)
        .unwrap();
    let first = scheduler.poll(&world, 100).pop().unwrap();
    assert_eq!(first.deadline_ms, 12_100);
    assert!(scheduler.poll(&world, 12_099).is_empty());
    assert!(!scheduler.public_agents()[0].waiting_for_worker);
    assert!(scheduler.poll(&world, 12_100).is_empty());
    assert!(scheduler.public_agents()[0].waiting_for_worker);
    assert!(scheduler.poll(&world, 24_000).is_empty());
    assert_eq!(
        scheduler.fail_timeout(&world, first.ticket, 24_000),
        Err(ScheduleError::Timeout)
    );
    let retry = scheduler.poll(&world, 24_000).pop().unwrap();
    assert_eq!(retry.attempt, 2);
    assert_eq!(
        retry.deadline_ms, 27_100,
        "retry stays within the original decision"
    );
    assert!(scheduler.poll(&world, 27_100).is_empty());
    let report = scheduler.public_reports().pop().unwrap();
    assert_eq!(report.reason, Some(ScheduleError::Timeout));
    assert_eq!(report.outcome, PublicOutcome::Fallback);
    assert_eq!(scheduler.total_attempts(), 2);
    assert_eq!(
        scheduler.fail(&world, retry.ticket, 28_000, false),
        Err(ScheduleError::Timeout)
    );
}

#[test]
fn slow_original_worker_does_not_delay_logical_pause_or_offline_rules() {
    let world = setup();
    let actor = AgentId::Tribe(1);
    let mut scheduler = Scheduler::new();
    let mut settings = config(actor, "model", 4);
    settings.fallback = Fallback::PauseAgent;
    scheduler.configure(settings).unwrap();
    let first = scheduler.poll(&world, 0).pop().unwrap();
    assert!(scheduler.poll(&world, 5_000).is_empty());
    assert!(scheduler.poll(&world, 15_000).is_empty());
    assert!(scheduler.public_agents()[0].paused);
    assert!(scheduler.public_agents()[0].waiting_for_worker);
    assert_eq!(
        scheduler.public_reports()[0].reason,
        Some(ScheduleError::Timeout)
    );
    assert_eq!(scheduler.trigger(actor), Err(ScheduleError::Paused));
    scheduler.configure(AgentConfig::local(actor)).unwrap();
    assert!(scheduler.poll(&world, 15_001).is_empty());
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::LocalRules
    );
    assert!(scheduler.public_agents()[0].waiting_for_worker);
    assert_eq!(
        scheduler.fail(&world, first.ticket, 15_002, false),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(!scheduler.public_agents()[0].in_flight);
    assert_eq!(scheduler.total_attempts(), 1);
}

#[test]
fn reassignment_waits_for_exact_old_acknowledgement_and_transport_timeout_retries() {
    let mut world = setup();
    let actor = AgentId::Tribe(1);
    let mut scheduler = Scheduler::new();
    scheduler.configure(config(actor, "before", 5)).unwrap();
    let old = scheduler.poll(&world, 0).pop().unwrap();
    scheduler.configure(config(actor, "after", 5)).unwrap();
    assert!(scheduler.poll(&world, 1).is_empty());
    assert_eq!(
        scheduler.complete(&mut world, old.ticket, 2, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    let current = scheduler.poll(&world, 2).pop().unwrap();
    assert_eq!(current.profile, "after");
    assert_eq!(current.attempt, 1);
    assert_eq!(
        scheduler.fail_timeout(&world, current.ticket, 4),
        Err(ScheduleError::Timeout)
    );
    assert!(scheduler.poll(&world, 253).is_empty());
    let retry = scheduler.poll(&world, 254).pop().unwrap();
    assert_eq!(retry.attempt, 2);
    assert_eq!(
        scheduler.fail_timeout(&world, retry.ticket, 255),
        Err(ScheduleError::Timeout)
    );
    assert_eq!(
        scheduler.public_reports().last().unwrap().reason,
        Some(ScheduleError::Timeout)
    );
    assert!(!scheduler.public_agents()[0].in_flight);
    assert_eq!(scheduler.total_attempts(), 3);
}

#[test]
fn completion_at_deadline_is_rejected_even_without_poll_and_still_releases_flight() {
    let mut world = setup();
    let actor = AgentId::Tribe(1);
    let mut scheduler = Scheduler::new();
    scheduler.configure(config(actor, "model", 4)).unwrap();
    let first = scheduler.poll(&world, 70).pop().unwrap();
    assert_eq!(
        scheduler.complete(
            &mut world,
            first.ticket,
            first.deadline_ms,
            r#"{"action":"build","building":"settlement"}"#
        ),
        Err(ScheduleError::Timeout)
    );
    assert!(world.snapshot().pending.is_empty());
    assert!(!scheduler.public_agents()[0].in_flight);
    let retry = scheduler
        .poll(&world, first.deadline_ms + 250)
        .pop()
        .unwrap();
    scheduler
        .complete(
            &mut world,
            retry.ticket,
            retry.deadline_ms - 1,
            r#"{"action":"wait"}"#,
        )
        .unwrap();
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Wait
    );
}

#[test]
fn live_indicator_requires_an_exact_running_and_unexpired_nonlocal_worker() {
    let mut world = setup();
    let actor = AgentId::Resident(1);
    let mut scheduler = Scheduler::new();
    scheduler.configure(config(actor, "provider", 8)).unwrap();
    scheduler.trigger(actor).unwrap();
    let queued = scheduler.public_agents_at(0)[0];
    assert!(queued.pending && !queued.thinking && !queued.in_flight);
    let current = scheduler.poll(&world, 0).pop().unwrap();

    assert!(scheduler.public_agents_at(1)[0].thinking);
    assert!(
        scheduler.public_agents_with_active_workers(1, |ticket| ticket == current.ticket)[0]
            .thinking
    );
    let finished = scheduler.public_agents_with_active_workers(1, |_| false)[0];
    assert!(!finished.thinking && finished.in_flight);
    assert!(!scheduler.public_agents_at(current.deadline_ms)[0].thinking);
    // UI read-only projection does not retire the ticket, progress time,
    // or advance the attempt counter while the game's world is paused.
    assert!(scheduler.public_agents()[0].thinking);
    assert!(scheduler.public_reports().is_empty());
    assert_eq!(scheduler.total_attempts(), 1);

    assert!(scheduler.poll(&world, current.deadline_ms).is_empty());
    let awaiting_physical_return = scheduler.public_agents_at(current.deadline_ms)[0];
    assert!(
        awaiting_physical_return.pending
            && awaiting_physical_return.waiting_for_worker
            && !awaiting_physical_return.thinking
    );
    scheduler.configure(AgentConfig::local(actor)).unwrap();
    let offline = scheduler.public_agents_at(current.deadline_ms + 1)[0];
    assert!(offline.in_flight && !offline.thinking && !offline.external);
    assert_eq!(
        scheduler.complete(
            &mut world,
            current.ticket,
            current.deadline_ms + 1,
            r#"{"action":"rest"}"#,
        ),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(scheduler.poll(&world, 20_000).is_empty());
    let report = scheduler.public_reports().pop().unwrap();
    assert_eq!(report.outcome, PublicOutcome::LocalRules);
    assert!(report.action.is_none() && report.decision_id.is_none());
}

#[test]
fn queued_and_native_resolution_share_the_same_valid_action_and_original_assignment() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let actor = AgentId::Tribe(1);
    scheduler.configure(config(actor, "before", 8)).unwrap();
    let assignment = scheduler.public_agents()[0].assignment_id;
    let request = scheduler.poll(&world, 0).pop().unwrap();
    scheduler
        .complete(
            &mut world,
            request.ticket,
            1,
            r#"{"action":"build","building":"warehouse"}"#,
        )
        .unwrap();

    let queued = scheduler.public_reports()[0];
    assert_eq!(queued.outcome, PublicOutcome::Queued);
    assert_eq!(queued.assignment_id, assignment);
    let serialized = serde_json::to_value(queued).unwrap();
    assert_eq!(serialized["decision_id"], request.ticket.serial.to_string());
    assert_eq!(
        serialized["action"],
        serde_json::json!({"kind": "build", "building": "warehouse"})
    );
    let actor_state = scheduler.public_agents()[0];
    assert!(actor_state.pending && !actor_state.thinking && !actor_state.in_flight);

    scheduler.configure(config(actor, "after", 8)).unwrap();
    let new_assignment = scheduler.public_agents()[0].assignment_id;
    assert_ne!(new_assignment, assignment);
    let results = world.step();
    scheduler.notify_events(&world, &results);
    let rejected = scheduler.public_reports()[1];
    assert_eq!(rejected.outcome, PublicOutcome::Rejected);
    assert_eq!(rejected.action, queued.action);
    assert_eq!(rejected.decision_id, queued.decision_id);
    assert_eq!(rejected.assignment_id, assignment);
    assert_ne!(rejected.assignment_id, new_assignment);
    scheduler.notify_events(&world, &results);
    assert_eq!(scheduler.public_reports().len(), 2);
    assert_eq!(scheduler.public_agents()[0].assignment_id, new_assignment);

    let newer = scheduler.poll(&world, 500).pop().unwrap();
    scheduler
        .complete(&mut world, newer.ticket, 501, r#"{"action":"wait"}"#)
        .unwrap();
    let wait = scheduler.public_reports()[2];
    assert_eq!(wait.outcome, PublicOutcome::Wait);
    assert_eq!(wait.assignment_id, new_assignment);
    assert_ne!(wait.decision_id, queued.decision_id);
    let wire = serde_json::to_value(wait).unwrap();
    assert_eq!(wire["action"], serde_json::json!({"kind": "wait"}));
    assert!(wire["assignment_id"].is_string());
}

#[test]
fn safe_action_fields_are_disjoint_and_only_native_success_marks_execution() {
    for (actor, proposal, expected) in [
        (
            AgentId::Resident(1),
            r#"{"action":"rest"}"#,
            serde_json::json!({"kind":"rest"}),
        ),
        (
            AgentId::Tribe(1),
            r#"{"action":"craft","batches":4}"#,
            serde_json::json!({"kind":"craft","batches":4}),
        ),
        (
            AgentId::Tribe(1),
            r#"{"action":"set_policy","policy":"craft"}"#,
            serde_json::json!({"kind":"set_policy","policy":"craft"}),
        ),
    ] {
        let mut world = setup();
        if matches!(actor, AgentId::Resident(_)) {
            world.step();
            let mut tired = world.snapshot();
            tired.entities[0].energy = 60;
            world = Simulation::restore(tired).unwrap();
        }
        let mut scheduler = Scheduler::new();
        scheduler.configure(config(actor, "profile", 7)).unwrap();
        let next = scheduler.poll(&world, 0).pop().unwrap();
        scheduler
            .complete(&mut world, next.ticket, 1, proposal)
            .unwrap();
        let queued = scheduler.public_reports()[0];
        assert_eq!(queued.outcome, PublicOutcome::Queued);
        assert_eq!(serde_json::to_value(queued).unwrap()["action"], expected);
        let events = world.step();
        scheduler.notify_events(&world, &events);
        let receipt = scheduler.public_reports()[1];
        assert_eq!(receipt.action, queued.action);
        assert_eq!(receipt.decision_id, queued.decision_id);
        assert_eq!(
            receipt.outcome,
            match actor {
                AgentId::Resident(_) => PublicOutcome::Executed,
                AgentId::Tribe(_) => PublicOutcome::Rejected,
            }
        );
    }
}

#[test]
fn untrusted_failed_timed_out_or_stale_models_have_no_displayable_action() {
    let actor = AgentId::Resident(1);
    for (proposal, expected) in [
        (
            r#"{"action":"rest","reasoning":"secret prose"}"#,
            ScheduleError::InvalidProposal,
        ),
        (r#"{"action":"rest""#, ScheduleError::InvalidProposal),
        (
            r#"{"action":"craft","batches":1}"#,
            ScheduleError::Unauthorized,
        ),
        (r#"{"action":"wait"}"#, ScheduleError::Stale),
        (r#"{"action":"wait"}"#, ScheduleError::Timeout),
        ("", ScheduleError::ProviderFailure),
    ] {
        let mut world = setup();
        let mut scheduler = Scheduler::new();
        let mut settings = config(actor, "provider", 7);
        settings.fallback = Fallback::PauseAgent;
        scheduler.configure(settings).unwrap();
        let next = scheduler.poll(&world, 0).pop().unwrap();
        match expected {
            ScheduleError::ProviderFailure => {
                // Transport rejects the response before proposal parsing.
                scheduler.fail(&world, next.ticket, 1, false).unwrap();
            }
            ScheduleError::Timeout => {
                assert_eq!(
                    scheduler.complete(&mut world, next.ticket, 15_001, proposal),
                    Err(expected)
                );
            }
            _ => {
                if expected == ScheduleError::Stale {
                    for _ in 0..101 {
                        world.step();
                    }
                }
                assert_eq!(
                    scheduler.complete(&mut world, next.ticket, 1, proposal),
                    Err(expected)
                );
            }
        }
        let report = scheduler.public_reports()[0];
        assert_eq!(report.reason, Some(expected));
        assert!(report.action.is_none() && report.decision_id.is_none());
        assert_eq!(report.outcome, PublicOutcome::Paused);
        let json = serde_json::to_value(report).unwrap();
        assert!(json.get("action").is_none() && json.get("decision_id").is_none());
        assert!(!json.to_string().contains("secret prose"));
        assert!(world.snapshot().pending.is_empty());
        assert!(!scheduler.public_agents()[0].thinking);
    }
}

#[test]
fn council_votes_are_scope_and_season_bound_even_when_the_settlement_keeps_working() {
    let mut world = Simulation::valley_demo().unwrap();
    let mut sched = Scheduler::new();
    let actor = AgentId::Tribe(1);
    sched.configure(config(actor, "fixture", 4)).unwrap();
    let first = sched.poll(&world, 0).pop().unwrap();
    for _ in 0..12 {
        world.step();
    }
    assert_eq!(
        sched.complete(
            &mut world,
            first.ticket,
            100,
            r#"{"action":"granary","choice":"keep"}"#
        ),
        Ok(())
    );
    let events = world.step();
    sched.notify_events(&world, &events);
    sched.trigger(actor).unwrap();
    let old = sched.poll(&world, 1000).pop().unwrap();
    while world.tick() < 60 {
        world.step();
    }
    assert_eq!(
        sched.complete(
            &mut world,
            old.ticket,
            1200,
            r#"{"action":"granary","choice":"share"}"#
        ),
        Err(ScheduleError::Stale)
    );
    assert_eq!(world.valley().unwrap().history[0].gift, 0);
    assert!(Proposal::parse(r#"{"action":"granary","choice":"share","target":2}"#).is_err());
    let mut ordinary = setup();
    let mut sched = Scheduler::new();
    sched.configure(config(actor, "fixture", 2)).unwrap();
    let req = sched.poll(&ordinary, 0).pop().unwrap();
    assert_eq!(
        sched.complete(
            &mut ordinary,
            req.ticket,
            1,
            r#"{"action":"granary","choice":"share"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
}

#[test]
fn civilization_schema_is_strict_and_scope_gated() {
    for choice in ["befriend", "betray", "court", "care"] {
        assert!(Proposal::parse(&format!(r#"{{"action":"social","choice":"{choice}"}}"#)).is_ok());
    }
    for choice in ["trade", "pact", "betray", "peace", "faith", "found_nation"] {
        assert!(Proposal::parse(&format!(
            r#"{{"action":"civilization","choice":"{choice}"}}"#
        ))
        .is_ok());
    }
    for json in [
        r#"{"action":"social","choice":"care","target":2}"#,
        r#"{"action":"civilization","choice":"faith","text":"anything"}"#,
        r#"{"action":"social","choice":"execute"}"#,
    ] {
        assert_eq!(Proposal::parse(json), Err(ScheduleError::InvalidProposal));
    }
    let mut ordinary = setup();
    for (actor, json) in [
        (
            AgentId::Resident(1),
            r#"{"action":"social","choice":"care"}"#,
        ),
        (
            AgentId::Tribe(1),
            r#"{"action":"civilization","choice":"trade"}"#,
        ),
    ] {
        let mut scheduler = Scheduler::new();
        scheduler.configure(config(actor, "fixture", 3)).unwrap();
        let req = scheduler.poll(&ordinary, 0).pop().unwrap();
        assert_eq!(
            scheduler.complete(&mut ordinary, req.ticket, 1, json),
            Err(ScheduleError::Unauthorized)
        );
    }
}

#[test]
fn living_history_votes_remain_scoped_and_usable_as_the_world_moves() {
    let mut world = Simulation::civilization_demo().unwrap();
    let resident = world.residents().first().unwrap().id;
    let mut scheduler = Scheduler::new();
    scheduler
        .configure(config(AgentId::Resident(resident), "fixture", 3))
        .unwrap();
    let request = scheduler.poll(&world, 0).pop().unwrap();
    let snapshot = serde_json::to_value(&request.observation).unwrap();
    assert!(snapshot["civilization"]["person"].is_object());
    assert!(snapshot["civilization"]["nearby_people"].is_array());
    for _ in 0..3 {
        world.step();
    }
    assert_eq!(
        scheduler.complete(
            &mut world,
            request.ticket,
            300,
            r#"{"action":"social","choice":"befriend"}"#
        ),
        Ok(())
    );
    let events = world.step();
    scheduler.notify_events(&world, &events);
    assert!(matches!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Executed | PublicOutcome::Rejected
    ));
    let mut scheduler = Scheduler::new();
    scheduler
        .configure(config(AgentId::Tribe(1), "fixture", 3))
        .unwrap();
    let request = scheduler.poll(&world, 0).pop().unwrap();
    let snapshot = serde_json::to_value(&request.observation).unwrap();
    assert!(snapshot["civilization"]["culture"].is_object());
    assert!(snapshot["civilization"]["neighbours"].is_array());
    assert_eq!(
        scheduler.complete(
            &mut world,
            request.ticket,
            2,
            r#"{"action":"social","choice":"care"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
}

#[test]
fn combat_intents_remain_closed_and_scenario_and_actor_bound() {
    for choice in ["guard", "flee"] {
        assert!(Proposal::parse(&format!(r#"{{"action":"social","choice":"{choice}"}}"#)).is_ok());
    }
    for choice in ["declare_war", "defend", "withdraw"] {
        assert!(Proposal::parse(&format!(
            r#"{{"action":"civilization","choice":"{choice}"}}"#
        ))
        .is_ok());
    }
    for json in [
        r#"{"action":"social","choice":"guard","target":3}"#,
        r#"{"action":"civilization","choice":"declare_war","target":2}"#,
        r#"{"action":"civilization","choice":"withdraw","amount":9}"#,
    ] {
        assert_eq!(Proposal::parse(json), Err(ScheduleError::InvalidProposal));
    }
    let mut ordinary = setup();
    let mut scheduler = Scheduler::new();
    scheduler
        .configure(config(AgentId::Resident(1), "fixture", 3))
        .unwrap();
    let request = scheduler.poll(&ordinary, 0).pop().unwrap();
    let snapshot = serde_json::to_value(&request.observation).unwrap();
    assert!(snapshot.get("civilization").is_none());
    assert_eq!(
        scheduler.complete(
            &mut ordinary,
            request.ticket,
            1,
            r#"{"action":"social","choice":"guard"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
    let mut world = Simulation::civilization_demo().unwrap();
    let first = world.residents().first().unwrap().id;
    for (actor, wire) in [
        (
            AgentId::Resident(first),
            r#"{"action":"civilization","choice":"declare_war"}"#,
        ),
        (AgentId::Tribe(1), r#"{"action":"social","choice":"guard"}"#),
    ] {
        let mut scheduler = Scheduler::new();
        scheduler.configure(config(actor, "fixture", 3)).unwrap();
        let request = scheduler.poll(&world, 0).pop().unwrap();
        let snapshot = serde_json::to_value(&request.observation).unwrap();
        let battle = &snapshot["civilization"]["battle"];
        assert!(battle["enabled"].is_boolean());
        assert!(battle["recent_events"].is_array());
        match actor {
            AgentId::Resident(_) => {
                assert!(battle["duty"].is_string());
                assert!(battle["nearby_hostiles"].is_number());
            }
            AgentId::Tribe(_) => {
                assert!(battle["hostile_tribes"].is_array());
                assert!(battle["own_guards"].is_number());
            }
        }
        assert_eq!(
            scheduler.complete(&mut world, request.ticket, 1, wire),
            Err(ScheduleError::Unauthorized)
        );
    }
}

#[test]
fn explicit_local_unlimited_does_not_consume_or_reset_finite_budgets() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let id = AgentId::Tribe(1);
    let mut now = 0;
    // Spend the original finite process cap before starting self-hosted AI.
    for (alias, count) in [("one", 40), ("two", 40), ("three", 20)] {
        scheduler.clear_world();
        scheduler.configure(config(id, alias, 100)).unwrap();
        for _ in 0..count {
            scheduler.trigger(id).unwrap();
            let request = scheduler.poll(&world, now).pop().unwrap();
            scheduler
                .complete(&mut world, request.ticket, now + 1, r#"{"action":"wait"}"#)
                .unwrap();
            now += 250;
        }
    }
    scheduler
        .configure_with_policy(config(id, "selfhosted", 1), DecisionTiming::LlamaCpp, true)
        .unwrap();
    for _ in 0..105 {
        scheduler.trigger(id).unwrap();
        let request = scheduler.poll(&world, now).pop().unwrap();
        scheduler
            .complete(&mut world, request.ticket, now + 1, r#"{"action":"wait"}"#)
            .unwrap();
        now += 250;
    }
    let public = scheduler.public_agents()[0];
    assert!(public.unlimited);
    assert_eq!(public.used_attempts, 125);
    assert_eq!(public.limited_attempts, 20);
    assert_eq!(scheduler.total_attempts(), 100);
    assert_eq!(scheduler.profile_attempts("selfhosted"), 0);
    scheduler.configure(config(id, "selfhosted", 100)).unwrap();
    scheduler.trigger(id).unwrap();
    assert!(scheduler.poll(&world, now).is_empty());
    assert_eq!(
        scheduler.public_agents()[0].pause_reason,
        Some("session_budget")
    );
}

#[test]
fn local_unlimited_preserves_finite_counts_across_mode_switch_and_retry_limits() {
    let mut world = setup();
    let mut scheduler = Scheduler::new();
    let id = AgentId::Tribe(1);
    let mut now = 0;
    // Finite alias/agent budgets are not replenished by enabling exemption.
    scheduler.configure(config(id, "same", 2)).unwrap();
    for _ in 0..2 {
        scheduler.trigger(id).unwrap();
        let req = scheduler.poll(&world, now).pop().unwrap();
        scheduler
            .complete(&mut world, req.ticket, now + 1, r#"{"action":"wait"}"#)
            .unwrap();
        now += 250;
    }
    scheduler.trigger(id).unwrap();
    assert!(scheduler.poll(&world, now).is_empty());
    assert_eq!(
        scheduler.public_agents()[0].pause_reason,
        Some("agent_budget")
    );
    scheduler
        .configure_with_policy(config(id, "same", 1), DecisionTiming::LlamaCpp, true)
        .unwrap();
    scheduler.trigger(id).unwrap();
    let one = scheduler.poll(&world, now).pop().unwrap();
    assert_eq!(one.deadline_ms, now + 12000);
    assert!(scheduler.poll(&world, now + 1).is_empty());
    scheduler.fail(&world, one.ticket, now + 1, true).unwrap();
    let two = scheduler.poll(&world, now + 251).pop().unwrap();
    assert_eq!(two.attempt, 2);
    scheduler.fail(&world, two.ticket, now + 252, true).unwrap();
    assert_eq!(
        scheduler.public_reports().last().unwrap().outcome,
        PublicOutcome::Fallback
    );
    assert_eq!(scheduler.total_attempts(), 2);
    assert_eq!(scheduler.profile_attempts("same"), 2);
    scheduler.configure(config(id, "same", 2)).unwrap();
    scheduler.trigger(id).unwrap();
    assert!(scheduler.poll(&world, now + 1000).is_empty());
    assert_eq!(
        scheduler.public_agents()[0].pause_reason,
        Some("agent_budget")
    );
}

#[test]
fn valley_dispatches_only_the_effective_donor() {
    let mut world = Simulation::valley_demo().unwrap();
    let mut sched = Scheduler::new();
    let a = AgentId::Tribe(1);
    let b = AgentId::Tribe(2);
    for actor in [a, b] {
        let mut cfg = config(actor, "fixture", 10);
        cfg.period_ticks = 10;
        sched.configure(cfg).unwrap();
    }
    let first = sched.poll(&world, 0);
    assert_eq!(first.len(), 1);
    assert_eq!(first[0].agent, a);
    let observed = serde_json::to_value(&first[0].observation).unwrap();
    assert_eq!(observed["valley"]["forecast"]["donor"], 1);
    assert_eq!(observed["valley"]["forecast"]["gift_if_share"], 6);
    assert!(observed["valley"]["goal"].is_string());
    sched
        .complete(
            &mut world,
            first[0].ticket,
            1,
            r#"{"action":"granary","choice":"keep"}"#,
        )
        .unwrap();
    let events = world.step();
    sched.notify_events(&world, &events);
    assert!(sched
        .public_reports()
        .iter()
        .any(|r| r.outcome == PublicOutcome::PledgeRecorded));
    let resident_id = world
        .residents()
        .iter()
        .find(|r| r.tribe_id == Some(1))
        .unwrap()
        .id;
    sched.notify_events(
        &world,
        &[Event {
            tick: world.tick(),
            kind: EventKind::Born {
                id: resident_id,
                parent: 1,
                other_parent: 2,
            },
        }],
    );
    assert!(
        sched.poll(&world, 300).is_empty(),
        "lifecycle triggers must not duplicate a council request"
    );
    while world.tick() < 60 {
        assert!(sched.poll(&world, 301 + world.tick()).is_empty());
        world.step();
    }
    assert_eq!(sched.total_attempts(), 1);
    let second = sched.poll(&world, 2000);
    assert_eq!(second.len(), 1);
    assert_eq!(second[0].agent, b);
}

#[test]
fn valley_wait_does_not_revoke_an_existing_pledge() {
    let mut world = Simulation::valley_demo().unwrap();
    let mut sched = Scheduler::new();
    let actor = AgentId::Tribe(1);
    sched.configure(config(actor, "fixture", 4)).unwrap();
    let first = sched.poll(&world, 0).pop().unwrap();
    sched
        .complete(
            &mut world,
            first.ticket,
            1,
            r#"{"action":"granary","choice":"keep"}"#,
        )
        .unwrap();
    let events = world.step();
    sched.notify_events(&world, &events);
    sched.trigger(actor).unwrap();
    let second = sched.poll(&world, 300).pop().unwrap();
    let observed = serde_json::to_value(&second.observation).unwrap();
    assert_eq!(observed["valley"]["recorded_pledge"]["choice"], "keep");
    sched
        .complete(&mut world, second.ticket, 301, r#"{"action":"wait"}"#)
        .unwrap();
    while world.tick() < 60 {
        world.step();
    }
    let settled = world.valley().unwrap().history.last().unwrap();
    assert_eq!(settled.choice, genesis_core::GranaryChoice::Keep);
    assert!(settled.model);
    assert_eq!(settled.gift, 0);
    assert_eq!(
        sched.public_reports().last().unwrap().outcome,
        PublicOutcome::Wait
    );
}

#[test]
fn external_learning_reservation_never_expands_physical_gameplay_slots() {
    let world = Simulation::valley_demo().unwrap();
    let mut scheduler = Scheduler::new();
    for r in world.residents().iter().take(4) {
        scheduler
            .configure(config(AgentId::Resident(r.id), "fixture", 8))
            .unwrap();
    }
    let requests = scheduler.poll_with_reserved_workers(&world, 0, 1);
    assert_eq!(requests.len(), 3);
    assert!(scheduler
        .poll_with_reserved_workers(&world, 1, 1)
        .is_empty());
    assert_eq!(scheduler.total_attempts(), 3);
}

#[test]
fn valley_receiver_dispatches_only_a_genuine_crisis_and_cannot_send_a_pledge() {
    let mut snap = Simulation::valley_demo().unwrap().snapshot();
    for r in &mut snap.entities {
        if r.tribe_id == Some(2) {
            r.food = 0;
            r.hunger = 85;
        }
    }
    snap.tribes[0].economy.stock.food = 20;
    snap.tribes[1].economy.stock.food = 0;
    let mut world = Simulation::restore(snap).unwrap();
    let mut sched = Scheduler::new();
    let receiver = AgentId::Tribe(2);
    sched.configure(config(receiver, "fixture", 4)).unwrap();
    let request = sched.poll(&world, 0).pop().expect("eligible receiver");
    let input = serde_json::to_value(&request.observation).unwrap();
    assert_eq!(input["valley"]["crisis"]["eligible"], true);
    assert_eq!(input["valley"]["crisis"]["actor"], 2);
    assert_eq!(
        sched.complete(
            &mut world,
            request.ticket,
            1,
            r#"{"action":"granary","choice":"share"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
    assert!(sched.poll(&world, 300).is_empty());
}

#[test]
fn crisis_wait_records_abstention_and_late_response_cannot_cross_seasons() {
    let mut snap = Simulation::valley_demo().unwrap().snapshot();
    for r in &mut snap.entities {
        if r.tribe_id == Some(2) {
            r.food = 0;
            r.hunger = 85;
        }
    }
    snap.tribes[0].economy.stock.food = 20;
    snap.tribes[1].economy.stock.food = 0;
    let mut world = Simulation::restore(snap.clone()).unwrap();
    let mut sched = Scheduler::new();
    sched
        .configure(config(AgentId::Tribe(2), "fixture", 4))
        .unwrap();
    let request = sched.poll(&world, 0).pop().unwrap();
    sched
        .complete(&mut world, request.ticket, 1, r#"{"action":"wait"}"#)
        .unwrap();
    let events = world.step();
    sched.notify_events(&world, &events);
    assert_eq!(
        world.valley().unwrap().crisis_mandate.unwrap().choice,
        genesis_core::CrisisChoice::Abstain
    );
    assert_eq!(
        sched.public_reports().last().unwrap().outcome,
        PublicOutcome::CrisisRecorded
    );
    assert!(sched.poll(&world, 300).is_empty());
    snap.tick = 59;
    let mut world = Simulation::restore(snap).unwrap();
    let mut sched = Scheduler::new();
    sched
        .configure(config(AgentId::Tribe(2), "fixture", 4))
        .unwrap();
    let request = sched.poll(&world, 0).pop().unwrap();
    world.step_with_crisis_control([true; 2]);
    assert_eq!(
        sched.complete(
            &mut world,
            request.ticket,
            1,
            r#"{"action":"crisis","choice":"raid"}"#
        ),
        Err(ScheduleError::Stale)
    );
    assert!(world.valley().unwrap().crisis_mandate.is_none());
    assert!(world.valley().unwrap().crisis_history.is_empty());
}

#[test]
fn civilization_resource_dispute_requires_observed_native_eligibility_and_closed_scope() {
    let mut world = Simulation::civilization_demo().unwrap();
    let mut sched = Scheduler::new();
    sched
        .configure(config(AgentId::Tribe(1), "fixture", 4))
        .unwrap();
    let q = sched.poll(&world, 0).pop().unwrap();
    assert_eq!(
        sched.complete(
            &mut world,
            q.ticket,
            1,
            r#"{"action":"civilization","choice":"food_dispute"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
    let mut snap = world.snapshot();
    snap.tribes[0].economy.stock.food = 0;
    snap.tribes[1].economy.stock.food = 25;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
    }
    let mut world = Simulation::restore(snap).unwrap();
    let mut sched = Scheduler::new();
    sched
        .configure(config(AgentId::Tribe(1), "fixture", 4))
        .unwrap();
    let q = sched.poll(&world, 0).pop().unwrap();
    let input = serde_json::to_value(&q.observation).unwrap();
    assert_eq!(input["food_dispute"]["eligible"], true);
    assert_eq!(input["food_dispute"]["target"], 2);
    assert_eq!(
        sched.complete(
            &mut world,
            q.ticket,
            1,
            r#"{"action":"civilization","choice":"food_dispute"}"#
        ),
        Ok(())
    );
    assert_eq!(
        world.relation_status(1, 2),
        genesis_core::RelationStatus::Neutral
    );
    let events = sched.take_immediate_events();
    assert!(events.iter().any(|event| matches!(event.kind,genesis_core::EventKind::DiplomaticIntentOpened{action,..} if action.actor==1 && action.target==2)));
    assert_eq!(
        sched.public_reports().last().unwrap().outcome,
        PublicOutcome::DiplomacyProposed
    );
}

#[test]
fn wildlife_observation_is_optional_local_and_never_a_model_action() {
    let world = setup();
    let mut scheduler = Scheduler::new();
    scheduler
        .configure(config(AgentId::Tribe(1), "fixture", 6))
        .unwrap();
    let req = scheduler.poll(&world, 0).pop().unwrap();
    assert!(serde_json::to_value(req.observation)
        .unwrap()
        .get("wildlife")
        .is_none());

    let mut world = Simulation::with_ecology(27, 64, 64).unwrap();
    for (terrain, y0, y1) in [(Terrain::Grassland, 0, 63), (Terrain::River, 30, 34)] {
        world
            .edit(MapEdit {
                area: EditArea::Rectangle(genesis_core::Rect {
                    x0: 0,
                    y0,
                    x1: 63,
                    y1,
                }),
                operation: EditOperation::SetTerrain(terrain),
            })
            .unwrap();
    }
    for _ in 0..1000 {
        world.step();
    }
    world
        .queue(Command::FoundTribe {
            species: Species::Human,
            count: 1,
            x: 4,
            y: 4,
        })
        .unwrap();
    world.step();
    let fish_x = world
        .wildlife()
        .unwrap()
        .animals
        .iter()
        .find(|a| a.species == genesis_core::AnimalSpecies::Fish)
        .unwrap()
        .x;
    world
        .queue(Command::SpawnAt {
            species: Species::Human,
            x: fish_x,
            y: 29,
        })
        .unwrap();
    world.step();
    let resident = world
        .residents()
        .into_iter()
        .find(|r| r.tribe_id.is_none())
        .unwrap();
    let animals = &world.wildlife().unwrap().animals;
    assert!(animals
        .iter()
        .any(|a| a.species == genesis_core::AnimalSpecies::Fish
            && a.x.abs_diff(4) + a.y.abs_diff(4) > 9));
    for (agent, x, y) in [
        (AgentId::Tribe(1), 4, 4),
        (AgentId::Resident(resident.id), resident.x, resident.y),
    ] {
        let mut scheduler = Scheduler::new();
        scheduler.configure(config(agent, "fixture", 6)).unwrap();
        let req = scheduler.poll(&world, 0).pop().unwrap();
        let observation = serde_json::to_value(req.observation).unwrap();
        let nearby = animals
            .iter()
            .filter(|a| a.x.abs_diff(x) + a.y.abs_diff(y) <= 9);
        let land = nearby
            .clone()
            .filter(|a| a.species != genesis_core::AnimalSpecies::Fish)
            .count();
        let fish = nearby
            .filter(|a| a.species == genesis_core::AnimalSpecies::Fish)
            .count();
        assert!(
            land + fish < animals.len(),
            "distant population must not leak"
        );
        if matches!(agent, AgentId::Resident(_)) {
            assert!(
                fish > 0,
                "resident must actually receive a nearby fish signal"
            );
        }

        assert_eq!(
            observation["wildlife"],
            serde_json::json!({"nearby_land":land,"nearby_fish":fish})
        );
    }
    assert_eq!(
        Proposal::parse(r#"{"action":"hunt","animal_id":1}"#),
        Err(ScheduleError::InvalidProposal)
    );
}
