use genesis_ai::{
    AgentConfig, AgentId, Fallback, Proposal, PublicOutcome, ScheduleError, Scheduler,
    MAX_GLOBAL_ATTEMPTS, MAX_PROFILE_ATTEMPTS,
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
    let retry = scheduler.poll(&world, 5250).pop().unwrap();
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
    let newer = scheduler.poll(&world, 401).pop().unwrap();
    assert_eq!(
        scheduler.complete(&mut world, req.ticket, 402, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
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
