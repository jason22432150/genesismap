use genesis_ai::{AgentConfig, AgentId, DecisionTiming, PublicOutcome, ScheduleError, Scheduler};
use genesis_core::{Nation, NationPolicy, Simulation, Territory};

fn configured(agents: &[(AgentId, &str)]) -> Scheduler {
    let mut s = Scheduler::new();
    for &(id, profile) in agents {
        let mut config = AgentConfig::local(id);
        config.profile = profile.into();
        s.configure_with_timing(config, DecisionTiming::LlamaCpp)
            .unwrap();
    }
    s
}

#[test]
fn aliases_share_capacity_and_waiting_snapshot_is_fresh() {
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[
        (AgentId::Tribe(1), "alias_a"),
        (AgentId::Tribe(2), "alias_b"),
        (AgentId::Tribe(3), "other"),
    ]);
    s.set_backend_capacity("alias_a", "service_one".into(), 1);
    s.set_backend_capacity("alias_b", "service_one".into(), 1);
    s.set_backend_capacity("other", "service_two".into(), 1);
    let r = s.poll_with_backend_reservations(&w, 0, &[]);
    assert_eq!(
        r.iter().map(|r| r.agent).collect::<Vec<_>>(),
        [AgentId::Tribe(1), AgentId::Tribe(3)]
    );
    assert_eq!(s.total_attempts(), 2);
    assert!(!s.backend_has_capacity("alias_b", &[]));
    assert_eq!(s.backend_for_profile("alias_b"), Some("service_one"));
    assert!(s.poll_with_backend_reservations(&w, 50, &[]).is_empty());
    for _ in 0..3 {
        w.step();
    }
    assert_eq!(
        s.complete(&mut w, r[0].ticket, 100, r#"{"action":"wait"}"#),
        Err(ScheduleError::Stale)
    );
    let one = s.poll_with_backend_reservations(&w, 101, &[]);
    assert_eq!(one.len(), 1);
    assert_eq!(one[0].agent, AgentId::Tribe(2));
    let current = w.tribes().into_iter().find(|t| t.id == 2).unwrap().economy;
    let observed = serde_json::to_value(&one[0].observation).unwrap();
    assert_eq!(observed["economy"], serde_json::to_value(current).unwrap());
    assert_eq!(s.total_attempts(), 3);
}

#[test]
fn old_worker_keeps_backend_lease_after_reassignment_and_learning_reserves_capacity() {
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "first"), (AgentId::Tribe(2), "second")]);
    s.set_backend_capacity("first", "service".into(), 1);
    s.set_backend_capacity("second", "service".into(), 1);
    let reserved = [("service".to_string(), 1)];
    assert!(s
        .poll_with_backend_reservations(&w, 0, &reserved)
        .is_empty());
    assert_eq!(s.total_attempts(), 0);
    assert!(!s.backend_has_capacity("second", &reserved));
    let old = s.poll_with_backend_reservations(&w, 1, &[]).pop().unwrap();
    let mut config = AgentConfig::local(old.agent);
    config.profile = "replacement".into();
    s.set_backend_capacity("replacement", "new_service".into(), 1);
    s.configure_with_timing(config, DecisionTiming::LlamaCpp)
        .unwrap();
    assert!(!s.backend_has_capacity("second", &[]));
    assert!(s.poll_with_backend_reservations(&w, 2, &[]).is_empty());
    assert_eq!(
        s.complete(&mut w, old.ticket, 3, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(s.backend_has_capacity("second", &[]));
    let newly = s.poll_with_backend_reservations(&w, 4, &[]);
    assert_eq!(newly.len(), 2);
}

#[test]
fn timeout_does_not_release_physical_capacity_until_ack() {
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one"), (AgentId::Tribe(2), "two")]);
    s.set_backend_capacity("one", "service".into(), 1);
    s.set_backend_capacity("two", "service".into(), 1);
    let r = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    assert!(s
        .poll_with_backend_reservations(&w, r.deadline_ms, &[])
        .is_empty());
    assert!(!s.backend_has_capacity("two", &[]));
    assert_eq!(
        s.complete(&mut w, r.ticket, r.deadline_ms, r#"{"action":"wait"}"#),
        Err(ScheduleError::Timeout)
    );
    assert!(s.backend_has_capacity("two", &[]));
    assert!(!s
        .poll_with_backend_reservations(&w, r.deadline_ms + 1, &[])
        .is_empty());
}

#[test]
fn delayed_policy_still_valid_for_same_nation_but_short_actions_and_deadline_reject() {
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
    for (elapsed, proposal, expected) in [
        (
            15_000,
            r#"{"action":"set_policy","policy":"craft"}"#,
            Ok(()),
        ),
        (
            15_000,
            r#"{"action":"build","building":"workshop"}"#,
            Err(ScheduleError::Stale),
        ),
        (
            15_000,
            r#"{"action":"civilization","choice":"trade"}"#,
            Err(ScheduleError::Stale),
        ),
        (
            30_000,
            r#"{"action":"set_policy","policy":"craft"}"#,
            Err(ScheduleError::Timeout),
        ),
    ] {
        let mut w = Simulation::restore(snapshot.clone()).unwrap();
        let mut s = configured(&[(AgentId::Tribe(1), "slow")]);
        s.set_backend_capacity("slow", "one".into(), 1);
        let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
        assert_eq!(req.deadline_ms, 30_000);
        // Advance the real simulation asynchronously; the external actor's native
        // civilization decisions are suppressed while the other world systems run.
        for _ in 0..150 {
            w.step_with_ai_control([false; 2], &[1]);
        }
        assert_eq!(
            w.tribes()[0].economy.nation.unwrap().policy,
            NationPolicy::Subsistence
        );
        assert_eq!(
            s.complete(&mut w, req.ticket, elapsed, proposal),
            expected,
            "{proposal}"
        );
        if expected.is_ok() {
            assert_eq!(
                s.public_reports().last().unwrap().outcome,
                PublicOutcome::Queued
            );
            let events = w.step_with_ai_control([false; 2], &[1]);
            s.notify_events(&w, &events);
            assert_eq!(
                s.public_reports().last().unwrap().outcome,
                PublicOutcome::Executed
            );
            assert_eq!(
                w.tribes()[0].economy.nation.unwrap().policy,
                NationPolicy::Craft
            );
        }
    }
}

#[test]
fn latency_pacing_is_actor_local_and_manual_trigger_still_works() {
    let mut w = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut s = configured(&[(actor, "one")]);
    s.set_backend_capacity("one", "slow_service".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    s.complete(&mut w, req.ticket, 100, r#"{"action":"wait"}"#)
        .unwrap();
    s.observe_backend_latency("one", "slow_service", 8_000);
    for _ in 0..65 {
        w.step_with_ai_control([false; 2], &[1]);
    }
    assert!(s.poll_with_backend_reservations(&w, 7_999, &[]).is_empty());
    assert_eq!(s.total_attempts(), 1);
    s.trigger(actor).unwrap();
    assert_eq!(s.poll_with_backend_reservations(&w, 7_999, &[]).len(), 1);
}

#[test]
fn unknown_service_capacity_is_conservative_and_removal_retains_old_flight() {
    let w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[
        (AgentId::Tribe(1), "unknown"),
        (AgentId::Tribe(2), "unknown"),
    ]);
    assert_eq!(s.poll_with_backend_reservations(&w, 0, &[]).len(), 1);
    assert!(!s.backend_has_capacity("unknown", &[]));
    s.remove_backend_capacity("unknown");
    assert!(!s.backend_has_capacity("unknown", &[]));
}

#[test]
fn meeting_ticket_must_bind_and_finish_without_mutation() {
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one")]);
    s.set_backend_capacity("one", "service".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    assert_eq!(
        s.complete_meeting_wait(&w, req.ticket, 5),
        Err(ScheduleError::Unauthorized)
    );
    assert!(!s.backend_has_capacity("one", &[]));
    s.bind_meeting_ticket(req.ticket).unwrap();
    for _ in 0..150 {
        w.step_with_ai_control([false; 2], &[1]);
    }
    let before = w.snapshot();
    assert_eq!(s.complete_meeting_wait(&w, req.ticket, 15_000), Ok(()));
    assert_eq!(w.snapshot(), before);
    assert_eq!(
        s.public_reports().last().unwrap().outcome,
        PublicOutcome::Wait
    );
    assert!(s.backend_has_capacity("one", &[]));
    assert_eq!(
        s.complete_meeting_wait(&w, req.ticket, 15_001),
        Err(ScheduleError::UnknownTicket)
    );
}

#[test]
fn bound_meeting_ticket_cannot_apply_ordinary_model_action_or_late_result() {
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one")]);
    s.set_backend_capacity("one", "service".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    s.bind_meeting_ticket(req.ticket).unwrap();
    let before = w.snapshot();
    assert_eq!(
        s.complete(
            &mut w,
            req.ticket,
            1,
            r#"{"action":"civilization","choice":"trade"}"#
        ),
        Err(ScheduleError::Unauthorized)
    );
    assert_eq!(w.snapshot(), before);
    s.trigger(req.agent).unwrap();
    let req = s
        .poll_with_backend_reservations(&w, 500, &[])
        .pop()
        .unwrap();
    s.bind_meeting_ticket(req.ticket).unwrap();
    assert_eq!(
        s.complete_meeting_wait(&w, req.ticket, req.deadline_ms),
        Err(ScheduleError::Timeout)
    );
    assert_eq!(w.snapshot(), before);
}

#[test]
fn nonexpected_meeting_participant_cannot_dispatch_and_resumes_after_unblock() {
    let w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one"), (AgentId::Tribe(2), "two")]);
    s.set_backend_capacity("one", "service".into(), 1);
    s.set_backend_capacity("two", "service".into(), 1);
    s.set_meeting_blocked(&[AgentId::Tribe(1)]);
    let r = s.poll_with_backend_reservations(&w, 0, &[]);
    assert_eq!(r.len(), 1);
    assert_eq!(r[0].agent, AgentId::Tribe(2));
    assert_eq!(s.profile_attempts("one"), 0);
    s.set_meeting_blocked(&[]);
    assert!(s.poll_with_backend_reservations(&w, 1, &[]).is_empty());
    assert!(
        s.public_agents()
            .iter()
            .find(|a| a.id == AgentId::Tribe(1))
            .unwrap()
            .waiting_for_capacity
    );
    let mut w = w;
    s.complete(&mut w, r[0].ticket, 2, r#"{"action":"wait"}"#)
        .unwrap();
    let new = s.poll_with_backend_reservations(&w, 3, &[]);
    assert_eq!(new.len(), 1);
    assert_eq!(new[0].agent, AgentId::Tribe(1));
    assert_eq!(s.profile_attempts("one"), 1);
}

#[test]
fn due_diplomatic_event_prioritizes_one_actor_without_repeated_charge_or_starving_others() {
    use genesis_core::{Command, DiplomaticAction, DiplomaticEvent, DiplomaticKind, EventKind};
    let mut w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[
        (AgentId::Tribe(1), "shared"),
        (AgentId::Tribe(2), "shared"),
        (AgentId::Tribe(3), "shared"),
    ]);
    s.set_backend_capacity("shared", "backend".into(), 1);
    let first = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    assert_eq!(first.agent, AgentId::Tribe(1));
    w.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 3,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    let events = w.step_with_ai_control([false; 2], &[1, 2, 3]);
    assert!(events.iter().any(|e| matches!(e.kind, EventKind::Diplomacy { event: DiplomaticEvent::Changed { action, .. } } if action.actor==1 && action.target==3)));
    // Duplicate observations coalesce into a single marker.
    for _ in 0..5 {
        s.notify_events(&w, &events);
    }
    assert!(s.poll_with_backend_reservations(&w, 1, &[]).is_empty());
    assert_eq!(s.total_attempts(), 1);
    assert_eq!(
        s.complete(&mut w, first.ticket, 2, r#"{"action":"wait"}"#),
        Err(ScheduleError::Stale)
    );
    let next = s.poll_with_backend_reservations(&w, 3, &[]).pop().unwrap();
    assert_eq!(next.agent, AgentId::Tribe(3));
    s.complete(&mut w, next.ticket, 4, r#"{"action":"wait"}"#)
        .unwrap();
    let last = s.poll_with_backend_reservations(&w, 5, &[]).pop().unwrap();
    assert_eq!(last.agent, AgentId::Tribe(2));
    assert_eq!(s.total_attempts(), 3);
}

#[test]
fn late_policy_rejects_changed_nation_and_policy() {
    let mut snapshot = Simulation::civilization_demo().unwrap().snapshot();
    let t = &mut snapshot.tribes[0];
    t.economy.nation = Some(Nation {
        policy: NationPolicy::Subsistence,
        territory: Territory {
            min_x: t.x - 1,
            max_x: t.x + 1,
            min_y: t.y - 1,
            max_y: t.y + 1,
        },
    });
    let mut w = Simulation::restore(snapshot).unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "slow")]);
    s.set_backend_capacity("slow", "one".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    w.queue(genesis_core::Command::TribeAction {
        action: genesis_core::TribeAction::SetPolicy {
            tribe_id: 1,
            policy: NationPolicy::Territorial,
        },
    })
    .unwrap();
    for _ in 0..150 {
        w.step_with_ai_control([false; 2], &[1, 2, 3]);
    }
    assert_eq!(
        w.tribes()[0].economy.nation.unwrap().policy,
        NationPolicy::Territorial
    );
    assert_eq!(
        s.complete(
            &mut w,
            req.ticket,
            15_000,
            r#"{"action":"set_policy","policy":"craft"}"#
        ),
        Err(ScheduleError::Stale)
    );
}

#[test]
fn virtual_latency_and_tick_speed_matrix_preserves_short_vs_long_boundaries() {
    // A controlled-clock boundary matrix, not a wall-clock benchmark or
    // 16 full simulations: retain all world facts and advance only the virtual
    // Tick. The earlier 150-real-step test proves actual asynchronous motion.
    let mut original = Simulation::civilization_demo().unwrap().snapshot();
    let tribe = &mut original.tribes[0];
    tribe.economy.nation = Some(Nation {
        policy: NationPolicy::Subsistence,
        territory: Territory {
            min_x: tribe.x - 1,
            max_x: tribe.x + 1,
            min_y: tribe.y - 1,
            max_y: tribe.y + 1,
        },
    });
    for elapsed in [1_000u64, 5_000, 15_000, 30_000] {
        for speed in [1u64, 2, 4, 8] {
            let age = elapsed / 100 * speed;
            for (long, proposal) in [
                (true, r#"{"action":"set_policy","policy":"craft"}"#),
                (true, r#"{"action":"civilization","choice":"defend"}"#),
                (false, r#"{"action":"build","building":"workshop"}"#),
                (false, r#"{"action":"civilization","choice":"trade"}"#),
            ] {
                let initial = Simulation::restore(original.clone()).unwrap();
                let mut s = configured(&[(AgentId::Tribe(1), "slow")]);
                s.set_backend_capacity("slow", "backend".into(), 1);
                let req = s
                    .poll_with_backend_reservations(&initial, 0, &[])
                    .pop()
                    .unwrap();
                let mut newer = original.clone();
                newer.tick += age;
                let mut world = Simulation::restore(newer).unwrap();
                let expected = if elapsed >= 30_000 {
                    Err(ScheduleError::Timeout)
                } else if !long && (age > 100 || elapsed >= 12_000) {
                    Err(ScheduleError::Stale)
                } else {
                    Ok(())
                };
                assert_eq!(
                    s.complete(&mut world, req.ticket, elapsed, proposal),
                    expected,
                    "elapsed {elapsed}ms speed {speed}x age {age} {proposal}"
                );
            }
        }
    }
}

#[test]
fn meeting_open_gate_never_overtakes_physical_or_queued_native_work() {
    let mut w = Simulation::civilization_demo().unwrap();
    let actor = AgentId::Tribe(1);
    let mut s = configured(&[(actor, "one"), (AgentId::Tribe(2), "two")]);
    s.set_backend_capacity("one", "service".into(), 1);
    s.set_backend_capacity("two", "service".into(), 1);
    assert!(s.meeting_open_eligible(actor));
    assert!(!s.meeting_open_eligible(AgentId::Tribe(999)));
    assert!(!s.meeting_open_eligible(AgentId::Resident(1)));
    s.trigger(actor).unwrap();
    assert!(s.meeting_open_eligible(actor));
    let r = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    assert_eq!(r.agent, actor);
    assert!(!s.meeting_open_eligible(actor));
    assert_eq!(s.physical_workers(), 1);
    s.complete(
        &mut w,
        r.ticket,
        1,
        r#"{"action":"build","building":"workshop"}"#,
    )
    .unwrap();
    assert_eq!(s.physical_workers(), 0);
    assert_eq!(
        s.public_reports().last().unwrap().outcome,
        PublicOutcome::Queued
    );
    let queued = w.snapshot();
    assert!(!s.meeting_open_eligible(actor));
    assert_eq!(w.snapshot(), queued);
    let events = w.step();
    s.notify_events(&w, &events);
    assert!(s.meeting_open_eligible(actor));

    s.trigger(actor).unwrap();
    let second = s
        .poll_with_backend_reservations(&w, 500, &[])
        .into_iter()
        .next()
        .unwrap();
    assert_eq!(second.agent, AgentId::Tribe(2));
    // Reconfigure a current external slot while its old physical worker still
    // owns a lease. The new assignment must not be allowed to open a meeting.
    let mut replacement = AgentConfig::local(second.agent);
    replacement.profile = "two".into();
    s.configure_with_timing(replacement, DecisionTiming::LlamaCpp)
        .unwrap();
    assert!(!s.meeting_open_eligible(second.agent));
    assert_eq!(s.physical_workers(), 1);
    assert_eq!(
        s.complete(&mut w, second.ticket, 501, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(s.meeting_open_eligible(second.agent));
    assert_eq!(s.physical_workers(), 0);

    let third = s
        .poll_with_backend_reservations(&w, 600, &[])
        .into_iter()
        .next()
        .unwrap();
    assert_eq!(third.agent, actor);
    assert!(!s.meeting_open_eligible(actor));
    let _ = s.poll_with_backend_reservations(&w, third.deadline_ms, &[]);
    assert_eq!(s.physical_workers(), 1);
    assert!(!s.meeting_open_eligible(actor));
    assert_eq!(
        s.complete(
            &mut w,
            third.ticket,
            third.deadline_ms,
            r#"{"action":"wait"}"#
        ),
        Err(ScheduleError::Timeout)
    );
    assert_eq!(s.physical_workers(), 0);
    // No retry is possible after this extended deadline: the original
    // short freshness window elapsed; the actual worker has now retired.
    assert!(s.meeting_open_eligible(actor));
    s.trigger(actor).unwrap();
    let r = s
        .poll_with_backend_reservations(&w, third.deadline_ms + 500, &[])
        .into_iter()
        .next()
        .unwrap();
    // Depending on cursor, the other due ordinary tribe can be first; admit
    // neither a physical flight nor a logical transport retry before it ends.
    s.fail(&w, r.ticket, third.deadline_ms + 501, true).unwrap();
    assert_eq!(s.physical_workers(), 0);
    assert!(!s.meeting_open_eligible(r.agent));
}

#[test]
fn failed_meeting_flight_never_retries_as_an_ordinary_decision() {
    for failure in ["unavailable", "transport_timeout", "host_expiry"] {
        let w = Simulation::civilization_demo().unwrap();
        let actor = AgentId::Tribe(1);
        let mut s = Scheduler::new();
        let mut cfg = AgentConfig::local(actor);
        cfg.profile = "one".into();
        // Use ordinary 5s timing so expiry still falls within the original
        // total decision lifetime and could otherwise schedule attempt two.
        s.configure_with_timing(cfg, DecisionTiming::Standard)
            .unwrap();
        s.set_backend_capacity("one", "service".into(), 1);
        let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
        s.bind_meeting_ticket(req.ticket).unwrap();
        let before = w.snapshot();
        let now = match failure {
            "unavailable" => {
                assert_eq!(s.fail(&w, req.ticket, 1, true), Ok(()));
                1
            }
            "transport_timeout" => {
                assert_eq!(
                    s.fail_timeout(&w, req.ticket, 1),
                    Err(ScheduleError::Timeout)
                );
                1
            }
            "host_expiry" => {
                assert_eq!(req.deadline_ms, 5_000);
                assert!(s
                    .poll_with_backend_reservations(&w, req.deadline_ms, &[])
                    .is_empty());
                assert_eq!(
                    s.physical_workers(),
                    1,
                    "logical expiry must not release the lease"
                );
                assert!(!s.backend_has_capacity("one", &[]));
                assert_eq!(
                    s.complete_meeting_wait(&w, req.ticket, req.deadline_ms),
                    Err(ScheduleError::Timeout)
                );
                req.deadline_ms
            }
            _ => unreachable!(),
        };
        assert_eq!(s.physical_workers(), 0);
        assert!(
            s.poll_with_backend_reservations(&w, now + 500, &[])
                .is_empty(),
            "{failure} must not dispatch an old ordinary attempt"
        );
        assert_eq!(
            s.public_reports().last().unwrap().outcome,
            PublicOutcome::Fallback
        );
        assert_eq!(s.total_attempts(), 1);
        assert_eq!(w.snapshot(), before);
    }
}

#[test]
fn backend_directed_action_applies_only_original_native_target_without_pending_command() {
    use genesis_core::{CivilizationChoice, DiplomaticKind, EventKind, RelationStatus};
    let mut w = Simulation::civilization_demo().unwrap();
    let original = w
        .civic_expected_target(1, CivilizationChoice::Pact)
        .unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one")]);
    s.set_backend_capacity("one", "service".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    // Unrelated state advances, but the native Pact candidate remains the same.
    w.step_with_ai_control([false; 2], &[1, 2, 3]);
    assert_eq!(
        w.civic_expected_target(1, CivilizationChoice::Pact),
        Some(original)
    );
    let pending = w.snapshot().pending;
    assert_eq!(
        s.complete(
            &mut w,
            req.ticket,
            100,
            r#"{"action":"civilization","choice":"pact"}"#
        ),
        Ok(())
    );
    assert_eq!(
        w.relation_status(1, original),
        RelationStatus::Neutral,
        "proposal cannot establish alliance before debate"
    );
    assert_eq!(
        w.snapshot().pending,
        pending,
        "no replayable pending command"
    );
    assert_eq!(
        s.public_reports().last().unwrap().outcome,
        PublicOutcome::DiplomacyProposed
    );
    let events = s.take_immediate_events();
    assert_eq!(events.len(), 1);
    assert!(
        matches!(events[0].kind, EventKind::DiplomaticIntentOpened {action, ..} if action.actor == 1 && action.target == original && action.kind == DiplomaticKind::Pact)
    );
    assert!(s.take_immediate_events().is_empty());
    assert!(
        s.meeting_open_eligible(AgentId::Tribe(1)),
        "no awaiting receipt"
    );
}

#[test]
fn backend_directed_action_rejects_changed_candidate_without_retargeting_or_side_effect() {
    use genesis_core::{
        CivilizationChoice, Command, DiplomaticAction, DiplomaticKind, RelationStatus,
    };
    let mut w = Simulation::civilization_demo().unwrap();
    let original = w
        .civic_expected_target(1, CivilizationChoice::Pact)
        .unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one")]);
    s.set_backend_capacity("one", "service".into(), 1);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    w.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: original,
            kind: DiplomaticKind::Pact,
        },
    })
    .unwrap();
    w.step_with_ai_control([false; 2], &[1, 2, 3]);
    let replacement = w
        .civic_expected_target(1, CivilizationChoice::Pact)
        .unwrap();
    assert_ne!(replacement, original);
    let before = w.snapshot();
    assert_eq!(w.relation_status(1, replacement), RelationStatus::Neutral);
    assert_eq!(
        s.complete(
            &mut w,
            req.ticket,
            100,
            r#"{"action":"civilization","choice":"pact"}"#
        ),
        Err(ScheduleError::Stale)
    );
    assert!(s.take_immediate_events().is_empty());
    assert_eq!(w.snapshot(), before);
}

#[test]
fn directed_betray_cannot_change_from_declaration_to_betrayal_for_same_peer() {
    use genesis_core::{
        CivilizationChoice, Command, DiplomaticAction, DiplomaticKind, RelationStatus,
    };
    let mut world = Simulation::civilization_demo().unwrap();
    let target = world
        .civic_expected_target(1, CivilizationChoice::Betray)
        .unwrap();
    assert_eq!(world.relation_status(1, target), RelationStatus::Neutral);
    let mut scheduler = configured(&[(AgentId::Tribe(1), "one")]);
    scheduler.set_backend_capacity("one", "service".into(), 1);
    let request = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(request.directed_targets_json()["betray"], target);
    world
        .queue(Command::Diplomacy {
            action: DiplomaticAction {
                actor: 1,
                target,
                kind: DiplomaticKind::Pact,
            },
        })
        .unwrap();
    world.step_with_ai_control([false; 2], &[1, 2, 3]);
    assert_eq!(world.relation_status(1, target), RelationStatus::Allied);
    let mut snap = world.snapshot();
    snap.tick = world.relation_record(1, target).unwrap().cooldown_until;
    world = Simulation::restore(snap).unwrap();
    assert_eq!(
        world.civic_expected_target(1, CivilizationChoice::Betray),
        Some(target)
    );
    let before = world.snapshot();
    assert_eq!(
        scheduler.complete(
            &mut world,
            request.ticket,
            100,
            r#"{"action":"civilization","choice":"betray"}"#
        ),
        Err(ScheduleError::Stale)
    );
    assert_eq!(world.snapshot(), before);
    assert!(scheduler.take_immediate_events().is_empty());
}

#[test]
fn slow_backend_compaction_reduces_history_bytes_but_retains_all_other_facts() {
    use genesis_ai::PerformancePreset;
    let mut w = Simulation::valley_demo().unwrap();
    for _ in 0..240 {
        w.step();
    }
    let mut s = configured(&[(AgentId::Tribe(1), "a")]);
    s.set_backend_capacity("a", "shared".into(), 1);
    s.set_backend_capacity("b", "shared".into(), 1);
    s.observe_backend_latency("a", "shared", 11_551);
    assert_eq!(s.backend_latency("b"), Some(11_551));
    assert_eq!(s.backend_latency("unknown"), None);
    let req = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    let old = req.observation.wire_json(PerformancePreset::High).unwrap();
    let new = req
        .observation
        .wire_json_for_backend(PerformancePreset::High)
        .unwrap();
    assert!(new.len() < old.len(), "{} vs {}", new.len(), old.len());
    let mut expected: serde_json::Value = serde_json::from_str(&old).unwrap();
    for key in ["recent_councils", "recent_crises"] {
        expected["valley"][key].as_array_mut().unwrap().truncate(2);
    }
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&new).unwrap(),
        expected
    );
    assert_eq!(
        req.observation.wire_json(PerformancePreset::High).unwrap(),
        old
    );
}

#[test]
fn directed_request_exposes_only_actual_preselected_targets() {
    use genesis_ai::Proposal;
    use genesis_core::CivilizationChoice::*;
    let w = Simulation::civilization_demo().unwrap();
    let mut s = configured(&[(AgentId::Tribe(1), "one")]);
    s.set_backend_capacity("one", "service".into(), 1);
    let r = s.poll_with_backend_reservations(&w, 0, &[]).pop().unwrap();
    let actual = r.directed_targets_json();
    let expected: serde_json::Map<String, serde_json::Value> = [
        (Trade, "trade"),
        (Pact, "pact"),
        (Betray, "betray"),
        (Peace, "peace"),
        (DeclareWar, "declare_war"),
    ]
    .into_iter()
    .filter_map(|(choice, name)| {
        w.civic_expected_target(1, choice)
            .map(|id| (name.to_owned(), serde_json::json!(id)))
    })
    .collect();
    assert!(!expected.is_empty());
    assert_eq!(actual, serde_json::Value::Object(expected.clone()));
    // The wire still rejects a provider-supplied ID. Host evidence does not
    // expand model action authority.
    assert_eq!(
        Proposal::parse(r#"{"action":"civilization","choice":"pact","target":2}"#),
        Err(ScheduleError::InvalidProposal)
    );
    let mut legacy = configured(&[(AgentId::Tribe(1), "one")]);
    assert_eq!(
        legacy.poll(&w, 0).pop().unwrap().directed_targets_json(),
        serde_json::Value::Object(expected)
    );
}

#[test]
fn profile_removal_cancels_only_exact_owned_pending_receipts_after_reassignment() {
    use genesis_core::Command;
    let mut world = Simulation::civilization_demo().unwrap();
    let a = AgentId::Tribe(1);
    let b = AgentId::Tribe(2);
    let c = AgentId::Tribe(3);
    let mut scheduler = configured(&[(a, "remove_me"), (b, "keep_me"), (c, "remove_me")]);
    scheduler.set_backend_capacity("remove_me", "shared".into(), 2);
    scheduler.set_backend_capacity("keep_me", "shared".into(), 2);
    let requests = scheduler.poll_with_backend_reservations(&world, 0, &[]);
    assert_eq!(requests.len(), 2);
    for request in &requests {
        scheduler
            .complete(
                &mut world,
                request.ticket,
                1,
                r#"{"action":"build","building":"workshop"}"#,
            )
            .unwrap();
    }
    let old = requests
        .iter()
        .find(|r| r.agent == a)
        .unwrap()
        .ticket
        .serial;
    let keep = requests
        .iter()
        .find(|r| r.agent == b)
        .unwrap()
        .ticket
        .serial;
    let mut replacement = AgentConfig::local(a);
    replacement.profile = "keep_me".into();
    scheduler
        .configure_with_timing(replacement, DecisionTiming::LlamaCpp)
        .unwrap();
    world
        .queue(Command::SetCombatEnabled { enabled: true })
        .unwrap();
    let before = world.snapshot();
    let preview = scheduler.profile_removal_snapshot("remove_me");
    assert_eq!(preview.actors, vec![c]);
    assert_eq!(preview.pending_serials, vec![old]);
    assert!(preview.physical_flights.is_empty());
    assert_eq!(preview.assignments.len(), 1);
    assert_eq!(preview.assignments[0].0, c);
    assert!(preview.queued_actors.is_empty());
    scheduler.trigger(c).unwrap();
    assert_eq!(
        scheduler
            .profile_removal_snapshot("remove_me")
            .queued_actors,
        vec![c]
    );
    assert_eq!(scheduler.revoke_profile(&mut world, "remove_me"), vec![c]);
    assert_eq!(scheduler.assigned_profile(a), Some("keep_me"));
    assert_eq!(scheduler.assigned_profile(b), Some("keep_me"));
    assert!(scheduler.assigned_profile(c).is_none_or(|p| p == "local"));
    let after = world.snapshot();
    assert_eq!(after.pending, before.pending.into_iter().filter(|command| !matches!(command, Command::ModelProposal { serial, .. } if *serial == old)).collect::<Vec<_>>());
    assert!(after.pending.iter().any(
        |command| matches!(command, Command::ModelProposal { serial, .. } if *serial == keep)
    ));
    let events = world.step();
    let applied = events
        .iter()
        .find_map(|event| match event.kind {
            genesis_core::EventKind::ModelResolved { serial, applied } if serial == keep => {
                Some(applied)
            }
            _ => None,
        })
        .expect("unrelated native proposal must resolve");
    scheduler.notify_events(&world, &events);
    assert!(scheduler.public_reports().iter().any(|r| r.agent == b
        && r.decision_id.is_some_and(|id| id.value() == keep)
        && r.outcome
            == if applied {
                PublicOutcome::Executed
            } else {
                PublicOutcome::Rejected
            }));
    assert!(!scheduler
        .public_reports()
        .iter()
        .any(|r| r.agent == a && r.outcome == PublicOutcome::Executed));
    assert_eq!(scheduler.profile_attempts("remove_me"), 1);
}

#[test]
fn profile_removal_keeps_old_physical_alias_lease_and_new_assignment_safe() {
    let mut world = Simulation::civilization_demo().unwrap();
    let a = AgentId::Tribe(1);
    let b = AgentId::Tribe(2);
    let mut scheduler = configured(&[(a, "remove_me"), (b, "keep_me")]);
    scheduler.set_backend_capacity("remove_me", "shared".into(), 1);
    scheduler.set_backend_capacity("keep_me", "shared".into(), 1);
    let old = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    assert_eq!(old.agent, a);
    let mut replacement = AgentConfig::local(a);
    replacement.profile = "keep_me".into();
    scheduler
        .configure_with_timing(replacement, DecisionTiming::LlamaCpp)
        .unwrap();
    let preview = scheduler.profile_removal_snapshot("remove_me");
    assert!(preview.actors.is_empty());
    assert_eq!(preview.physical_flights, vec![old.ticket]);
    assert!(scheduler.revoke_profile(&mut world, "remove_me").is_empty());
    assert_eq!(scheduler.assigned_profile(a), Some("keep_me"));
    assert_eq!(scheduler.backend_for_profile("keep_me"), Some("shared"));
    assert_eq!(scheduler.physical_workers(), 1);
    assert!(!scheduler.backend_has_capacity("keep_me", &[]));
    scheduler.set_backend_capacity("remove_me", "shared".into(), 1);
    let mut restored = AgentConfig::local(a);
    restored.profile = "remove_me".into();
    scheduler
        .configure_with_timing(restored, DecisionTiming::LlamaCpp)
        .unwrap();
    assert!(scheduler
        .poll_with_backend_reservations(&world, 1, &[])
        .is_empty());
    assert_eq!(
        scheduler.complete(&mut world, old.ticket, 2, r#"{"action":"wait"}"#),
        Err(ScheduleError::UnknownTicket)
    );
    assert!(scheduler.backend_has_capacity("keep_me", &[]));
    assert_eq!(scheduler.profile_attempts("remove_me"), 1);
    assert_eq!(scheduler.total_attempts(), 1);
    assert_eq!(
        scheduler
            .public_agents()
            .iter()
            .find(|p| p.id == a)
            .unwrap()
            .limited_attempts,
        1
    );
    assert!(scheduler
        .profile_removal_snapshot("remove_me")
        .physical_flights
        .is_empty());
}

#[test]
fn profile_removal_fails_closed_for_orphan_native_receipts_after_world_reset_or_load() {
    let mut world = Simulation::civilization_demo().unwrap();
    let a = AgentId::Tribe(1);
    let mut scheduler = configured(&[(a, "one")]);
    scheduler.set_backend_capacity("one", "shared".into(), 1);
    let old = scheduler
        .poll_with_backend_reservations(&world, 0, &[])
        .pop()
        .unwrap();
    scheduler
        .complete(
            &mut world,
            old.ticket,
            1,
            r#"{"action":"build","building":"workshop"}"#,
        )
        .unwrap();
    assert!(scheduler.profile_removal_safe(&world));
    let before = world.snapshot();
    assert_eq!(world.pending_model_serials(), vec![old.ticket.serial]);
    let mut restored_world = Simulation::restore(before.clone()).unwrap();
    let mut restored_scheduler = configured(&[(a, "one")]);
    assert!(!restored_scheduler.profile_removal_safe(&restored_world));
    assert!(restored_scheduler
        .revoke_profile(&mut restored_world, "one")
        .is_empty());
    assert_eq!(restored_world.snapshot(), before);
    assert_eq!(restored_scheduler.assigned_profile(a), Some("one"));

    scheduler.clear_world();
    let mut config = AgentConfig::local(a);
    config.profile = "one".into();
    scheduler.configure(config).unwrap();
    assert!(!scheduler.profile_removal_safe(&world));
    assert!(scheduler.revoke_profile(&mut world, "one").is_empty());
    assert_eq!(world.snapshot(), before);
    assert_eq!(scheduler.assigned_profile(a), Some("one"));
}
