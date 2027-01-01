use genesis_ai::{
    AgentConfig, AgentId, Proposal, ScheduleError, Scheduler, ThinkingMode, ThinkingStrength,
};
use genesis_core::{CivilizationChoice, Nation, NationPolicy, Simulation, SocialChoice, Territory};

fn external(actor: AgentId) -> Scheduler {
    let mut scheduler = Scheduler::new();
    scheduler.set_action_filter_enabled(true);
    let mut config = AgentConfig::local(actor);
    config.profile = "one".into();
    scheduler
        .configure_with_timing(config, genesis_ai::DecisionTiming::LlamaCpp)
        .unwrap();
    scheduler.set_backend_capacity("one", "backend".into(), 1);
    scheduler
}

#[test]
fn presets_validated_and_actor_override_beats_profile_and_global() {
    let world = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut scheduler = external(actor);
    for (strength, tokens, timeout, temperature, history, thinking) in [
        (ThinkingStrength::Fast, 128, 12000, 0, 2, false),
        (ThinkingStrength::Balanced, 256, 20000, 0, 4, false),
        (ThinkingStrength::Deep, 512, 45000, 100, 8, true),
    ] {
        let preset = strength.preset();
        assert_eq!(
            (
                preset.max_tokens,
                preset.timeout_ms,
                preset.temperature_milli,
                preset.history_limit,
                preset.thinking
            ),
            (tokens, timeout, temperature, history, thinking)
        );
        assert!(preset.validate());
    }
    let mut invalid = ThinkingStrength::Fast.preset();
    invalid.max_tokens = 513;
    assert_eq!(
        scheduler.set_thinking_preset(ThinkingStrength::Fast, invalid),
        Err(ScheduleError::InvalidConfig)
    );
    let mut small = ThinkingStrength::Fast.preset();
    small.max_tokens = 64;
    assert!(small.validate());
    small.thinking = true;
    assert!(!small.validate());
    let mut deep = ThinkingStrength::Deep.preset();
    assert_eq!(deep.reasoning_budget_tokens, 256);
    deep.reasoning_budget_tokens = 385;
    assert!(!deep.validate());
    scheduler.set_thinking_mode(ThinkingMode::Deep);
    scheduler.set_profile_thinking_mode("one", Some(ThinkingMode::Balanced));
    scheduler.set_agent_thinking_mode(actor, Some(ThinkingMode::Fast));
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(request.thinking_strength(), Some(ThinkingStrength::Fast));
    assert_eq!(
        request.thinking_preset(),
        Some(ThinkingStrength::Fast.preset())
    );
    assert_eq!(request.deadline_ms, 12000);
}

#[test]
fn native_mask_removes_foodless_care_and_rejects_it_before_queueing() {
    let mut snapshot = Simulation::civilization_demo().unwrap().snapshot();
    let actor = snapshot.entities[0].id;
    snapshot.entities[0].food = 0;
    let mut world = Simulation::restore(snapshot).unwrap();
    let mut scheduler = external(AgentId::Resident(actor));
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(request.thinking_strength(), Some(ThinkingStrength::Fast));
    assert!(!request
        .available_proposals()
        .unwrap()
        .contains(&Proposal::Social {
            choice: SocialChoice::Care
        }));
    assert!(request
        .available_proposals()
        .unwrap()
        .contains(&Proposal::Wait));
    assert_eq!(
        request.available_proposals_json().len(),
        request.available_proposals().unwrap().len()
    );
    assert!(request
        .available_proposals_json()
        .iter()
        .all(|value| value.get("action").is_some() && value.get("kind").is_none()));
    let before = world.snapshot();
    assert_eq!(
        scheduler.complete(
            &mut world,
            request.ticket,
            1000,
            r#"{"action":"social","choice":"care"}"#
        ),
        Err(ScheduleError::ActionUnavailable)
    );
    assert_eq!(world.snapshot(), before);
}

#[test]
fn deep_elapsed_25_token_per_second_keeps_short_tick_guard_and_long_strategy() {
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
    for (body, expected) in [
        (r#"{"action":"set_policy","policy":"craft"}"#, Ok(())),
        (
            r#"{"action":"civilization","choice":"trade"}"#,
            Err(ScheduleError::Stale),
        ),
    ] {
        let mut world = Simulation::restore(snapshot.clone()).unwrap();
        let mut scheduler = external(AgentId::Tribe(1));
        scheduler.set_thinking_mode(ThinkingMode::Deep);
        let request = scheduler
            .poll_with_backend_reservations(&world, 0, &[])
            .pop()
            .unwrap();
        assert_eq!(request.deadline_ms, 45000);
        let proposal = Proposal::parse(body).unwrap();
        assert!(
            request.available_proposals().unwrap().contains(&proposal),
            "fixture must start with exact legal proposal"
        );
        if matches!(
            proposal,
            Proposal::Civilization {
                choice: CivilizationChoice::Trade
            }
        ) {
            assert!(request.directed_targets_json()["trade"].is_number());
        }
        for _ in 0..150 {
            world.step_with_ai_control([false; 2], &[1]);
        }
        assert_eq!(
            scheduler.complete(&mut world, request.ticket, 20500, body),
            expected
        );
    }
}

#[test]
fn only_wait_skips_real_provider_and_does_not_charge() {
    use genesis_core::{Command, EditArea, EditOperation, MapEdit, Species, Terrain};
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
    let mut snapshot = world.snapshot();
    snapshot.tribes[0].economy.stock = Default::default();
    let world = Simulation::restore(snapshot).unwrap();
    let mut scheduler = external(AgentId::Tribe(1));
    assert_eq!(
        genesis_ai::available_proposals_for(&world, AgentId::Tribe(1)),
        vec![Proposal::Wait]
    );
    assert!(scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .is_empty());
    assert_eq!(scheduler.total_attempts(), 0);
    assert_eq!(scheduler.physical_workers(), 0);
    assert_eq!(
        scheduler.public_reports().last().unwrap().reason,
        Some(ScheduleError::NoAvailableAction)
    );
}

#[test]
fn active_meeting_has_only_wait_compatibility_and_explicitly_billed_deep_slot() {
    let world = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut scheduler = external(actor);
    scheduler.set_meeting_expected(&[actor]);
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(request.available_proposals().unwrap(), &[Proposal::Wait]);
    assert_eq!(request.thinking_strength(), Some(ThinkingStrength::Deep));
    assert_eq!(request.deadline_ms, 45000);
    assert_eq!(scheduler.total_attempts(), 1);
    assert_eq!(
        scheduler.complete_meeting_wait(&world, request.ticket, 1),
        Err(ScheduleError::Unauthorized)
    );
    scheduler.bind_meeting_ticket(request.ticket).unwrap();
    assert_eq!(
        scheduler.complete_meeting_wait(&world, request.ticket, 45000),
        Err(ScheduleError::Timeout)
    );
    assert_eq!(scheduler.physical_workers(), 0);
}

#[test]
fn manual_probe_uses_shared_billing_without_actor_or_physical_slot() {
    let mut scheduler = Scheduler::new();
    for _ in 0..genesis_ai::MAX_PROFILE_ATTEMPTS {
        scheduler.charge_manual_probe("manual", false).unwrap();
    }
    assert_eq!(
        scheduler.charge_manual_probe("manual", false),
        Err(ScheduleError::Budget)
    );
    assert_eq!(
        scheduler.charge_manual_probe("local", true),
        Err(ScheduleError::InvalidConfig)
    );
    assert_eq!(scheduler.charge_manual_probe("manual", true), Ok(()));
    assert_eq!(scheduler.total_attempts(), genesis_ai::MAX_PROFILE_ATTEMPTS);
    assert_eq!(scheduler.physical_workers(), 0);
    assert!(scheduler.public_agents().is_empty());
}

#[test]
fn fixed_learning_ignores_deep_override_and_stays_legacy_bounded() {
    let world = Simulation::valley_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut scheduler = external(actor);
    scheduler.set_thinking_mode(ThinkingMode::Deep);
    scheduler.set_learning_fixed_actors(&[actor]);
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    let preset = request.thinking_preset().unwrap();
    assert_eq!(
        (
            preset.max_tokens,
            preset.timeout_ms,
            preset.temperature_milli,
            preset.history_limit,
            preset.reasoning_budget_tokens,
            preset.thinking
        ),
        (128, 12000, 0, 4, 0, false)
    );
    assert_eq!(
        request.available_proposals().unwrap(),
        genesis_ai::available_proposals_for(&world, actor)
    );
    assert!(request
        .available_proposals()
        .unwrap()
        .iter()
        .any(|p| matches!(p, Proposal::Granary { .. })));
}

#[test]
fn changed_preset_does_not_reuse_old_retry_and_new_ticket_captures_settings() {
    let world = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut scheduler = external(actor);
    scheduler.set_thinking_mode(ThinkingMode::Fast);
    let old = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    let mut changed = ThinkingStrength::Fast.preset();
    changed.max_tokens = 192;
    scheduler
        .set_thinking_preset(ThinkingStrength::Fast, changed)
        .unwrap();
    assert_eq!(old.thinking_preset().unwrap().max_tokens, 128);
    scheduler.fail(&world, old.ticket, 10, true).unwrap();
    assert!(scheduler
        .poll_with_backend_reservations(&world, 1000, &[])
        .is_empty());
    assert_eq!(scheduler.total_attempts(), 1);
    scheduler.trigger(actor).unwrap();
    let new = scheduler
        .poll_with_backend_reservations(&world, 2000, &[])
        .pop()
        .unwrap();
    assert_ne!(new.ticket, old.ticket);
    assert_eq!(new.attempt, 1);
    assert_eq!(new.thinking_preset().unwrap().max_tokens, 192);
    assert_eq!(scheduler.total_attempts(), 2);
}

#[test]
fn exact_social_care_target_cannot_retarget_and_valid_transfer_is_immediate() {
    let mut snapshot = Simulation::civilization_demo().unwrap().snapshot();
    let (actor, b, c) = (
        snapshot.entities[0].id,
        snapshot.entities[1].id,
        snapshot.entities[2].id,
    );
    let (x, y) = (snapshot.entities[0].x, snapshot.entities[0].y);
    for resident in &mut snapshot.entities {
        resident.hunger = 0;
        resident.food = 0;
        if [actor, b, c].contains(&resident.id) {
            resident.x = x;
            resident.y = y;
        }
        if resident.id == actor {
            resident.food = 2;
        }
        if resident.id == b {
            resident.hunger = 60;
        }
        if resident.id == c {
            resident.hunger = 40;
        }
    }
    for retarget in [false, true] {
        let original = Simulation::restore(snapshot.clone()).unwrap();
        let mut scheduler = external(AgentId::Resident(actor));
        let request = scheduler
            .poll_with_backend_reservations(&original, 0, &[])
            .pop()
            .unwrap();
        assert_eq!(request.social_targets_json()["care"], serde_json::json!(b));
        assert!(request
            .available_proposals()
            .unwrap()
            .contains(&Proposal::Social {
                choice: SocialChoice::Care
            }));
        let mut current = snapshot.clone();
        if retarget {
            current
                .entities
                .iter_mut()
                .find(|r| r.id == c)
                .unwrap()
                .hunger = 80;
        }
        let mut world = Simulation::restore(current).unwrap();
        let before = world.snapshot();
        let result = scheduler.complete(
            &mut world,
            request.ticket,
            1000,
            r#"{"action":"social","choice":"care"}"#,
        );
        if retarget {
            assert_eq!(result, Err(ScheduleError::Stale));
            assert_eq!(world.snapshot(), before);
        } else {
            assert_eq!(result, Ok(()));
            let after = world.snapshot();
            assert_eq!(after.pending, before.pending);
            assert_eq!(
                after.entities.iter().find(|r| r.id == actor).unwrap().food,
                1
            );
            assert_eq!(after.entities.iter().find(|r| r.id == b).unwrap().food, 1);
            assert_eq!(after.entities.iter().find(|r| r.id == c).unwrap().food, 0);
            assert_eq!(
                scheduler.public_reports().last().unwrap().outcome,
                genesis_ai::PublicOutcome::Executed
            );
        }
    }
}

#[test]
fn extinct_valley_donor_and_ineligible_receiver_do_not_dispatch_or_charge() {
    let mut snapshot = Simulation::valley_demo().unwrap().snapshot();
    snapshot.entities.retain(|r| r.tribe_id != Some(1));
    let world = Simulation::restore(snapshot).unwrap();
    let mut scheduler = external(AgentId::Tribe(1));
    let mut receiver = AgentConfig::local(AgentId::Tribe(2));
    receiver.profile = "one".into();
    scheduler.configure(receiver).unwrap();
    assert!(genesis_ai::available_proposals_for(&world, AgentId::Tribe(1)).is_empty());
    assert_eq!(
        genesis_ai::available_proposals_for(&world, AgentId::Tribe(2)),
        vec![Proposal::Wait]
    );
    assert!(scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .is_empty());
    assert_eq!(scheduler.total_attempts(), 0);
    assert_eq!(scheduler.physical_workers(), 0);
}
