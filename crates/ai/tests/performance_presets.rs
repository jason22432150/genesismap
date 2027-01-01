use genesis_ai::{AgentConfig, AgentId, PerformancePreset, Scheduler};
use genesis_core::Simulation;
fn fixture() -> Simulation {
    Simulation::civilization_demo().unwrap()
}
fn scheduler(world: &Simulation) -> Scheduler {
    let mut s = Scheduler::new();
    for r in world.residents().iter().take(4) {
        let mut config = AgentConfig::local(AgentId::Resident(r.id));
        config.profile = "mock".into();
        s.configure(config).unwrap();
    }
    s
}
#[test]
fn physical_limit_changes_without_revocation_or_billing() {
    let mut w = fixture();
    let mut s = scheduler(&w);
    assert_eq!(s.performance_preset(), PerformancePreset::High);
    let requests = s.poll(&w, 0);
    assert_eq!(requests.len(), 4);
    s.set_performance_preset(PerformancePreset::Low);
    assert_eq!(s.total_attempts(), 4);
    assert!(s.poll(&w, 1).is_empty());
    for request in requests {
        assert!(s
            .complete(&mut w, request.ticket, 2, r#"{"action":"wait"}"#)
            .is_ok());
    }
    assert_eq!(s.total_attempts(), 4);
    let id = AgentId::Resident(w.residents()[0].id);
    s.trigger(id).unwrap();
    assert!(s.poll_with_reserved_workers(&w, 300, 1).is_empty());
    assert_eq!(s.poll(&w, 300).len(), 1);
}
#[test]
fn low_only_real_pressure_or_manual_and_no_automatic_resident() {
    let mut w = fixture();
    let mut s = scheduler(&w);
    let mut c = AgentConfig::local(AgentId::Tribe(1));
    c.profile = "mock".into();
    s.configure(c).unwrap();
    s.set_performance_preset(PerformancePreset::Low);
    assert!(s.poll(&w, 0).is_empty());
    let mut snap = w.snapshot();
    snap.tribes[0].economy.stock.food = 0;
    for r in &mut snap.entities {
        if r.tribe_id == Some(1) {
            r.hunger = 80;
            r.food = 0;
        }
    }
    w = Simulation::restore(snap).unwrap();
    let r = s.poll(&w, 300);
    assert_eq!(r.len(), 1);
    assert_eq!(r[0].agent, AgentId::Tribe(1));
    assert!(s
        .complete(&mut w, r[0].ticket, 301, r#"{"action":"wait"}"#)
        .is_ok());
    assert!(s.poll(&w, 600).is_empty());
    let id = AgentId::Resident(w.residents()[0].id);
    s.trigger(id).unwrap();
    assert_eq!(s.poll(&w, 600)[0].agent, id);
}
#[test]
fn healthy_valley_low_continues_native_without_model() {
    let mut w = Simulation::valley_demo().unwrap();
    let mut s = Scheduler::new();
    s.set_performance_preset(PerformancePreset::Low);
    for id in 1..=2 {
        let mut c = AgentConfig::local(AgentId::Tribe(id));
        c.profile = "mock".into();
        s.configure(c).unwrap();
    }
    assert!(s.poll(&w, 0).is_empty());
    for _ in 0..60 {
        w.step();
    }
    assert!(!w.valley().unwrap().history.is_empty());
}

#[test]
fn presets_have_exact_policy_and_share_learning_reservation() {
    for (index, name, cap, timer, period, tokens, context) in [
        (0, "low", 1, 8, 120, 96, [2048, 4096]),
        (1, "balanced", 2, 16, 60, 128, [4096, 8192]),
        (2, "high", 4, 32, 30, 128, [8192, 16384]),
    ] {
        let p = PerformancePreset::from_index(index).unwrap();
        assert_eq!(
            (
                p.index(),
                p.as_str(),
                p.max_in_flight(),
                p.timer_budget_ms(),
                p.default_period_ticks(),
                p.output_tokens(),
                p.context_hint()
            ),
            (index, name, cap, timer, period, tokens, context)
        );
    }
    assert!(PerformancePreset::from_index(-1).is_none());
    assert!(PerformancePreset::from_index(3).is_none());
    let w = fixture();
    let mut s = scheduler(&w);
    s.set_performance_preset(PerformancePreset::Balanced);
    assert_eq!(s.poll_with_reserved_workers(&w, 0, 1).len(), 1);
    assert_eq!(s.physical_workers(), 1);
    assert!(s.poll_with_reserved_workers(&w, 1, 1).is_empty());
    assert_eq!(s.poll(&w, 1).len(), 1);
}

#[test]
fn wire_compacts_history_without_changing_current_valley_facts() {
    let mut w = Simulation::valley_demo().unwrap();
    for _ in 0..240 {
        w.step();
    }
    let mut s = Scheduler::new();
    let mut c = AgentConfig::local(AgentId::Tribe(1));
    c.profile = "mock".into();
    s.configure(c).unwrap();
    let request = s.poll(&w, 0).pop().unwrap();
    let full = serde_json::to_value(&request.observation).unwrap();
    let high: serde_json::Value = serde_json::from_str(
        &request
            .observation
            .wire_json(PerformancePreset::High)
            .unwrap(),
    )
    .unwrap();
    assert_eq!(full, high);
    assert!(full["valley"]["recent_councils"].as_array().unwrap().len() >= 3);
    for (preset, limit) in [
        (PerformancePreset::Low, 2),
        (PerformancePreset::Balanced, 3),
    ] {
        let actual: serde_json::Value =
            serde_json::from_str(&request.observation.wire_json(preset).unwrap()).unwrap();
        let mut expected = full.clone();
        for key in ["recent_councils", "recent_crises"] {
            expected["valley"][key]
                .as_array_mut()
                .unwrap()
                .truncate(limit);
        }
        assert_eq!(actual, expected);
        assert_ne!(actual, full);
    }
    // Raw observation remains intact for stale-world/action validation.
    assert_eq!(serde_json::to_value(&request.observation).unwrap(), full);
}

#[test]
fn low_founding_uses_native_event_but_birth_does_not_requeue() {
    use genesis_core::{
        Command, EditArea, EditOperation, Event, EventKind, MapEdit, Species, Terrain,
    };
    let mut w = Simulation::with_dimensions(57, 8, 8).unwrap();
    w.edit(MapEdit {
        area: EditArea::Brush {
            x: 3,
            y: 3,
            radius: 0,
        },
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    let mut s = Scheduler::new();
    let mut c = AgentConfig::local(AgentId::Tribe(1));
    c.profile = "mock".into();
    c.period_ticks = 10;
    s.configure(c).unwrap();
    // Native founder event is queued under the historical high policy.
    w.queue(Command::FoundTribe {
        species: Species::Human,
        count: 1,
        x: 3,
        y: 3,
    })
    .unwrap();
    let events = w.step();
    assert!(events
        .iter()
        .any(|e| matches!(e.kind, EventKind::TribeFounded { id: 1, .. })));
    s.notify_events(&w, &events);
    s.set_performance_preset(PerformancePreset::Low);
    let request = s.poll(&w, 0).pop().unwrap();
    assert!(s
        .complete(&mut w, request.ticket, 1, r#"{"action":"wait"}"#)
        .is_ok());
    // Exercise the lifecycle input classification with a synthetic Born
    // record naming the real resident: it cannot create an automatic call.
    let birth = Event {
        tick: w.tick(),
        kind: EventKind::Born {
            id: w.residents()[0].id,
            parent: 1,
            other_parent: 1,
        },
    };
    s.notify_events(&w, &[birth]);
    assert!(s.poll(&w, 500).is_empty());
    assert_eq!(s.total_attempts(), 1);
}
