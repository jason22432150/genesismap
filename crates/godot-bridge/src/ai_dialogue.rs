//! Bounded public, in-memory dialogue observation; never mutates the game or schedules inference.

#[cfg(test)]
mod tests {
    use super::*;
    use genesis_core::{Command, EditArea, EditOperation, MapEdit, Rect, Species, Terrain};

    fn fixture(population: u16) -> Simulation {
        let mut sim = Simulation::new(42);
        sim.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 127,
                y1: 63,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        for n in 0..population / 50 {
            sim.queue(Command::FoundTribe {
                species: Species::Human,
                count: 50,
                x: 4 + u32::from(n % 8) * 14,
                y: 6 + u32::from(n / 8) * 18,
            })
            .unwrap();
        }
        sim.step();
        assert_eq!(sim.population(), usize::from(population));
        sim
    }

    #[test]
    fn native_dialogue_is_bounded_deterministic_and_observational() {
        for population in [100, 500, 1000] {
            let mut sim = fixture(population);
            let mut a = DialogueLedger::default();
            let mut b = DialogueLedger::default();
            assert!(!a.enabled());
            a.set_enabled(true);
            b.set_enabled(true);
            for _ in 0..720 {
                let events = sim.step();
                let before = sim.snapshot();
                a.observe_native(&sim, &events);
                b.observe_native(&sim, &events);
                assert_eq!(before, sim.snapshot());
                for group in &a.groups {
                    assert!(group.turns.len() <= MAX_TURNS && group.events.len() <= MAX_EVENTS);
                    let mut seen_zh = BTreeSet::new();
                    let mut seen_en = BTreeSet::new();
                    for turn in &group.turns {
                        assert!(
                            seen_zh.insert((turn.speaker, &turn.text_zh)),
                            "repeated native speech: {}",
                            turn.text_zh
                        );
                        assert!(
                            seen_en.insert((turn.speaker, &turn.text_en)),
                            "repeated native speech: {}",
                            turn.text_en
                        );
                    }
                }
            }
            assert_eq!(a.view(), b.view());
            let view: Value = serde_json::from_str(&a.view()).unwrap();
            let groups = view["groups"].as_array().unwrap();
            assert!(!groups.is_empty());
            assert!(groups.len() <= MAX_GROUPS);
            assert!(groups
                .iter()
                .any(|g| g["turns"].as_array().unwrap().len() >= 2));
            a.clear_world();
            assert!(a.enabled());
            assert!(serde_json::from_str::<Value>(&a.view()).unwrap()["groups"]
                .as_array()
                .unwrap()
                .is_empty());
        }
    }

    #[test]
    fn resident_conversation_unfolds_across_ticks_and_uses_current_facts() {
        let mut snapshot = fixture(100).snapshot();
        for resident in &mut snapshot.entities {
            resident.hunger = 10;
            resident.energy = 85;
            resident.activity = genesis_core::Activity::Idle;
        }
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        snapshot.tick = DIALOGUE_INTERVAL;
        let sim = Simulation::restore(snapshot.clone()).unwrap();
        ledger.observe_native(&sim, &[]);
        let pair = ledger
            .groups
            .iter()
            .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
            .unwrap()
            .pair;
        // The opening is not an entire conversation emitted in one tick.
        assert_eq!(
            ledger
                .groups
                .iter()
                .find(|g| g.pair == pair)
                .unwrap()
                .turns
                .len(),
            1
        );
        for tick in DIALOGUE_INTERVAL + 1..DIALOGUE_INTERVAL + 48 {
            snapshot.tick = tick;
            for resident in &mut snapshot.entities {
                resident.energy = 80 + (tick % 5) as u16;
            }
            let sim = Simulation::restore(snapshot.clone()).unwrap();
            ledger.observe_native(&sim, &[]);
            let group = ledger.groups.iter().find(|g| g.pair == pair).unwrap();
            if let Some(turn) = group.turns.back().filter(|t| t.tick == tick) {
                let actual = sim
                    .residents()
                    .into_iter()
                    .find(|r| r.id == turn.speaker.subject())
                    .unwrap();
                assert_eq!(
                    turn.facts.as_ref().unwrap()["actor"]["energy"],
                    actual.energy
                );
            }
            assert_eq!(sim.snapshot(), snapshot);
        }
        let turns = &ledger.groups.iter().find(|g| g.pair == pair).unwrap().turns;
        assert!((3..=8).contains(&turns.len()), "turn count {}", turns.len());
        for (left, right) in turns.iter().zip(turns.iter().skip(1)) {
            assert_ne!(left.speaker, right.speaker);
            assert!((2..=4).contains(&(right.tick - left.tick)));
        }
        assert_eq!(
            turns
                .iter()
                .map(|t| &t.text_zh)
                .collect::<BTreeSet<_>>()
                .len(),
            turns.len()
        );
        assert_eq!(
            turns
                .iter()
                .map(|t| &t.text_en)
                .collect::<BTreeSet<_>>()
                .len(),
            turns.len()
        );
    }

    #[test]
    fn resident_conversation_stops_on_departure_and_urgent_change() {
        for urgent in [false, true] {
            let mut snapshot = fixture(100).snapshot();
            for resident in &mut snapshot.entities {
                resident.hunger = 10;
                resident.energy = 85;
            }
            snapshot.tick = DIALOGUE_INTERVAL;
            let mut ledger = DialogueLedger::default();
            ledger.set_enabled(true);
            ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            let pair = ledger
                .groups
                .iter()
                .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
                .unwrap()
                .pair;
            let peer = snapshot
                .entities
                .iter_mut()
                .find(|r| r.id == pair.second.subject())
                .unwrap();
            if urgent {
                peer.food = 0;
                peer.hunger = 90;
            } else {
                peer.x = 120;
                peer.y = 60;
                peer.nav = Default::default();
            }
            for tick in DIALOGUE_INTERVAL + 1..DIALOGUE_INTERVAL + 12 {
                snapshot.tick = tick;
                ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            }
            assert_eq!(
                ledger
                    .groups
                    .iter()
                    .find(|g| g.pair == pair)
                    .unwrap()
                    .turns
                    .len(),
                1
            );
            ledger.clear_world();
            assert!(ledger.groups.is_empty());
            for tick in DIALOGUE_INTERVAL + 1..DIALOGUE_INTERVAL + 12 {
                snapshot.tick = tick;
                ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            }
            assert!(
                ledger.groups.is_empty(),
                "old conversation resumed after reset"
            );
        }
    }

    #[test]
    fn transient_interruption_before_due_tick_never_resumes_old_conversation() {
        for urgent in [false, true] {
            let mut snapshot = fixture(100).snapshot();
            for resident in &mut snapshot.entities {
                resident.hunger = 10;
                resident.energy = 85;
                resident.activity = genesis_core::Activity::Idle;
            }
            snapshot.tick = DIALOGUE_INTERVAL;
            let mut ledger = DialogueLedger::default();
            ledger.set_enabled(true);
            ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            let active = ledger.resident_conversation.unwrap();
            let mut changed = snapshot.clone();
            changed.tick += 1;
            assert!(changed.tick < active.due);
            let peer = changed
                .entities
                .iter_mut()
                .find(|r| r.id == active.pair.second.subject())
                .unwrap();
            if urgent {
                peer.food = 0;
                peer.hunger = 95;
            } else {
                peer.x = 120;
                peer.y = 60;
                peer.nav = Default::default();
            }
            ledger.observe_native(&Simulation::restore(changed).unwrap(), &[]);
            assert!(
                ledger.resident_conversation.is_none(),
                "unsafe non-due Tick must cancel immediately"
            );
            for tick in DIALOGUE_INTERVAL + 2..DIALOGUE_INTERVAL + 12 {
                snapshot.tick = tick;
                ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            }
            assert_eq!(
                ledger
                    .groups
                    .iter()
                    .find(|g| g.pair == active.pair)
                    .unwrap()
                    .turns
                    .len(),
                1,
                "old turn resumed after peer recovered"
            );
        }
    }

    #[test]
    fn native_group_pressure_never_evicts_an_exact_queued_model_receipt() {
        let sim = fixture(100);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let actor = AgentId::Resident(sim.residents()[0].id);
        let context = ledger.context(&sim, actor, 4).unwrap();
        let pair = Pair::parse(&context.key).unwrap();
        ledger.record_model(
            &sim,
            &context.key,
            Ticket {
                serial: 77,
                revision: 1,
                agent: actor,
            },
            "discuss",
            "Queued actual reply.",
            "wait",
            "queued",
            None,
            Some(&context.input),
        );
        assert_eq!(ledger.groups[0].turns[0].serial, Some(77));
        // More than the full group cap of independent ambient observations.
        for n in 0..MAX_GROUPS + 8 {
            let first = AgentId::Resident(1001 + n as u64 * 2);
            let next = Pair::new(first, AgentId::Resident(first.subject() + 1)).unwrap();
            ledger.native_turn(
                next,
                first,
                sim.tick(),
                "greet",
                ("你好".into(), "Hello".into()),
                None,
            );
        }
        assert_eq!(ledger.groups.len(), MAX_GROUPS);
        let preserved = ledger
            .groups
            .iter()
            .find(|g| g.pair == pair)
            .expect("queued model group was evicted");
        assert!(preserved
            .turns
            .iter()
            .any(|turn| turn.serial == Some(77) && turn.status == "queued"));
        ledger.cancel_profile_work(&[77]);
        let preserved = ledger.groups.iter().find(|g| g.pair == pair).unwrap();
        assert!(preserved
            .turns
            .iter()
            .any(|turn| turn.serial == Some(77) && turn.status == "cancelled"));
    }

    #[test]
    fn full_queued_ledger_rejects_new_admission_until_receipt_is_terminal() {
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for n in 0..MAX_GROUPS {
            let first = AgentId::Resident(1 + n as u64 * 2);
            let pair = Pair::new(first, AgentId::Resident(first.subject() + 1)).unwrap();
            assert!(ledger.group(pair, true).unwrap().push(Turn {
                end_reason: None,
                generation: None,
                speaker: first,
                tick: 1,
                intent: "discuss".into(),
                text_zh: "實際測試".into(),
                text_en: "Actual fixture".into(),
                proposal: String::new(),
                status: "queued".into(),
                error: None,
                id: format!("model:{n}"),
                serial: Some(n as u64 + 1),
                facts: None,
            }));
        }
        let first = AgentId::Resident(1001);
        let pair = Pair::new(first, AgentId::Resident(1002)).unwrap();
        assert!(ledger.group(pair, false).is_none());
        assert!(ledger.group(pair, true).is_none());
        ledger.cancel_profile_work(&[1]);
        assert!(
            ledger.group(pair, false).is_none(),
            "native should not evict actual completed model group"
        );
        assert!(
            ledger.group(pair, true).is_some(),
            "actual model may replace oldest completed group"
        );
        assert_eq!(ledger.groups.len(), MAX_GROUPS);
        for serial in 2..=MAX_GROUPS as u64 {
            assert!(ledger
                .groups
                .iter()
                .flat_map(|g| &g.turns)
                .any(|turn| turn.serial == Some(serial) && turn.status == "queued"));
        }
    }

    #[test]
    fn exact_resident_read_scales_without_sorting_or_mutation() {
        for population in [100, 500, 1000] {
            let sim = fixture(population);
            let snapshot = sim.snapshot();
            let first = snapshot.entities[0].id;
            let last = snapshot.entities.last().unwrap().id;
            let start = std::time::Instant::now();
            for _ in 0..500 {
                let pair = std::hint::black_box(sim.resident_pair(last, first)).unwrap();
                assert_eq!((pair.0.id, pair.1.id), (last, first));
            }
            println!(
                "GENESIS_DIALOGUE_PAIR_METRIC residents={population} reads=500 ms={:.3}",
                start.elapsed().as_secs_f64() * 1000.0
            );
            assert!(sim.resident_pair(first, first).is_none());
            assert!(sim.resident_pair(first, u64::MAX).is_none());
            assert_eq!(sim.snapshot(), snapshot);
        }
    }

    #[test]
    fn resident_native_lengths_and_wording_vary_without_invented_aid() {
        let mut snapshot = fixture(100).snapshot();
        for resident in &mut snapshot.entities {
            resident.hunger = 10;
            resident.energy = 85;
            resident.activity = genesis_core::Activity::Idle;
            resident.food = 4;
        }
        let mut counts = BTreeSet::new();
        let mut opening_words = BTreeSet::new();
        for initial in (12..=144).step_by(12) {
            // Same fixture, different actual sampled resident and phase seed.
            snapshot.tick = initial;
            let mut ledger = DialogueLedger::default();
            ledger.set_enabled(true);
            ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            let pair = ledger
                .groups
                .iter()
                .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
                .unwrap()
                .pair;
            for tick in initial + 1..initial + 36 {
                snapshot.tick = tick;
                ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
            }
            let turns = &ledger.groups.iter().find(|g| g.pair == pair).unwrap().turns;
            assert!((3..=8).contains(&turns.len()));
            counts.insert(turns.len());
            opening_words.insert(turns[0].text_zh.clone());
        }
        assert!(counts.len() > 1, "same length for every session");
        assert!(opening_words.len() > 1, "same greeting for every session");

        snapshot.tick = DIALOGUE_INTERVAL;
        let actor = snapshot.entities[1].id;
        snapshot.entities[1].food = 0;
        snapshot.entities[1].hunger = 80;
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for tick in DIALOGUE_INTERVAL..DIALOGUE_INTERVAL + 36 {
            snapshot.tick = tick;
            let sim = Simulation::restore(snapshot.clone()).unwrap();
            ledger.observe_native(&sim, &[]);
            assert_eq!(sim.snapshot(), snapshot);
        }
        let group = ledger
            .groups
            .iter()
            .find(|g| g.pair.peer(AgentId::Resident(actor)).is_some())
            .unwrap();
        assert_eq!(group.turns[0].intent, "ask_aid");
        assert_eq!(
            group.turns[0].facts.as_ref().unwrap()["actor"]["carried_food"],
            0
        );
        assert!(group.turns[1].text_zh.contains("吃的") || group.turns[1].text_zh.contains("食物"));
        assert!(
            group.turns[1].facts.as_ref().unwrap()["actor"]["carried_food"]
                .as_u64()
                .unwrap()
                > 0
        );
        assert!((3..=8).contains(&group.turns.len()));
        assert!(group.turns.iter().all(|turn| turn.serial.is_none()
            && turn.proposal.is_empty()
            && turn.status == "native_observation"));
    }

    #[test]
    fn work_topic_requires_actual_work_activity_and_records_current_fact() {
        let mut snapshot = fixture(100).snapshot();
        snapshot.tick = DIALOGUE_INTERVAL;
        for resident in &mut snapshot.entities {
            resident.hunger = 10;
            resident.energy = 85;
            resident.activity = genesis_core::Activity::Idle;
        }
        let actor = snapshot.entities[1].id;
        snapshot.entities[1].activity = genesis_core::Activity::Working;
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let sim = Simulation::restore(snapshot.clone()).unwrap();
        ledger.observe_native(&sim, &[]);
        let group = ledger
            .groups
            .iter()
            .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
            .unwrap();
        let turn = &group.turns[0];
        assert_eq!(turn.speaker.subject(), actor);
        assert_eq!(turn.intent, "share_news");
        assert_eq!(turn.facts.as_ref().unwrap()["actor"]["activity"], "working");
        assert!(turn.text_zh.contains("忙") || turn.text_zh.contains("活"));
        assert_eq!(sim.snapshot(), snapshot);
        snapshot.entities[1].activity = genesis_core::Activity::Idle;
        let mut other = DialogueLedger::default();
        other.set_enabled(true);
        other.observe_native(&Simulation::restore(snapshot).unwrap(), &[]);
        let turn = &other
            .groups
            .iter()
            .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
            .unwrap()
            .turns[0];
        assert_eq!(turn.intent, "greet");
        assert_eq!(turn.facts.as_ref().unwrap()["actor"]["activity"], "idle");
    }

    #[test]
    fn actual_model_turn_interrupts_native_without_fabricating_a_reply() {
        let mut snapshot = fixture(100).snapshot();
        for resident in &mut snapshot.entities {
            resident.hunger = 10;
            resident.energy = 85;
            resident.activity = genesis_core::Activity::Idle;
        }
        snapshot.tick = DIALOGUE_INTERVAL;
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
        let pair = ledger
            .groups
            .iter()
            .find(|g| matches!(g.pair.first, AgentId::Resident(_)))
            .unwrap()
            .pair;
        snapshot.tick += 1;
        let sim = Simulation::restore(snapshot.clone()).unwrap();
        ledger.record_model(
            &sim,
            &pair.key(),
            Ticket {
                serial: 23,
                revision: 1,
                agent: pair.second,
            },
            "discuss",
            "A real fixture reply.",
            "wait",
            "accepted",
            None,
            None,
        );
        for tick in DIALOGUE_INTERVAL + 2..DIALOGUE_INTERVAL + 12 {
            snapshot.tick = tick;
            ledger.observe_native(&Simulation::restore(snapshot.clone()).unwrap(), &[]);
        }
        let turns = &ledger.groups.iter().find(|g| g.pair == pair).unwrap().turns;
        assert_eq!(turns.len(), 2);
        assert!(turns[0].serial.is_none());
        assert_eq!(turns[1].serial, Some(23));
        assert_eq!(turns[1].text_en, "A real fixture reply.");
        assert!(ledger.resident_conversation.is_none());
    }

    #[test]
    fn well_fed_neighbours_greet_and_context_changes_do_not_replay_recent_sentences() {
        let mut snapshot = fixture(100).snapshot();
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for (sample, tick) in (12..=240).step_by(12).enumerate() {
            snapshot.tick = tick;
            for tribe in &mut snapshot.tribes {
                tribe.economy.stock.food = if sample % 2 == 0 { 8 } else { 0 };
            }
            let sim = Simulation::restore(snapshot.clone()).unwrap();
            ledger.observe_native(&sim, &[]);
        }
        let group = ledger
            .groups
            .iter()
            .find(|g| g.pair.key() == "tribe:1:2")
            .unwrap();
        let first = group.turns.front().unwrap();
        assert_eq!(first.intent, "greet");
        assert!(!first.text_zh.contains("糧食") && !first.text_en.contains("food"));
        assert!(group.turns.iter().any(|t| t.intent == "ask_aid"));
        let mut seen_zh = BTreeSet::new();
        let mut seen_en = BTreeSet::new();
        for turn in &group.turns {
            assert!(seen_zh.insert((turn.speaker, &turn.text_zh)));
            assert!(seen_en.insert((turn.speaker, &turn.text_en)));
        }
    }

    #[test]
    fn stable_tribe_context_is_not_a_repeating_food_conversation() {
        let mut snapshot = fixture(100).snapshot();
        for tribe in &mut snapshot.tribes {
            tribe.economy.stock.food = 0;
        }
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for tick in (12..=240).step_by(12) {
            snapshot.tick = tick;
            let sim = Simulation::restore(snapshot.clone()).unwrap();
            ledger.observe_native(&sim, &[]);
            assert_eq!(sim.snapshot(), snapshot);
        }
        let pair = Pair::new(AgentId::Tribe(1), AgentId::Tribe(2)).unwrap();
        let group = ledger
            .groups
            .iter()
            .find(|group| group.pair == pair)
            .unwrap();
        assert_eq!(
            group.turns.len(),
            2,
            "unchanged shortage kept creating conversations"
        );
        assert!(group.turns.iter().any(|turn| turn.intent == "ask_aid"));
    }

    #[test]
    fn real_diplomatic_event_has_a_new_bilingual_topic() {
        let mut sim = fixture(100);
        while sim.tick() < 12 {
            sim.step();
        }
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        ledger.observe_native(&sim, &[]);
        let mut before = sim.snapshot();
        before.tick = 23;
        sim = Simulation::restore(before).unwrap();
        sim.queue(Command::Diplomacy {
            action: genesis_core::DiplomaticAction {
                actor: 1,
                target: 2,
                kind: genesis_core::DiplomaticKind::Pact,
            },
        })
        .unwrap();
        let events = sim.step();
        assert_eq!(
            sim.relation_status(1, 2),
            genesis_core::RelationStatus::Allied
        );
        let snapshot = sim.snapshot();
        ledger.observe_native(&sim, &events);
        assert_eq!(sim.snapshot(), snapshot);
        let group = ledger
            .groups
            .iter()
            .find(|g| g.pair.key() == "tribe:1:2")
            .unwrap();
        assert!(group
            .events
            .iter()
            .any(|v| v["text_zh"].as_str().unwrap().contains("同盟")));
        let latest = group.turns.back().unwrap();
        assert!(
            latest.text_zh.contains("同盟") && latest.text_en.contains("alliance"),
            "real relation change ignored in dialogue: {} / {}",
            latest.text_zh,
            latest.text_en
        );
        assert_eq!(
            latest.facts.as_ref().unwrap()["actor"]["relation"],
            "allied"
        );
    }

    #[test]
    fn native_speech_humanizes_real_state_and_keeps_numeric_evidence_separate() {
        let mut sim = fixture(150);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        while sim.tick() < DIALOGUE_INTERVAL {
            let events = sim.step();
            ledger.observe_native(&sim, &events);
        }
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        let groups = view["groups"].as_array().unwrap();
        assert!(groups.iter().any(|g| g["kind"] == "resident"));
        assert!(groups.iter().any(|g| g["kind"] == "tribe"));
        for group in groups {
            for turn in group["turns"].as_array().unwrap() {
                for lang in ["text_zh", "text_en"] {
                    let text = turn[lang].as_str().unwrap();
                    assert!(
                        !text.chars().any(|c| c.is_ascii_digit()),
                        "system numbers in spoken dialogue: {text}"
                    );
                }
                let facts = &turn["facts"]["actor"];
                assert_eq!(facts["id"], turn["speaker_id"]);
                if group["kind"] == "resident" {
                    let people = sim.residents();
                    let person = people
                        .iter()
                        .find(|r| Some(r.id) == facts["id"].as_u64())
                        .unwrap();
                    assert_eq!(facts["hunger"], person.hunger);
                    assert_eq!(facts["energy"], person.energy);
                    assert_eq!(facts["carried_food"], person.food);
                } else {
                    let tribes = sim.tribes();
                    let tribe = tribes
                        .iter()
                        .find(|t| Some(t.id) == facts["id"].as_u64())
                        .unwrap();
                    assert_eq!(facts["food_stock"], tribe.economy.stock.food);
                }
                assert_ne!(turn["facts"]["peer"]["id"], facts["id"]);
            }
        }
    }
    #[test]
    fn model_context_is_same_group_closed_intents_not_raw_speech() {
        let sim = fixture(150);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let actor = AgentId::Tribe(1);
        let mut ctx = ledger.context(&sim, actor, 4).unwrap();
        ctx.input["peer"]["private"] = json!("extra-secret-marker");
        ctx.input["previous_turns"] = json!([{"text":"raw-marker"}]);
        assert_eq!(ctx.key, "tribe:1:2");
        let ticket = Ticket {
            serial: 1,
            revision: 1,
            agent: actor,
        };
        ledger.record_model(
            &sim,
            &ctx.key,
            ticket,
            "discuss",
            "private-speech-marker",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
        );
        ledger.record_model(
            &sim,
            &ctx.key,
            ticket,
            "discuss",
            "duplicate-marker",
            "wait",
            "accepted",
            None,
            None,
        );
        let second = ledger.context(&sim, AgentId::Tribe(2), 4).unwrap();
        assert_eq!(second.key, ctx.key);
        assert!(second.input.to_string().contains("discuss"));
        assert!(!second.input.to_string().contains("private-speech-marker"));
        assert!(!ledger.view().contains("duplicate-marker"));
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(view["groups"][0]["turns"][0]["facts"]["actor"]["id"], 1);
        assert_eq!(view["groups"][0]["turns"][0]["facts"]["peer"]["id"], 2);
        assert!(!ledger.view().contains("extra-secret-marker"));
        assert!(!ledger.view().contains("raw-marker"));
        ledger.record_model(
            &sim,
            "tribe:2:3",
            ticket,
            "discuss",
            "bad-group",
            "wait",
            "accepted",
            None,
            None,
        );
        assert!(!ledger.view().contains("bad-group"));
        ledger.set_enabled(false);
        assert!(ledger.context(&sim, actor, 4).is_none());
        ledger.record_model(
            &sim,
            &ctx.key,
            Ticket {
                serial: 2,
                ..ticket
            },
            "discuss",
            "disabled-marker",
            "wait",
            "accepted",
            None,
            None,
        );
        assert!(!ledger.view().contains("disabled-marker"));
    }
    #[test]
    fn resident_model_turn_claim_blocks_duplicate_speaker_and_native_peer_replies() {
        let mut snap = fixture(100).snapshot();
        for r in &mut snap.entities {
            r.x = 4;
            r.y = 6;
            r.hunger = 10;
            r.energy = 90;
        }
        let sim = Simulation::restore(snap.clone()).unwrap();
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let actor = AgentId::Resident(1);
        let peer = AgentId::Resident(2);
        let ticket = Ticket {
            agent: actor,
            serial: 10,
            revision: 1,
        };
        let auth = std::collections::BTreeMap::from([(
            actor,
            ResidentAuthorization {
                assignment: 1,
                external: true,
                eligible: true,
            },
        )]);
        let ctx = ledger
            .claim_resident_context(&sim, ticket, 1, 0, &auth)
            .unwrap();
        assert_eq!(ctx.input["peer"]["id"], 2);
        assert!(ledger
            .claim_resident_context(
                &sim,
                Ticket {
                    serial: 11,
                    ..ticket
                },
                1,
                0,
                &auth
            )
            .is_none());
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            ticket,
            "greet",
            "Hi there.",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        assert!(ledger
            .claim_resident_context(
                &sim,
                Ticket {
                    serial: 12,
                    ..ticket
                },
                1,
                0,
                &auth
            )
            .is_none());
        for offset in 1..=4 {
            snap.tick = sim.tick() + offset;
            ledger.advance_model_residents(
                &Simulation::restore(snap.clone()).unwrap(),
                offset,
                &auth,
            );
        }
        let group = ledger
            .groups
            .iter()
            .find(|g| g.pair == Pair::new(actor, peer).unwrap())
            .unwrap();
        assert_eq!(group.turns.len(), 2);
        assert_eq!(group.turns[1].speaker, peer);
        assert!(group.turns[1].serial.is_none());
        assert_eq!(group.turns[1].facts.as_ref().unwrap()["actor"]["id"], 2);
    }

    fn colocated_residents() -> genesis_core::Snapshot {
        let mut snap = fixture(100).snapshot();
        for r in &mut snap.entities {
            r.x = 4;
            r.y = 6;
            r.hunger = 10;
            r.energy = 90;
            r.activity = genesis_core::Activity::Idle;
        }
        snap
    }

    #[test]
    fn model_residents_alternate_exact_ticket_and_typed_combat_outcome() {
        let snap = colocated_residents();
        let sim = Simulation::restore(snap).unwrap();
        let a = AgentId::Resident(1);
        let b = AgentId::Resident(2);
        let auth = BTreeMap::from([
            (
                a,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            ),
            (
                b,
                ResidentAuthorization {
                    assignment: 2,
                    external: true,
                    eligible: true,
                },
            ),
        ]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let ticket = Ticket {
            agent: a,
            serial: 1,
            revision: 1,
        };
        ledger.native_turn(
            Pair::new(a, b).unwrap(),
            a,
            sim.tick().saturating_sub(1),
            "argue",
            ("較早的爭論".into(), "Earlier disagreement".into()),
            None,
        );
        let ctx = ledger
            .claim_resident_context(&sim, ticket, 1, 0, &auth)
            .unwrap();
        let reply = Ticket {
            agent: b,
            serial: 2,
            revision: 2,
        };
        assert!(ledger
            .claim_resident_context(&sim, reply, 1, 0, &auth)
            .is_none());
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            ticket,
            "argue",
            "I disagree.",
            "wait",
            "queued",
            None,
            Some(&ctx.input),
            0,
        );
        let group = ledger.groups.front_mut().unwrap();
        assert_eq!(group.outcome_kind, "argument");
        // The action can fail independently of the already accepted public
        // speech. Preserve its exact semantic speaker and tick at history=1.
        group.turns.back_mut().unwrap().status = "rejected".into();
        let response = ledger
            .claim_resident_context(&sim, reply, 1, 1, &auth)
            .unwrap();
        assert_eq!(
            response.input["previous_turns"],
            json!([{"speaker_kind":"resident","speaker_id":1,"tick":sim.tick(),"intent":"argue"}])
        );
        assert_eq!(
            response.input["latest_peer_speech"],
            json!({"speaker_kind":"resident","speaker_id":1,"tick":sim.tick(),"intent":"argue","speech":"I disagree."})
        );
        assert!(!response.input.to_string().contains("較早的爭論"));
        ledger.record_bound_resident(
            &sim,
            &response.key,
            reply,
            "decline",
            "No, thank you.",
            "wait",
            "accepted",
            None,
            Some(&response.input),
            1,
        );
        let event = |target, damage| Event {
            tick: sim.tick(),
            kind: EventKind::Combat {
                event: genesis_core::CombatEvent::Engaged {
                    attacker_id: 1,
                    defender_id: target,
                    damage,
                },
            },
        };
        ledger.observe_resident_combat(&[event(3, 1), event(2, 0)]);
        assert_ne!(ledger.groups[0].outcome_kind, "fight");
        ledger.observe_resident_combat(&[event(2, 5)]);
        let g = &ledger.groups[0];
        assert_eq!(g.outcome_kind, "fight");
        assert_eq!(g.outcome_tick, Some(sim.tick()));
        assert_eq!(g.conversation_end_reason, Some("combat"));
        assert_eq!(
            g.turns.iter().map(|t| t.speaker).collect::<Vec<_>>(),
            vec![a, a, b]
        );
    }

    #[test]
    fn bound_resident_missing_or_unsafe_speech_is_never_a_public_turn() {
        let sim = Simulation::restore(colocated_residents()).unwrap();
        let actor = AgentId::Resident(1);
        let peer = AgentId::Resident(2);
        let auth = BTreeMap::from([
            (
                actor,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            ),
            (
                peer,
                ResidentAuthorization {
                    assignment: 2,
                    external: true,
                    eligible: true,
                },
            ),
        ]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let t = Ticket {
            agent: actor,
            serial: 1,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(
            view["groups"].as_array().unwrap().len(),
            0,
            "reservation is not conversation"
        );
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "",
            "",
            "wait",
            "queued",
            None,
            Some(&ctx.input),
            0,
        );
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(
            view["groups"].as_array().unwrap().len(),
            0,
            "a legal action isn't speech"
        );
        assert!(ledger
            .groups
            .iter()
            .all(|g| g.model_resident.is_none() && g.turns.is_empty()));
        let t = Ticket { serial: 2, ..t };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 1, &auth).unwrap();
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "greet",
            "api key: synthetic",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            1,
        );
        assert!(
            ledger.groups.iter().all(|g| g.turns.is_empty()),
            "invalid text cannot become a public turn"
        );
        assert!(!ledger.view().contains("synthetic"));
    }

    #[test]
    fn empty_reservation_does_not_displace_real_history_at_group_capacity() {
        let sim = Simulation::restore(colocated_residents()).unwrap();
        let actor = AgentId::Resident(1);
        let auth = BTreeMap::from([(
            actor,
            ResidentAuthorization {
                assignment: 1,
                external: true,
                eligible: true,
            },
        )]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for n in 0..MAX_GROUPS {
            let first = AgentId::Resident(1001 + n as u64 * 2);
            let pair = Pair::new(first, AgentId::Resident(first.subject() + 1)).unwrap();
            assert!(ledger.native_turn(
                pair,
                first,
                sim.tick(),
                "greet",
                ("早安".into(), "Morning".into()),
                None
            ));
        }
        let before: Value = serde_json::from_str(&ledger.view()).unwrap();
        let t = Ticket {
            agent: actor,
            serial: 1,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
        let reserved: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(
            reserved["groups"], before["groups"],
            "an unspoken reservation cannot evict real public history"
        );
        assert_eq!(ledger.groups.len(), MAX_GROUPS + 1);
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "",
            "",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        let closed: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(closed["groups"], before["groups"]);
        let t = Ticket { serial: 2, ..t };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 1, &auth).unwrap();
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "greet",
            "早安。",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            1,
        );
        let spoken: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(spoken["groups"].as_array().unwrap().len(), MAX_GROUPS);
        assert!(spoken["groups"]
            .as_array()
            .unwrap()
            .iter()
            .any(|g| g["pair_id"] == ctx.key && g["turns"][0]["text_zh"] == "早安。"));
        assert!(ledger.groups.len() <= MAX_GROUPS + MODEL_RESIDENT_SESSIONS);
    }

    #[test]
    fn same_generation_only_carries_last_validated_peer_sentence() {
        let sim = Simulation::restore(colocated_residents()).unwrap();
        let a = AgentId::Resident(1);
        let b = AgentId::Resident(2);
        let c = AgentId::Resident(3);
        let auth = BTreeMap::from([
            (
                a,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            ),
            (
                b,
                ResidentAuthorization {
                    assignment: 2,
                    external: true,
                    eligible: true,
                },
            ),
            (
                c,
                ResidentAuthorization {
                    assignment: 3,
                    external: true,
                    eligible: true,
                },
            ),
        ]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let t = Ticket {
            agent: a,
            serial: 1,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
        assert!(ctx.input.get("latest_peer_speech").is_none());
        let line = "今天一起去找食物嗎？";
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "discuss",
            line,
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        let other = Ticket {
            agent: c,
            serial: 9,
            revision: 3,
        };
        let other_ctx = ledger
            .claim_resident_context(&sim, other, 1, 1, &auth)
            .unwrap();
        assert_ne!(ctx.key, other_ctx.key);
        assert!(other_ctx.input.get("latest_peer_speech").is_none());
        assert!(!other_ctx.input.to_string().contains(line));
        let reply = Ticket {
            agent: b,
            serial: 2,
            revision: 2,
        };
        let next = ledger
            .claim_resident_context(&sim, reply, 1, 1, &auth)
            .unwrap();
        assert_eq!(next.input["generation"], ctx.input["generation"]);
        assert_eq!(
            next.input["latest_peer_speech"],
            json!({"speaker_kind":"resident","speaker_id":1,"tick":sim.tick(),"intent":"discuss","speech":line})
        );
        ledger.record_bound_resident(
            &sim,
            &next.key,
            reply,
            "",
            "",
            "wait",
            "queued",
            None,
            Some(&next.input),
            1,
        );
        let g = ledger
            .groups
            .iter()
            .find(|g| g.pair == Pair::new(a, b).unwrap())
            .unwrap();
        assert_eq!(g.turns.len(), 1, "missing reply cannot produce a fake line");
        assert_eq!(g.conversation_end_reason, Some("no_speech"));
        assert_eq!(g.turns[0].text_zh, line);
        let t = Ticket { serial: 3, ..t };
        let new_ctx = ledger.claim_resident_context(&sim, t, 1, 2, &auth).unwrap();
        assert_ne!(new_ctx.input["generation"], ctx.input["generation"]);
        assert_eq!(new_ctx.input["previous_turns"], json!([]));
        assert!(new_ctx.input.get("latest_peer_speech").is_none());
        assert!(!new_ctx.input.to_string().contains(line));
    }

    #[test]
    fn starting_over_mid_conversation_does_not_publish_or_fabricate_an_answer() {
        let sim = Simulation::restore(colocated_residents()).unwrap();
        let a = AgentId::Resident(1);
        let b = AgentId::Resident(2);
        let auth = BTreeMap::from([a, b].map(|actor| {
            (
                actor,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            )
        }));
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for (n, (agent, intent, line)) in [
            (a, "ask_aid", "可以幫我找妹妹嗎？"),
            (b, "greet", "你好，我們來認識一下。"),
        ]
        .into_iter()
        .enumerate()
        {
            let ticket = Ticket {
                agent,
                serial: n as u64 + 1,
                revision: 1,
            };
            let ctx = ledger
                .claim_resident_context(&sim, ticket, 1, n as u64, &auth)
                .unwrap();
            ledger.record_bound_resident(
                &sim,
                &ctx.key,
                ticket,
                intent,
                line,
                "wait",
                "accepted",
                None,
                Some(&ctx.input),
                n as u64,
            );
        }
        let data: Value = serde_json::from_str(&ledger.view()).unwrap();
        let row = &data["groups"][0];
        assert_eq!(row["turns"].as_array().unwrap().len(), 1);
        assert_eq!(row["conversation_end_reason"], "no_new_speech");
    }

    #[test]
    fn exact_peer_text_is_revalidated_before_reuse() {
        let sim = Simulation::restore(colocated_residents()).unwrap();
        let a = AgentId::Resident(1);
        let b = AgentId::Resident(2);
        let auth = BTreeMap::from([
            (
                a,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            ),
            (
                b,
                ResidentAuthorization {
                    assignment: 2,
                    external: true,
                    eligible: true,
                },
            ),
        ]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let t = Ticket {
            agent: a,
            serial: 1,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "greet",
            "早安。",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        ledger.groups[0]
            .model_resident
            .as_mut()
            .unwrap()
            .last_public_speech = Some("api key: synthetic".into());
        let reply = Ticket {
            agent: b,
            serial: 2,
            revision: 2,
        };
        let ctx = ledger
            .claim_resident_context(&sim, reply, 1, 1, &auth)
            .unwrap();
        assert!(ctx.input.get("latest_peer_speech").is_none());
        assert!(!ctx.input.to_string().contains("synthetic"));
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            reply,
            "",
            "",
            "wait",
            "accepted",
            Some("invalid_speech"),
            Some(&ctx.input),
            1,
        );
        assert_eq!(ledger.groups[0].turns.len(), 1);
        assert_eq!(
            ledger.groups[0].conversation_end_reason,
            Some("invalid_speech")
        );
    }

    #[test]
    fn resident_claims_expire_on_host_receipt_and_do_not_resume_after_departure_or_reassignment() {
        for reason in ["expired", "departed", "revoked"] {
            let mut snap = colocated_residents();
            let sim = Simulation::restore(snap.clone()).unwrap();
            let actor = AgentId::Resident(1);
            let ticket = Ticket {
                agent: actor,
                serial: 4,
                revision: 1,
            };
            let mut auth = BTreeMap::from([(
                actor,
                ResidentAuthorization {
                    assignment: 1,
                    external: true,
                    eligible: true,
                },
            )]);
            let mut ledger = DialogueLedger::default();
            ledger.set_enabled(true);
            assert!(ledger
                .claim_resident_context(&sim, ticket, 0, 0, &auth)
                .is_none());
            let ctx = ledger
                .claim_resident_context(&sim, ticket, 1, 0, &auth)
                .unwrap();
            if reason == "departed" {
                snap.entities.iter_mut().find(|r| r.id == 2).unwrap().x = 120;
                ledger.advance_model_residents(&Simulation::restore(snap).unwrap(), 1, &auth);
            } else if reason == "revoked" {
                auth.get_mut(&actor).unwrap().assignment = 2;
                ledger.advance_model_residents(&sim, 1, &auth);
            }
            ledger.record_bound_resident(
                &sim,
                &ctx.key,
                ticket,
                "greet",
                "late-marker",
                "wait",
                "accepted",
                None,
                Some(&ctx.input),
                if reason == "expired" {
                    MODEL_RESIDENT_MS
                } else {
                    2
                },
            );
            assert!(!ledger.view().contains("late-marker"));
            assert_eq!(ledger.groups[0].conversation_end_reason, Some(reason));
            assert!(ledger.groups[0].model_resident.is_none());
        }
    }

    #[test]
    fn native_help_reply_does_not_invent_a_food_request() {
        let mut snap = colocated_residents();
        for resident in &mut snap.entities {
            resident.food = 2;
        }
        let sim = Simulation::restore(snap.clone()).unwrap();
        let actor = AgentId::Resident(1);
        let ticket = Ticket {
            agent: actor,
            serial: 1,
            revision: 1,
        };
        let auth = BTreeMap::from([(
            actor,
            ResidentAuthorization {
                assignment: 1,
                external: true,
                eligible: true,
            },
        )]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let ctx = ledger
            .claim_resident_context(&sim, ticket, 1, 0, &auth)
            .unwrap();
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            ticket,
            "ask_aid",
            "可以幫我找妹妹嗎？",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        snap.tick += 4;
        ledger.advance_model_residents(&Simulation::restore(snap).unwrap(), 1, &auth);
        let reply = ledger.groups[0].turns.back().unwrap();
        assert_eq!(reply.speaker, AgentId::Resident(2));
        assert!(reply.serial.is_none());
        assert_eq!(reply.text_zh, "你希望我怎麼幫你？");
    }

    #[test]
    fn same_pair_new_generation_gets_a_native_reply_again() {
        let mut snap = colocated_residents();
        let actor = AgentId::Resident(1);
        let auth = BTreeMap::from([(
            actor,
            ResidentAuthorization {
                assignment: 1,
                external: true,
                eligible: true,
            },
        )]);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for generation in 0..2u64 {
            let sim = Simulation::restore(snap.clone()).unwrap();
            let now = generation * MODEL_RESIDENT_MS;
            let ticket = Ticket {
                agent: actor,
                serial: generation + 1,
                revision: 1,
            };
            let ctx = ledger
                .claim_resident_context(&sim, ticket, 1, now, &auth)
                .unwrap();
            ledger.record_bound_resident(
                &sim,
                &ctx.key,
                ticket,
                "greet",
                "Hello.",
                "wait",
                "accepted",
                None,
                Some(&ctx.input),
                now,
            );
            for _ in 0..4 {
                snap.tick += 1;
                ledger.advance_model_residents(
                    &Simulation::restore(snap.clone()).unwrap(),
                    now + 1,
                    &auth,
                );
            }
            ledger.advance_model_residents(
                &Simulation::restore(snap.clone()).unwrap(),
                now + MODEL_RESIDENT_MS,
                &auth,
            );
        }
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        let rows = view["groups"].as_array().unwrap();
        assert_eq!(
            rows.len(),
            2,
            "two completed encounters must not share a card"
        );
        assert_ne!(rows[0]["id"], rows[1]["id"]);
        for row in rows {
            assert_eq!(row["pair_id"], "resident:1:2");
            assert_eq!(row["turns"].as_array().unwrap().len(), 2);
            assert_eq!(row["conversation_end_reason"], "expired");
            assert!(row["turns"]
                .as_array()
                .unwrap()
                .iter()
                .all(|turn| turn["generation"] == row["generation"]));
        }
        let g = &ledger.groups[0];
        assert_eq!(g.turns.len(), 4);
        assert_eq!(g.turns[1].text_zh, g.turns[3].text_zh);
        assert!(g.turns[1].serial.is_none() && g.turns[3].serial.is_none());
    }

    #[test]
    fn resident_session_caps_urgency_and_external_unavailability_are_bounded() {
        let mut snap = colocated_residents();
        let sim = Simulation::restore(snap.clone()).unwrap();
        let mut auth: BTreeMap<_, _> = (1..=10)
            .map(|id| {
                (
                    AgentId::Resident(id),
                    ResidentAuthorization {
                        assignment: id,
                        external: true,
                        eligible: true,
                    },
                )
            })
            .collect();
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        for id in [1, 3, 5, 7] {
            let t = Ticket {
                agent: AgentId::Resident(id),
                serial: id,
                revision: id,
            };
            assert!(ledger
                .claim_resident_context(&sim, t, 1, 0, &auth)
                .is_some());
        }
        assert!(ledger
            .claim_resident_context(
                &sim,
                Ticket {
                    agent: AgentId::Resident(9),
                    serial: 9,
                    revision: 9
                },
                1,
                0,
                &auth
            )
            .is_none());
        assert_eq!(
            ledger
                .groups
                .iter()
                .filter(|g| g.model_resident.is_some())
                .count(),
            4
        );
        ledger.clear_world();
        let a = AgentId::Resident(1);
        let b = AgentId::Resident(2);
        let t = Ticket {
            agent: a,
            serial: 11,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "greet",
            "Hello.",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            0,
        );
        auth.get_mut(&b).unwrap().eligible = false;
        ledger.advance_model_residents(&sim, 1, &auth);
        assert_eq!(
            ledger.groups[0].conversation_end_reason,
            Some("model_unavailable")
        );
        assert_eq!(
            ledger.groups[0].turns.len(),
            1,
            "unavailable model must never be impersonated by native reply"
        );
        ledger.clear_world();
        auth.get_mut(&b).unwrap().eligible = true;
        for serial in 20..28 {
            let actor = if serial % 2 == 0 { a } else { b };
            let t = Ticket {
                agent: actor,
                serial,
                revision: actor.subject(),
            };
            let ctx = ledger.claim_resident_context(&sim, t, 1, 0, &auth).unwrap();
            ledger.record_bound_resident(
                &sim,
                &ctx.key,
                t,
                "discuss",
                "Our plans differ.",
                "wait",
                "accepted",
                None,
                Some(&ctx.input),
                0,
            );
        }
        assert_eq!(ledger.groups[0].turns.len(), 8);
        assert_eq!(ledger.groups[0].conversation_end_reason, Some("completed"));
        let t = Ticket {
            agent: a,
            serial: 30,
            revision: 1,
        };
        let ctx = ledger.claim_resident_context(&sim, t, 1, 2, &auth).unwrap();
        snap.entities.iter_mut().find(|r| r.id == 2).unwrap().hunger = 100;
        snap.entities.iter_mut().find(|r| r.id == 2).unwrap().food = 0;
        ledger.advance_model_residents(&Simulation::restore(snap).unwrap(), 3, &auth);
        ledger.record_bound_resident(
            &sim,
            &ctx.key,
            t,
            "greet",
            "urgent-late",
            "wait",
            "accepted",
            None,
            Some(&ctx.input),
            4,
        );
        // The new generation had no public speech. Do not overwrite the
        // previously completed conversation's honest terminal reason.
        assert_eq!(ledger.groups[0].conversation_end_reason, Some("completed"));
        assert!(!ledger.view().contains("urgent-late"));
    }
    #[test]
    fn recent_counterpart_takes_priority_over_nearest_tie() {
        let sim = fixture(150);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let actor = AgentId::Tribe(3);
        let key = ledger.context(&sim, actor, 4).unwrap().key;
        assert_eq!(key, "tribe:2:3");
        ledger.record_model(
            &sim,
            &key,
            Ticket {
                serial: 7,
                revision: 1,
                agent: actor,
            },
            "discuss",
            "Hello neighbour!",
            "wait",
            "accepted",
            None,
            None,
        );
        ledger.native_turn(
            Pair::parse("tribe:1:2").unwrap(),
            AgentId::Tribe(1),
            sim.tick(),
            "greet",
            ("你好".into(), "Hello".into()),
            None,
        );
        let response = ledger.context(&sim, AgentId::Tribe(2), 4).unwrap();
        assert_eq!(response.key, key);
        assert_eq!(response.input["peer"]["id"], 3);
        // Newer ambient turns in the same group cannot erase the reciprocal
        // model intent even when the wire budget is only one turn.
        let pair = Pair::parse(&key).unwrap();
        for n in 0..5 {
            ledger.native_turn(
                pair,
                if n % 2 == 0 { actor } else { AgentId::Tribe(2) },
                sim.tick(),
                "greet",
                ("你好".into(), "Hello".into()),
                None,
            );
        }
        for cap in [1, 2, 4] {
            let context = ledger.context(&sim, AgentId::Tribe(2), cap).unwrap();
            let previous = context.input["previous_turns"].as_array().unwrap();
            assert_eq!(previous.len(), cap);
            assert_eq!(previous[0]["intent"], "discuss");
            assert_eq!(previous[0]["speaker_id"], 3);
            assert!(previous
                .windows(2)
                .all(|w| w[0]["tick"].as_u64() <= w[1]["tick"].as_u64()));
        }
    }
    #[test]
    fn exact_scheduler_receipts_and_reset_preserve_native_history() {
        use genesis_ai::{AgentConfig, Scheduler};
        let mut sim = fixture(100);
        let mut ledger = DialogueLedger::default();
        ledger.set_enabled(true);
        let actor = AgentId::Tribe(1);
        let key = ledger.context(&sim, actor, 4).unwrap().key;
        let mut scheduler = Scheduler::new();
        let mut config = AgentConfig::local(actor);
        config.profile = "fixture".into();
        scheduler.configure(config).unwrap();
        let request = scheduler.poll(&sim, 0).pop().unwrap();
        let proposal = r#"{"action":"build","building":"settlement"}"#;
        scheduler
            .complete(&mut sim, request.ticket, 1, proposal)
            .unwrap();
        ledger.record_model(
            &sim,
            &key,
            request.ticket,
            "discuss",
            "Let's consider building.",
            proposal,
            "queued",
            None,
            None,
        );
        ledger.reports(&scheduler.public_reports());
        let events = sim.step();
        scheduler.notify_events(&sim, &events);
        ledger.reports(&scheduler.public_reports());
        let report = scheduler.public_reports().last().unwrap().outcome;
        assert!(matches!(
            report,
            PublicOutcome::Rejected | PublicOutcome::Executed
        ));
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        let expected = if report == PublicOutcome::Executed {
            "executed"
        } else {
            "rejected"
        };
        assert_eq!(view["groups"][0]["turns"][0]["status"], expected);
        let rev = ledger.revision();
        ledger.reports(&scheduler.public_reports());
        assert_eq!(ledger.revision(), rev);
        let pair = Pair::parse(&key).unwrap();
        ledger.native_turn(
            pair,
            actor,
            sim.tick(),
            "greet",
            ("你好".into(), "Hello".into()),
            None,
        );
        ledger.record_model(
            &sim,
            &key,
            Ticket {
                serial: request.ticket.serial + 1,
                ..request.ticket
            },
            "",
            "",
            proposal,
            "queued",
            None,
            None,
        );
        ledger.reset_assignments();
        let view: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(view["groups"][0]["turns"][1]["source"], "native");
        assert_eq!(view["groups"][0]["turns"][2]["status"], "outcome_untracked");
    }
}

use genesis_ai::{AgentId, PublicOutcome, PublicReport, Ticket};
use genesis_core::{
    DiplomaticEvent, EconomyEvent, Event, EventKind, RelationStatus, Resident, Simulation, Tribe,
};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

const MAX_GROUPS: usize = 24;
const MAX_TURNS: usize = 16;
const MAX_EVENTS: usize = 8;
const MAX_SEEN: usize = MAX_GROUPS * MAX_TURNS * 2;
const DIALOGUE_INTERVAL: u64 = 12;
const RESIDENT_RANGE: u64 = 4;
const TRIBE_RANGE: u64 = 24;
const MODEL_RESIDENT_SESSIONS: usize = 4;
const MODEL_RESIDENT_TURNS: u8 = 8;
const MODEL_RESIDENT_TICKS: u64 = 360;
const MODEL_RESIDENT_MS: u64 = 90_000;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct Pair {
    first: AgentId,
    second: AgentId,
}
impl Pair {
    fn new(a: AgentId, b: AgentId) -> Option<Self> {
        if a == b || kind(a) != kind(b) {
            return None;
        }
        Some(Self {
            first: a.min(b),
            second: a.max(b),
        })
    }
    fn key(self) -> String {
        format!(
            "{}:{}:{}",
            kind(self.first),
            self.first.subject(),
            self.second.subject()
        )
    }
    fn parse(s: &str) -> Option<Self> {
        let mut parts = s.split(':');
        let tag = parts.next()?;
        let a = parts.next()?.parse().ok()?;
        let b = parts.next()?.parse().ok()?;
        if parts.next().is_some() || a == 0 || b <= a {
            return None;
        }
        match tag {
            "resident" => Self::new(AgentId::Resident(a), AgentId::Resident(b)),
            "tribe" => Self::new(AgentId::Tribe(a), AgentId::Tribe(b)),
            _ => None,
        }
    }
    fn peer(self, a: AgentId) -> Option<AgentId> {
        if a == self.first {
            Some(self.second)
        } else if a == self.second {
            Some(self.first)
        } else {
            None
        }
    }
}
fn kind(a: AgentId) -> &'static str {
    match a {
        AgentId::Tribe(_) => "tribe",
        AgentId::Resident(_) => "resident",
    }
}
fn distance(a: (u32, u32), b: (u32, u32)) -> u64 {
    u64::from(a.0.abs_diff(b.0)) + u64::from(a.1.abs_diff(b.1))
}
fn resident_peer<'a>(people: &'a [Resident], a: &Resident) -> Option<&'a Resident> {
    people
        .iter()
        .filter(|r| r.id != a.id && r.health > 0)
        .filter_map(|r| {
            let d = distance((a.x, a.y), (r.x, r.y));
            (d <= RESIDENT_RANGE).then_some((d, r.id, r))
        })
        .min_by_key(|(d, id, _)| (*d, *id))
        .map(|(_, _, r)| r)
}
fn living_tribes(sim: &Simulation, residents: &[Resident]) -> Vec<Tribe> {
    let living: BTreeSet<_> = residents
        .iter()
        .filter(|r| r.health > 0)
        .filter_map(|r| r.tribe_id)
        .collect();
    sim.tribes()
        .into_iter()
        .filter(|t| living.contains(&t.id))
        .collect()
}
fn tribe_peer<'a>(tribes: &'a [Tribe], a: &Tribe, valley: bool) -> Option<&'a Tribe> {
    tribes
        .iter()
        .filter(|t| t.id != a.id)
        .filter_map(|t| {
            let d = distance((a.x, a.y), (t.x, t.y));
            ((valley && matches!((a.id, t.id), (1, 2) | (2, 1))) || d <= TRIBE_RANGE)
                .then_some((d, t.id, t))
        })
        .min_by_key(|(d, id, _)| (*d, *id))
        .map(|(_, _, r)| r)
}
fn actor_facts(sim: &Simulation, pair: Pair, actor: AgentId) -> Option<Value> {
    let peer = pair.peer(actor)?;
    match (actor, peer) {
        (AgentId::Resident(a), AgentId::Resident(b)) => {
            let people = sim.residents();
            let a = people.iter().find(|r| r.id == a && r.health > 0)?;
            let b = people.iter().find(|r| r.id == b && r.health > 0)?;
            let d = distance((a.x, a.y), (b.x, b.y));
            (d<=RESIDENT_RANGE).then(||json!({"kind":"resident","id":b.id,"distance":d,"hunger":b.hunger,"energy":b.energy,"health":b.health,"carried_food":b.food,"tribe_id":b.tribe_id}))
        }
        (AgentId::Tribe(a), AgentId::Tribe(b)) => {
            let tribes = living_tribes(sim, &sim.residents());
            let a = tribes.iter().find(|t| t.id == a)?;
            let b = tribes.iter().find(|t| t.id == b)?;
            let d = distance((a.x, a.y), (b.x, b.y));
            let valley = sim.valley().is_some() && matches!((a.id, b.id), (1, 2) | (2, 1));
            (valley||d<=TRIBE_RANGE).then(||json!({"kind":"tribe","id":b.id,"distance":d,"food_stock":b.economy.stock.food,"relation":sim.relation_status(a.id,b.id),"valley_pair":valley}))
        }
        _ => None,
    }
}

/// Reconstruct only typed dispatch facts. Never store the entire request or
/// copy strings from the model, previous turns, profile or network fields.
fn sanitized_dispatch_facts(context: &Value, pair: Pair, actor: AgentId) -> Option<Value> {
    if context.get("group_id")?.as_str()? != pair.key() {
        return None;
    }
    fn facts(v: &Value, id: AgentId) -> Option<Value> {
        if v.get("kind")?.as_str()? != kind(id) || v.get("id")?.as_u64()? != id.subject() {
            return None;
        }
        let distance = v.get("distance")?.as_u64()?;
        match id {
            AgentId::Resident(_) => {
                let tribe = v.get("tribe_id")?;
                let tribe_id = if tribe.is_null() {
                    None
                } else {
                    Some(tribe.as_u64()?)
                };
                Some(
                    json!({"kind":"resident","id":id.subject(),"distance":distance,"hunger":v.get("hunger")?.as_u64()?,"energy":v.get("energy")?.as_u64()?,"health":v.get("health")?.as_u64()?,"carried_food":v.get("carried_food")?.as_u64()?,"tribe_id":tribe_id}),
                )
            }
            AgentId::Tribe(_) => {
                let relation = v.get("relation")?.as_str()?;
                if !matches!(relation, "neutral" | "allied" | "hostile") {
                    return None;
                }
                Some(
                    json!({"kind":"tribe","id":id.subject(),"distance":distance,"food_stock":v.get("food_stock")?.as_u64()?,"relation":relation,"valley_pair":v.get("valley_pair")?.as_bool()?}),
                )
            }
        }
    }
    Some(
        json!({"actor":facts(context.get("actor")?,actor)?,"peer":facts(context.get("peer")?,pair.peer(actor)?)?}),
    )
}

pub(crate) struct DialogueContext {
    pub key: String,
    pub input: Value,
}
struct Turn {
    end_reason: Option<&'static str>,
    generation: Option<u64>,
    speaker: AgentId,
    tick: u64,
    intent: String,
    text_zh: String,
    text_en: String,
    proposal: String,
    status: String,
    error: Option<String>,
    id: String,
    serial: Option<u64>,
    facts: Option<Value>,
}
impl Turn {
    fn view(&self) -> Value {
        json!({"id":self.id,"generation":self.generation.map(|v| v.to_string()),"source":if self.serial.is_some(){"model"}else{"native"},"speaker_kind":kind(self.speaker),"speaker_id":self.speaker.subject(),"tick":self.tick,"text_zh":self.text_zh,"text_en":self.text_en,"intent":self.intent,"proposal":self.proposal,"status":self.status,"error":self.error,"facts":self.facts})
    }
    fn context(&self) -> Option<Value> {
        (!self.intent.is_empty() && !matches!(self.status.as_str(),"failure"|"rejected"|"fallback"|"paused"|"cancelled"|"outcome_untracked")).then(||json!({"speaker_kind":kind(self.speaker),"speaker_id":self.speaker.subject(),"tick":self.tick,"intent":self.intent}))
    }
}
// Compare coarse, pair-normalized facts: movement, harmless numerical changes
// and rotating the sampled speaker must not reopen the same conversation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct ResidentNeed {
    hungry: bool,
    tired: bool,
    carries_food: bool,
}
impl ResidentNeed {
    fn from(resident: &Resident) -> Self {
        Self {
            hungry: resident.hunger >= 70 && resident.food == 0,
            tired: resident.energy < 30,
            carries_food: resident.food > 0,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum NativeState {
    Resident([ResidentNeed; 2]),
    Tribe {
        food_low: [bool; 2],
        relation: RelationStatus,
    },
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum ResidentTopic {
    Hunger,
    Rest,
    Greeting,
    Work,
}
#[derive(Clone, Copy)]
struct ResidentConversation {
    generation: u64,
    pair: Pair,
    opening: AgentId,
    topic: ResidentTopic,
    state: NativeState,
    variant_seed: u64,
    turns: u8,
    limit: u8,
    last_tick: u64,
    due: u64,
}
impl ResidentConversation {
    fn speaker(self) -> AgentId {
        if self.turns.is_multiple_of(2) {
            self.opening
        } else {
            self.pair.peer(self.opening).expect("conversation peer")
        }
    }
    fn advance(&mut self, tick: u64) {
        self.turns += 1;
        self.last_tick = tick;
        self.due =
            tick.saturating_add(2 + (self.variant_seed.wrapping_add(u64::from(self.turns)) % 3));
    }
}
fn resident_state(pair: Pair, a: &Resident, b: &Resident) -> NativeState {
    let mut needs = [ResidentNeed::from(a), ResidentNeed::from(b)];
    if !needs.iter().any(|need| need.hungry) {
        for need in &mut needs {
            need.carries_food = false;
        }
    }
    NativeState::Resident(if pair.first.subject() == a.id {
        needs
    } else {
        [needs[1], needs[0]]
    })
}
fn working(resident: &Resident) -> bool {
    matches!(
        resident.activity,
        genesis_core::Activity::Working | genesis_core::Activity::Gathering
    )
}
fn can_converse(a: &Resident, b: &Resident) -> bool {
    let safe = |r: &Resident| {
        r.health > 35
            && r.energy > 0
            && !(r.hunger >= 95 && r.food == 0)
            && !matches!(
                r.activity,
                genesis_core::Activity::Fighting | genesis_core::Activity::Withdrawing
            )
    };
    safe(a) && safe(b) && distance((a.x, a.y), (b.x, b.y)) <= RESIDENT_RANGE
}

#[derive(Clone, Copy)]
enum NativeEventTopic {
    Trade,
    Relation(RelationStatus),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct ResidentAuthorization {
    pub assignment: u64,
    pub external: bool,
    pub eligible: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ResidentPhase {
    AwaitModel,
    Reserved(Ticket),
    AwaitNative(u64),
}

#[derive(Clone, Debug)]
struct ModelResidentSession {
    generation: u64,
    expected: AgentId,
    phase: ResidentPhase,
    auth: [Option<ResidentAuthorization>; 2],
    deadline_tick: u64,
    deadline_ms: u64,
    turns: u8,
    last_intent: String,
    /// A verified speech can be answered while its independent native action
    /// remains queued. The public action status is never changed here.
    last_speaker: Option<AgentId>,
    last_tick: u64,
    // Only the most recent verified public sentence in THIS generation.
    // Never obtain text from the pair's older history or a raw transcript.
    last_public_speech: Option<String>,
    native_lines: Vec<&'static str>,
}
fn intent_outcome(intent: &str) -> Option<&'static str> {
    Some(match intent {
        "argue" => "argument",
        "decline" => "decline",
        "ask_aid" | "request_help" => "help",
        "offer_trade" => "trade",
        _ => return None,
    })
}
struct Group {
    pair: Pair,
    turns: VecDeque<Turn>,
    events: VecDeque<Value>,
    last_native_state: Option<NativeState>,
    last_resident_topic: Option<ResidentTopic>,
    // Coalesce repeated observations until the next bounded native sample;
    // the actual event list remains separate evidence.
    pending_native_event: Option<(u64, NativeEventTopic)>,
    model_resident: Option<ModelResidentSession>,
    conversation_end_reason: Option<&'static str>,
    outcome_kind: &'static str,
    outcome_tick: Option<u64>,
}
impl Group {
    fn close_model_resident(&mut self, reason: &'static str) -> bool {
        let Some(session) = self.model_resident.take() else {
            return false;
        };
        for turn in self
            .turns
            .iter_mut()
            .filter(|t| t.generation == Some(session.generation))
        {
            turn.end_reason = Some(reason);
        }
        // An attempt that never spoke is not a new public conversation.
        // Keep authentic older history/outcomes; actual combat is separate
        // native evidence and may still end that prior conversation.
        if session.turns > 0 || self.turns.is_empty() || reason == "combat" {
            self.conversation_end_reason = Some(reason);
        }
        true
    }
    fn record_intent(&mut self, intent: &str, tick: u64) {
        let Some(outcome) = intent_outcome(intent) else {
            return;
        };
        if self.outcome_kind != "fight"
            && (self.outcome_kind != "argument" || outcome == "argument")
        {
            self.outcome_kind = outcome;
            self.outcome_tick = Some(tick);
        }
    }
    fn pending_peer_model(&self, actor: AgentId, tick: u64) -> Option<(usize, &Turn)> {
        let peer = self.pair.peer(actor)?;
        let (index, last) = self.turns.iter().enumerate().rev().find(|(_, t)| {
            t.serial.is_some()
                && !t.intent.is_empty()
                && matches!(
                    t.status.as_str(),
                    "accepted"
                        | "executed"
                        | "pledge_recorded"
                        | "crisis_recorded"
                        | "dispute_recorded"
                )
        })?;
        (last.speaker == peer && tick.saturating_sub(last.tick) <= 360).then_some((index, last))
    }
    fn empty_attempt(&self) -> bool {
        matches!(self.pair.first, AgentId::Resident(_))
            && self.turns.is_empty()
            && self.events.is_empty()
            && self.pending_native_event.is_none()
            && (self.model_resident.is_some() || self.conversation_end_reason.is_some())
    }
    fn native_only(&self) -> bool {
        self.model_resident.is_none() && self.turns.iter().all(|turn| turn.serial.is_none())
    }
    fn has_queued_model(&self) -> bool {
        self.turns
            .iter()
            .any(|turn| turn.serial.is_some() && turn.status == "queued")
    }
    fn push(&mut self, turn: Turn) -> bool {
        if self.turns.len() == MAX_TURNS {
            let evict = self
                .turns
                .iter()
                .position(|t| t.serial.is_none())
                .or_else(|| {
                    turn.serial
                        .is_some()
                        .then(|| self.turns.iter().position(|t| t.status != "queued"))
                        .flatten()
                });
            let Some(index) = evict else {
                return false;
            };
            self.turns.remove(index);
        }
        self.turns.push_back(turn);
        true
    }
    fn encounter_views(&self) -> Vec<Value> {
        if !matches!(self.pair.first, AgentId::Resident(_)) {
            return vec![self.view()];
        }
        let event_gen = |e: &Value| e["generation"].as_str().and_then(|v| v.parse::<u64>().ok());
        let generations: BTreeSet<_> = self
            .turns
            .iter()
            .map(|t| t.generation)
            .chain(self.events.iter().map(event_gen))
            .collect();
        let mut rows = Vec::new();
        for generation in generations {
            let turns: Vec<_> = self
                .turns
                .iter()
                .filter(|t| t.generation == generation)
                .collect();
            let events: Vec<_> = self
                .events
                .iter()
                .filter(|e| event_gen(e) == generation)
                .collect();
            let mut row = self.view_fields();
            let pair = self.pair.key();
            row["id"] = json!(generation.map_or_else(|| pair.clone(), |id| format!("{pair}:{id}")));
            row["pair_id"] = json!(pair);
            row["generation"] = json!(generation.map(|id| id.to_string()));
            let mut outcome = ("conversation", None);
            for t in &turns {
                if let Some(value) = intent_outcome(&t.intent) {
                    if outcome.0 != "argument" || value == "argument" {
                        outcome = (value, Some(t.tick));
                    }
                }
            }
            if let Some(e) = events.last() {
                outcome = ("fight", e["tick"].as_u64());
            }
            row["outcome_kind"] = json!(outcome.0);
            row["outcome_tick"] = json!(outcome.1);
            let end = if events.is_empty() {
                turns.iter().rev().find_map(|t| t.end_reason)
            } else {
                Some("combat")
            };
            let active = self
                .model_resident
                .as_ref()
                .filter(|s| Some(s.generation) == generation && s.turns > 0);
            let state = match active.map(|s| s.phase) {
                Some(ResidentPhase::AwaitModel | ResidentPhase::Reserved(_)) => "awaiting_model",
                Some(ResidentPhase::AwaitNative(_)) => "awaiting_native",
                None if end.is_some() => "closed",
                None => "ambient",
            };
            row["conversation_state"] = json!(state);
            row["conversation_end_reason"] = json!(end);
            row["turns"] = json!(turns.into_iter().map(Turn::view).collect::<Vec<_>>());
            row["events"] = json!(events);
            rows.push(row);
        }
        rows
    }
    fn view(&self) -> Value {
        let mut row = self.view_fields();
        row["turns"] = json!(self.turns.iter().map(Turn::view).collect::<Vec<_>>());
        row["events"] = json!(self.events);
        row
    }
    fn view_fields(&self) -> Value {
        let label = if kind(self.pair.first) == "tribe" {
            "部落"
        } else {
            "居民"
        };
        let english = if kind(self.pair.first) == "tribe" {
            "Tribe"
        } else {
            "Resident"
        };
        let (a, b) = (self.pair.first.subject(), self.pair.second.subject());
        let conversation_state = match self
            .model_resident
            .as_ref()
            .filter(|s| s.turns > 0)
            .map(|s| s.phase)
        {
            Some(ResidentPhase::AwaitModel | ResidentPhase::Reserved(_)) => "awaiting_model",
            Some(ResidentPhase::AwaitNative(_)) => "awaiting_native",
            None if self.conversation_end_reason.is_some() => "closed",
            None => "ambient",
        };
        json!({"id":self.pair.key(),"title_zh":format!("{label} {a} ↔ {label} {b}"),"title_en":format!("{english} {a} ↔ {english} {b}"),"kind":kind(self.pair.first),"participants":[{"kind":kind(self.pair.first),"id":a},{"kind":kind(self.pair.second),"id":b}],"outcome_kind":self.outcome_kind,"outcome_tick":self.outcome_tick,"conversation_state":conversation_state,"conversation_end_reason":self.conversation_end_reason})
    }
}
#[derive(Default)]
pub(crate) struct DialogueLedger {
    enabled: bool,
    revision: u64,
    groups: VecDeque<Group>,
    seen: VecDeque<u64>,
    last_native_tick: Option<u64>,
    resident_conversation: Option<ResidentConversation>,
    next_generation: u64,
}
impl DialogueLedger {
    pub(crate) fn enabled(&self) -> bool {
        self.enabled
    }
    pub(crate) fn set_enabled(&mut self, flag: bool) {
        if self.enabled != flag {
            self.enabled = flag;
            self.clear_world();
        }
    }
    pub(crate) fn clear_world(&mut self) {
        self.groups.clear();
        self.seen.clear();
        self.last_native_tick = None;
        self.resident_conversation = None;
        self.touch();
    }
    pub(crate) fn reset_assignments(&mut self) {
        let mut changed = false;
        for group in &mut self.groups {
            changed |= group.close_model_resident("revoked");
        }
        for turn in self.groups.iter_mut().flat_map(|g| g.turns.iter_mut()) {
            if turn.serial.is_some() && turn.status == "queued" {
                turn.status = "outcome_untracked".to_owned();
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    pub(crate) fn revoke_resident_actor(&mut self, actor: AgentId) {
        let mut changed = false;
        for group in &mut self.groups {
            if group.pair.peer(actor).is_some() {
                changed |= group.close_model_resident("revoked");
            }
        }
        if changed {
            self.touch();
        }
    }
    pub(crate) fn cancel_profile_work(&mut self, serials: &[u64]) {
        let mut changed = false;
        for turn in self
            .groups
            .iter_mut()
            .flat_map(|group| group.turns.iter_mut())
        {
            if turn.status == "queued"
                && turn.serial.is_some_and(|serial| serials.contains(&serial))
            {
                turn.status = "cancelled".into();
                turn.error = Some("profile_revoked".into());
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }
    fn touch(&mut self) {
        self.revision = self.revision.saturating_add(1)
    }
    pub(crate) fn view(&self) -> String {
        let mut rows: Vec<_> = self
            .groups
            .iter()
            .flat_map(Group::encounter_views)
            .collect();
        rows.sort_by_key(|row| {
            row["turns"]
                .as_array()
                .and_then(|t| t.last())
                .and_then(|t| t["tick"].as_u64())
                .unwrap_or(0)
                .max(
                    row["events"]
                        .as_array()
                        .and_then(|e| e.last())
                        .and_then(|e| e["tick"].as_u64())
                        .unwrap_or(0),
                )
        });
        if rows.len() > MAX_GROUPS {
            rows.drain(..rows.len() - MAX_GROUPS);
        }
        json!({"enabled":self.enabled,"revision":self.revision.to_string(),"groups":rows})
            .to_string()
    }
    fn new_group(pair: Pair) -> Group {
        Group {
            pair,
            turns: VecDeque::new(),
            events: VecDeque::new(),
            last_native_state: None,
            last_resident_topic: None,
            pending_native_event: None,
            model_resident: None,
            conversation_end_reason: None,
            outcome_kind: "conversation",
            outcome_tick: None,
        }
    }
    fn occupied_groups(&self) -> usize {
        self.groups.iter().filter(|g| !g.empty_attempt()).count()
    }
    fn reserve_resident_group(&mut self, pair: Pair) -> Option<&mut Group> {
        // The separate 4-session bound permits at most four hidden reservations
        // beyond public capacity. Discard only inactive attempts with no evidence.
        self.groups
            .retain(|g| g.pair == pair || !(g.empty_attempt() && g.model_resident.is_none()));
        if let Some(index) = self.groups.iter().position(|g| g.pair == pair) {
            return self.groups.get_mut(index);
        }
        if self.groups.len() >= MAX_GROUPS + MODEL_RESIDENT_SESSIONS {
            return None;
        }
        self.groups.push_back(Self::new_group(pair));
        self.groups.back_mut()
    }
    fn group(&mut self, pair: Pair, model: bool) -> Option<&mut Group> {
        if let Some(index) = self
            .groups
            .iter()
            .position(|g| g.pair == pair && !g.empty_attempt())
        {
            return self.groups.get_mut(index);
        }
        // Only a real committed utterance/native evidence can occupy a
        // public group slot. A hidden reservation has no eviction rights.
        if self.occupied_groups() >= MAX_GROUPS {
            let evict = self
                .groups
                .iter()
                .position(|g| g.pair != pair && !g.empty_attempt() && g.native_only())
                .or_else(|| {
                    model
                        .then(|| {
                            self.groups.iter().position(|g| {
                                g.pair != pair
                                    && !g.empty_attempt()
                                    && g.model_resident.is_none()
                                    && !g.has_queued_model()
                            })
                        })
                        .flatten()
                })?;
            self.groups.remove(evict);
        }
        if let Some(index) = self.groups.iter().position(|g| g.pair == pair) {
            return self.groups.get_mut(index);
        }
        self.groups.push_back(Self::new_group(pair));
        self.groups.back_mut()
    }
    pub(crate) fn context(
        &self,
        sim: &Simulation,
        actor: AgentId,
        max_turns: usize,
    ) -> Option<DialogueContext> {
        if !self.enabled || max_turns == 0 {
            return None;
        }
        // Respond to a recent physically relevant counterpart rather than
        // silently switching to a different nearest neighbour mid-conversation.
        // Native ambient chatter never interrupts a model conversation.
        let recent = self
            .groups
            .iter()
            .filter_map(|g| {
                let (_, last) = g.pending_peer_model(actor, sim.tick())?;
                Some((last.tick, g.pair))
            })
            .max_by_key(|(tick, pair)| (*tick, pair.first, pair.second))
            .and_then(|(_, p)| actor_facts(sim, p, actor).map(|facts| (p, facts)));
        let (pair, peer) = if let Some(existing) = recent {
            existing
        } else {
            let pair = match actor {
                AgentId::Resident(id) => {
                    let residents = sim.residents();
                    let a = residents.iter().find(|r| r.id == id && r.health > 0)?;
                    Pair::new(actor, AgentId::Resident(resident_peer(&residents, a)?.id))?
                }
                AgentId::Tribe(id) => {
                    let tribes = living_tribes(sim, &sim.residents());
                    let a = tribes.iter().find(|t| t.id == id)?;
                    Pair::new(
                        actor,
                        AgentId::Tribe(tribe_peer(&tribes, a, sim.valley().is_some())?.id),
                    )?
                }
            };
            let peer = actor_facts(sim, pair, actor)?;
            (pair, peer)
        };
        let cap = max_turns.min(MAX_TURNS);
        let mut previous = Vec::new();
        if let Some(group) = self.groups.iter().find(|g| g.pair == pair) {
            previous = group
                .turns
                .iter()
                .enumerate()
                .rev()
                .filter_map(|(index, turn)| turn.context().map(|value| (index, value)))
                .take(cap)
                .collect();
            // Preserve the one actual reciprocal intent under even the low
            // one-turn wire budget; keep newest remaining ambient turns.
            if cap > 0 {
                if let Some((index, turn)) = group.pending_peer_model(actor, sim.tick()) {
                    if !previous.iter().any(|(i, _)| *i == index) {
                        if previous.len() == cap {
                            previous.pop();
                        }
                        if let Some(value) = turn.context() {
                            previous.push((index, value));
                        }
                    }
                }
            }
            previous.sort_unstable_by_key(|(index, _)| *index);
        }
        let previous = previous
            .into_iter()
            .map(|(_, value)| value)
            .collect::<Vec<_>>();
        let own = actor_facts(sim, pair, pair.peer(actor)?)?;
        let key = pair.key();
        Some(DialogueContext {
            input: json!({"group_id":key,"actor":own,"peer":peer,"previous_turns":previous}),
            key,
        })
    }

    fn resident_busy(&self, actor: AgentId) -> bool {
        self.groups
            .iter()
            .any(|g| g.model_resident.is_some() && g.pair.peer(actor).is_some())
    }

    fn resident_auth(
        pair: Pair,
        auth: &BTreeMap<AgentId, ResidentAuthorization>,
    ) -> [Option<ResidentAuthorization>; 2] {
        [
            auth.get(&pair.first).copied(),
            auth.get(&pair.second).copied(),
        ]
    }

    fn same_resident_auth(
        a: [Option<ResidentAuthorization>; 2],
        b: [Option<ResidentAuthorization>; 2],
    ) -> bool {
        a.map(|v| v.map(|v| (v.assignment, v.external)))
            == b.map(|v| v.map(|v| (v.assignment, v.external)))
    }

    fn pair_problem(sim: &Simulation, pair: Pair) -> Option<&'static str> {
        let Some((a, b)) = sim.resident_pair(pair.first.subject(), pair.second.subject()) else {
            return Some("departed");
        };
        if a.health == 0 || b.health == 0 || distance((a.x, a.y), (b.x, b.y)) > RESIDENT_RANGE {
            return Some("departed");
        }
        if !can_converse(&a, &b) {
            return Some("urgent");
        }
        None
    }

    /// Bound only an existing ordinary dispatch; there is no call or charge here.
    /// A participant can own just one resident session at once, even when two
    /// worker dispatches are constructed in the same host Tick.
    pub(crate) fn claim_resident_context(
        &mut self,
        sim: &Simulation,
        ticket: Ticket,
        max_turns: usize,
        now: u64,
        auth: &BTreeMap<AgentId, ResidentAuthorization>,
    ) -> Option<DialogueContext> {
        if !self.enabled
            || max_turns == 0
            || !matches!(ticket.agent, AgentId::Resident(_))
            || !auth.get(&ticket.agent).is_some_and(|a| a.external)
        {
            return None;
        }
        let actor = ticket.agent;
        let existing = self
            .groups
            .iter()
            .find(|g| g.model_resident.is_some() && g.pair.peer(actor).is_some())
            .map(|g| g.pair);
        let pair = if let Some(pair) = existing {
            let group = self.groups.iter().find(|g| g.pair == pair)?;
            let session = group.model_resident.as_ref()?;
            if session.expected != actor
                || session.phase != ResidentPhase::AwaitModel
                || now >= session.deadline_ms
                || sim.tick() >= session.deadline_tick
                || !Self::same_resident_auth(session.auth, Self::resident_auth(pair, auth))
                || Self::pair_problem(sim, pair).is_some()
            {
                return None;
            }
            pair
        } else {
            if self
                .groups
                .iter()
                .filter(|g| g.model_resident.is_some())
                .count()
                >= MODEL_RESIDENT_SESSIONS
            {
                return None;
            }
            let residents = sim.residents();
            let a = residents.iter().find(|r| r.id == actor.subject())?;
            let b = residents
                .iter()
                .filter(|r| r.id != a.id && can_converse(a, r))
                .filter(|r| !self.resident_busy(AgentId::Resident(r.id)))
                .filter(|r| {
                    !auth
                        .get(&AgentId::Resident(r.id))
                        .is_some_and(|p| p.external && !p.eligible)
                })
                .min_by_key(|r| (distance((a.x, a.y), (r.x, r.y)), r.id))?;
            Pair::new(actor, AgentId::Resident(b.id))?
        };
        let peer = pair.peer(actor)?;
        let (a, b) = sim.resident_pair(actor.subject(), peer.subject())?;
        if !can_converse(&a, &b) {
            return None;
        }
        let key = pair.key();
        let cap = max_turns.min(MAX_TURNS);
        let generation = if let Some(group) = self
            .groups
            .iter()
            .find(|g| g.pair == pair)
            .and_then(|g| g.model_resident.as_ref())
        {
            group.generation
        } else {
            self.next_generation = self.next_generation.checked_add(1)?;
            self.next_generation
        };
        let group = self.reserve_resident_group(pair)?;
        if group.model_resident.is_none() {
            group.model_resident = Some(ModelResidentSession {
                generation,
                expected: actor,
                phase: ResidentPhase::AwaitModel,
                auth: Self::resident_auth(pair, auth),
                deadline_tick: sim.tick().saturating_add(MODEL_RESIDENT_TICKS),
                deadline_ms: now.saturating_add(MODEL_RESIDENT_MS),
                turns: 0,
                last_intent: String::new(),
                last_speaker: None,
                last_tick: sim.tick(),
                last_public_speech: None,
                native_lines: Vec::new(),
            });
        }
        let session = group.model_resident.as_mut()?;
        let mut previous: Vec<_> = group
            .turns
            .iter()
            .rev()
            .filter(|turn| turn.generation == Some(generation))
            .filter_map(Turn::context)
            .take(cap)
            .collect();
        previous.reverse();
        // Latest accepted public speech remains the exact semantic reply target,
        // even if the independent queued native action is later rejected.
        if let Some(last) = session.last_speaker {
            let last_value = json!({"speaker_kind":"resident","speaker_id":last.subject(),"tick":session.last_tick,"intent":session.last_intent});
            if !previous.last().is_some_and(|v| {
                v["speaker_id"].as_u64() == Some(last.subject())
                    && v["tick"].as_u64() == Some(session.last_tick)
                    && v["intent"] == session.last_intent
            }) {
                if previous.len() == cap {
                    previous.remove(0);
                }
                previous.push(last_value);
            }
        }
        let latest_peer_speech = session.last_speaker
            .filter(|last| *last == peer)
            .and_then(|last| {
                let text = session.last_public_speech.as_deref()?;
                (genesis_ai::dialogue_wire::SPEECH_INTENTS.contains(&session.last_intent.as_str())
                    && genesis_ai::dialogue_wire::valid_speech(text))
                    .then(|| json!({"speaker_kind":"resident","speaker_id":last.subject(),"tick":session.last_tick,"intent":session.last_intent,"speech":text}))
            });
        session.phase = ResidentPhase::Reserved(ticket);
        if self
            .resident_conversation
            .is_some_and(|c| c.pair.peer(actor).is_some() || c.pair.peer(peer).is_some())
        {
            if let Some(c) = self.resident_conversation.take() {
                self.end_native_encounter(c, "superseded");
            }
        }
        self.touch();
        let mut input = json!({"group_id":key,"generation":generation.to_string(),"actor":resident_facts(&a,&b),"peer":resident_facts(&b,&a),"previous_turns":previous});
        if let Some(latest) = latest_peer_speech {
            input["latest_peer_speech"] = latest;
        }
        Some(DialogueContext {
            key: key.clone(),
            input,
        })
    }

    pub(crate) fn close_resident_ticket(&mut self, ticket: Ticket, reason: &'static str) {
        let mut changed = false;
        for group in &mut self.groups {
            if group
                .model_resident
                .as_ref()
                .is_some_and(|s| s.phase == ResidentPhase::Reserved(ticket))
            {
                changed |= group.close_model_resident(reason);
            }
        }
        if changed {
            self.touch();
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub(crate) fn record_bound_resident(
        &mut self,
        sim: &Simulation,
        key: &str,
        ticket: Ticket,
        intent: &str,
        text: &str,
        proposal: &str,
        status: &str,
        reason: Option<&str>,
        context: Option<&Value>,
        now: u64,
    ) {
        let Some(pair) = Pair::parse(key) else {
            return;
        };
        let Some(index) = self.groups.iter().position(|g| {
            g.pair == pair
                && g.model_resident.as_ref().is_some_and(|s| {
                    s.phase == ResidentPhase::Reserved(ticket)
                        && context
                            .and_then(|c| c.get("generation"))
                            .and_then(Value::as_str)
                            == Some(s.generation.to_string().as_str())
                })
        }) else {
            return;
        };
        let expired = self.groups[index]
            .model_resident
            .as_ref()
            .is_some_and(|s| now >= s.deadline_ms || sim.tick() >= s.deadline_tick);
        if expired {
            self.close_resident_ticket(ticket, "expired");
            return;
        }
        if let Some(problem) = Self::pair_problem(sim, pair) {
            self.close_resident_ticket(ticket, problem);
            return;
        }
        // Action success/receipt is recorded separately in AI transcript.
        // Empty, rejected, or unsafe speech can never manufacture a dialogue row.
        let valid_action = matches!(status, "accepted" | "queued");
        let valid_speech = genesis_ai::dialogue_wire::SPEECH_INTENTS.contains(&intent)
            && genesis_ai::dialogue_wire::valid_speech(text);
        if !valid_action || !valid_speech {
            self.close_resident_ticket(
                ticket,
                if !valid_action {
                    "model_failed"
                } else if reason == Some("invalid_speech") || !intent.is_empty() || !text.is_empty()
                {
                    "invalid_speech"
                } else {
                    "no_speech"
                },
            );
            return;
        }
        // A new opening greeting is valid in a new encounter and a first
        // reciprocal greeting is valid. It is not a reply to an ongoing topic.
        if intent == "greet"
            && self.groups[index]
                .model_resident
                .as_ref()
                .is_some_and(|s| s.turns > 0 && !(s.turns == 1 && s.last_intent == "greet"))
        {
            self.close_resident_ticket(ticket, "no_new_speech");
            return;
        }
        if self.groups[index]
            .model_resident
            .as_ref()
            .is_some_and(|s| s.turns == 0)
        {
            let group = &mut self.groups[index];
            group.conversation_end_reason = None;
            group.outcome_kind = "conversation";
            group.outcome_tick = None;
        }
        self.record_model(
            sim, key, ticket, intent, text, proposal, status, reason, context,
        );
        // Committing a first real utterance may evict an older completed
        // group; re-find the exact pair rather than retaining a shifted index.
        let Some(index) = self.groups.iter().position(|g| g.pair == pair) else {
            return;
        };
        let said = self.groups[index].turns.back().is_some_and(|t| {
            t.serial == Some(ticket.serial)
                && !t.intent.is_empty()
                && matches!(t.status.as_str(), "accepted" | "queued")
        });
        if !said {
            self.close_resident_ticket(
                ticket,
                if matches!(status, "accepted" | "queued") {
                    "no_speech"
                } else {
                    "model_failed"
                },
            );
            return;
        }
        let group = &mut self.groups[index];
        let session = group
            .model_resident
            .as_mut()
            .expect("bound resident session");
        session.turns += 1;
        session.last_intent = intent.to_owned();
        session.last_speaker = Some(ticket.agent);
        session.last_tick = sim.tick();
        session.last_public_speech = Some(text.to_owned());
        session.expected = pair.peer(ticket.agent).expect("bound peer");
        if session.turns >= MODEL_RESIDENT_TURNS {
            group.close_model_resident("completed");
        } else {
            let peer_auth = session.auth[usize::from(session.expected == pair.second)];
            session.phase = if peer_auth.is_some_and(|a| a.external) {
                ResidentPhase::AwaitModel
            } else {
                ResidentPhase::AwaitNative(sim.tick().saturating_add(2 + ticket.serial % 3))
            };
        }
        self.touch();
    }

    pub(crate) fn advance_model_residents(
        &mut self,
        sim: &Simulation,
        now: u64,
        auth: &BTreeMap<AgentId, ResidentAuthorization>,
    ) {
        let mut native_replies = Vec::new();
        let mut changed = false;
        for group in &mut self.groups {
            let Some(s) = group.model_resident.as_ref() else {
                continue;
            };
            let current = Self::resident_auth(group.pair, auth);
            let reason = if now >= s.deadline_ms || sim.tick() >= s.deadline_tick {
                Some("expired")
            } else if !Self::same_resident_auth(s.auth, current) {
                Some("revoked")
            } else if s.phase == ResidentPhase::AwaitModel
                && auth
                    .get(&s.expected)
                    .is_some_and(|a| a.external && !a.eligible)
            {
                Some("model_unavailable")
            } else {
                Self::pair_problem(sim, group.pair)
            };
            if let Some(reason) = reason {
                changed |= group.close_model_resident(reason);
                continue;
            }
            if matches!(s.phase,ResidentPhase::AwaitNative(due) if sim.tick()>=due) {
                native_replies.push((
                    group.pair,
                    s.expected,
                    s.generation,
                    s.last_intent.clone(),
                    s.last_public_speech.clone(),
                ));
            }
        }
        if changed {
            self.touch();
        }
        for (pair, speaker, generation, intent, sentence) in native_replies {
            let Some(other) = pair.peer(speaker) else {
                continue;
            };
            let Some((a, b)) = sim.resident_pair(speaker.subject(), other.subject()) else {
                continue;
            };
            let (reply, zh, en) = resident_reply(sim, &a, &b, &intent, sentence.as_deref());
            let facts = Some(
                json!({"actor":resident_dialogue_facts(sim,&a,&b),"peer":resident_dialogue_facts(sim,&b,&a)}),
            );
            let repeated = self
                .groups
                .iter()
                .find(|g| g.pair == pair)
                .and_then(|g| g.model_resident.as_ref())
                .is_some_and(|s| s.generation == generation && s.native_lines.contains(&zh));
            let pushed = !repeated
                && self.native_turn(
                    pair,
                    speaker,
                    sim.tick(),
                    reply,
                    (zh.into(), en.into()),
                    facts,
                );
            let Some(group) = self.groups.iter_mut().find(|g| g.pair == pair) else {
                continue;
            };
            let Some(s) = group
                .model_resident
                .as_mut()
                .filter(|s| s.generation == generation)
            else {
                continue;
            };
            if !pushed {
                group.close_model_resident("no_new_speech");
            } else {
                s.native_lines.push(zh);
                s.turns += 1;
                s.last_intent = reply.into();
                s.last_speaker = Some(speaker);
                s.last_tick = sim.tick();
                s.last_public_speech =
                    genesis_ai::dialogue_wire::valid_speech(zh).then(|| zh.to_owned());
                s.expected = other;
                s.phase = ResidentPhase::AwaitModel;
                if s.turns >= MODEL_RESIDENT_TURNS {
                    group.close_model_resident("completed");
                }
            }
            self.touch();
        }
    }
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn record_model(
        &mut self,
        sim: &Simulation,
        key: &str,
        ticket: Ticket,
        intent: &str,
        text: &str,
        proposal: &str,
        status: &str,
        reason: Option<&str>,
        context: Option<&Value>,
    ) {
        if !self.enabled || self.seen.contains(&ticket.serial) {
            return;
        }
        let Some(pair) = Pair::parse(key).filter(|p| p.key() == key) else {
            return;
        };
        // The completion must still address the actual colocated pair. No stale
        // actor or dead resident can generate a new conversation.
        if actor_facts(sim, pair, ticket.agent).is_none() {
            return;
        }
        if !matches!(
            status,
            "accepted"
                | "queued"
                | "failure"
                | "rejected"
                | "fallback"
                | "paused"
                | "cancelled"
                | "outcome_untracked"
        ) {
            return;
        }
        let valid = matches!(status, "accepted" | "queued");
        let speech = valid
            && genesis_ai::dialogue_wire::SPEECH_INTENTS.contains(&intent)
            && !text.is_empty()
            && text.len() <= 240
            && !text.chars().any(char::is_control);
        if matches!(ticket.agent, AgentId::Resident(_))
            && (!speech || !genesis_ai::dialogue_wire::valid_speech(text))
        {
            // The optional tribe/valley ledger retains its existing format;
            // residents without public speech belong only to action monitoring.
            return;
        }
        if valid && (!intent.is_empty() || !text.is_empty()) && !speech {
            return;
        }
        let (zh, en) = if speech {
            (text.to_owned(), text.to_owned())
        } else if valid {
            (
                "（模型未提供發言）".into(),
                "(No model speech supplied)".into(),
            )
        } else {
            (
                "（模型決策未完成，沒有發言）".into(),
                "(Model decision did not complete; no speech)".into(),
            )
        };
        let turn = Turn {
            end_reason: None,
            generation: context.and_then(|c| c.get("generation")?.as_str()?.parse().ok()),
            speaker: ticket.agent,
            tick: sim.tick(),
            intent: if speech {
                intent.to_owned()
            } else {
                String::new()
            },
            text_zh: zh,
            text_en: en,
            proposal: if valid {
                proposal.chars().take(512).collect()
            } else {
                String::new()
            },
            status: status.into(),
            error: reason.map(|s| s.chars().take(80).collect()),
            id: format!("model:{}", ticket.serial),
            serial: Some(ticket.serial),
            facts: context.and_then(|c| sanitized_dispatch_facts(c, pair, ticket.agent)),
        };
        if !self.group(pair, true).is_some_and(|group| {
            if !group.push(turn) {
                return false;
            }
            if speech {
                group.record_intent(intent, sim.tick());
            }
            true
        }) {
            return;
        }
        self.seen.push_back(ticket.serial);
        if self.seen.len() > MAX_SEEN {
            self.seen.pop_front();
        }
        self.touch();
    }
    pub(crate) fn reports(&mut self, reports: &[PublicReport]) {
        if !self.enabled {
            return;
        }
        let mut changed = false;
        for r in reports {
            let Some(id) = r.decision_id.map(|v| v.value()) else {
                continue;
            };
            let status = match r.outcome {
                PublicOutcome::Queued => "queued",
                PublicOutcome::Executed => "executed",
                PublicOutcome::PledgeRecorded => "pledge_recorded",
                PublicOutcome::CrisisRecorded => "crisis_recorded",
                PublicOutcome::DisputeRecorded => "dispute_recorded",
                PublicOutcome::DiplomacyProposed => "diplomacy_proposed",
                PublicOutcome::Rejected => "rejected",
                PublicOutcome::Wait => "accepted",
                PublicOutcome::Fallback => "fallback",
                PublicOutcome::Paused => "paused",
                PublicOutcome::LocalRules => continue,
            };
            for g in &mut self.groups {
                if let Some(t) = g
                    .turns
                    .iter_mut()
                    .find(|t| t.serial == Some(id) && t.speaker == r.agent)
                {
                    // Old queued reports cannot regress a finished outcome.
                    if t.status == "cancelled" || (status == "queued" && t.status != "queued") {
                        break;
                    }
                    if t.status != status {
                        t.status = status.to_owned();
                        t.error = r.reason.map(|e| e.to_string());
                        changed = true;
                    }
                    break;
                }
            }
        }
        if changed {
            self.touch();
        }
    }
    fn native_turn(
        &mut self,
        pair: Pair,
        speaker: AgentId,
        tick: u64,
        intent: &str,
        (zh, en): (String, String),
        facts: Option<Value>,
    ) -> bool {
        let id = format!("native:{}:{}:{}", pair.key(), tick, speaker.subject());
        let Some(group) = self.group(pair, false) else {
            return false;
        };
        if !group.push(Turn {
            end_reason: None,
            generation: group.model_resident.as_ref().map(|s| s.generation),
            speaker,
            tick,
            intent: intent.into(),
            text_zh: zh,
            text_en: en,
            proposal: String::new(),
            status: "native_observation".into(),
            error: None,
            id,
            serial: None,
            facts,
        }) {
            return false;
        }
        group.record_intent(intent, tick);
        self.touch();
        true
    }
    /// Both turns must be new for their respective speaker. Never append just
    /// one half of a synthetic conversation, and do not drop real model turns.
    #[allow(clippy::too_many_arguments)]
    fn native_exchange(
        &mut self,
        pair: Pair,
        speaker: AgentId,
        tick: u64,
        state: NativeState,
        intent: &str,
        lines: [(&str, &str); 3],
        reply: [(&str, &str); 3],
        facts: (Value, Value),
    ) {
        let peer = pair.peer(speaker).expect("pair participant");
        let Some(group) = self.group(pair, false) else {
            return;
        };
        // Two remaining ambient slots are necessary to preserve both halves.
        if group
            .turns
            .iter()
            .filter(|turn| turn.serial.is_some())
            .count()
            > MAX_TURNS - 2
        {
            return;
        }
        let pending_event = group
            .pending_native_event
            .take()
            .filter(|(at, _)| tick.saturating_sub(*at) <= 120);
        if pending_event.is_none() && group.last_native_state == Some(state) {
            return;
        }
        group.last_native_state = Some(state);
        let choose = |choices: [(&str, &str); 3], who: AgentId| {
            let start = ((tick / DIALOGUE_INTERVAL).wrapping_add(who.subject()) % 3) as usize;
            (0..3).find_map(|offset| {
                let (zh, en) = choices[(start + offset) % 3];
                (!group
                    .turns
                    .iter()
                    .any(|turn| turn.speaker == who && (turn.text_zh == zh || turn.text_en == en)))
                .then(|| (zh.to_owned(), en.to_owned()))
            })
        };
        let Some(first) = choose(lines, speaker) else {
            return;
        };
        let Some(second) = choose(reply, peer) else {
            return;
        };
        self.native_turn(
            pair,
            speaker,
            tick,
            intent,
            first,
            Some(json!({"actor":facts.0,"peer":facts.1})),
        );
        self.native_turn(
            pair,
            peer,
            tick,
            "share_news",
            second,
            Some(json!({"actor":facts.1,"peer":facts.0})),
        );
    }

    fn emit_resident_turn(
        &mut self,
        conversation: ResidentConversation,
        actor: &Resident,
        peer: &Resident,
        tick: u64,
    ) -> bool {
        let Some(group) = self.group(conversation.pair, false) else {
            return false;
        };
        if group.turns.len() == MAX_TURNS && group.turns.iter().all(|turn| turn.serial.is_some()) {
            return false;
        }
        // The next line is selected from a phase-specific response family,
        // with the current speaker and peer facts. Keep both localizations new.
        let (intent, lines) = resident_line(
            conversation.topic,
            conversation.turns,
            conversation.limit,
            actor,
            peer,
        );
        let speaker = conversation.speaker();
        let start = (conversation
            .variant_seed
            .wrapping_add(u64::from(conversation.turns) * 7)
            .wrapping_add(speaker.subject())
            % 3) as usize;
        let Some((zh, en)) = (0..3)
            .map(|offset| lines[(start + offset) % 3])
            .find(|(zh, en)| {
                !group.turns.iter().any(|turn| {
                    turn.speaker == speaker && (turn.text_zh == *zh || turn.text_en == *en)
                })
            })
        else {
            return false;
        };
        let pushed = self.native_turn(
            conversation.pair,
            speaker,
            tick,
            intent,
            (zh.to_owned(), en.to_owned()),
            Some(json!({"actor":resident_facts(actor,peer),"peer":resident_facts(peer,actor)})),
        );
        if pushed {
            let t = self
                .groups
                .iter_mut()
                .find(|g| g.pair == conversation.pair)
                .and_then(|g| g.turns.back_mut())
                .expect("new native turn");
            t.generation = Some(conversation.generation);
            if conversation.turns + 1 == conversation.limit {
                self.end_native_encounter(conversation, "completed");
            }
        }
        pushed
    }

    fn start_resident_conversation(
        &mut self,
        sim: &Simulation,
        a: &Resident,
        b: &Resident,
        tick: u64,
    ) {
        if !can_converse(a, b)
            || self.resident_busy(AgentId::Resident(a.id))
            || self.resident_busy(AgentId::Resident(b.id))
        {
            return;
        }
        let pair = Pair::new(AgentId::Resident(a.id), AgentId::Resident(b.id))
            .expect("distinct residents");
        let state = resident_state(pair, a, b);
        let (actor, peer, topic) = if ResidentNeed::from(a).hungry {
            (a, b, ResidentTopic::Hunger)
        } else if ResidentNeed::from(b).hungry {
            (b, a, ResidentTopic::Hunger)
        } else if ResidentNeed::from(a).tired {
            (a, b, ResidentTopic::Rest)
        } else if ResidentNeed::from(b).tired {
            (b, a, ResidentTopic::Rest)
        } else if working(a) {
            (a, b, ResidentTopic::Work)
        } else if working(b) {
            (b, a, ResidentTopic::Work)
        } else {
            (a, b, ResidentTopic::Greeting)
        };
        if self
            .groups
            .iter()
            .find(|g| g.pair == pair)
            .is_some_and(|g| {
                g.last_native_state == Some(state)
                    && (topic != ResidentTopic::Work
                        || g.last_resident_topic == Some(ResidentTopic::Work))
            })
        {
            return;
        }
        let seed = sim
            .seed()
            .wrapping_mul(6364136223846793005)
            .wrapping_add(actor.id.wrapping_mul(31))
            .wrapping_add(peer.id.wrapping_mul(17))
            .wrapping_add(tick);
        let Some(generation) = self.next_generation.checked_add(1) else {
            return;
        };
        self.next_generation = generation;
        let mut conversation = ResidentConversation {
            generation,
            pair,
            opening: AgentId::Resident(actor.id),
            topic,
            state,
            variant_seed: seed,
            turns: 0,
            limit: 3 + (seed % 6) as u8,
            last_tick: tick,
            due: tick,
        };
        if self.emit_resident_turn(conversation, actor, peer, tick) {
            let group = self.group(pair, false).expect("emitted resident group");
            group.last_native_state = Some(state);
            group.last_resident_topic = Some(topic);
            conversation.advance(tick);
            self.resident_conversation = Some(conversation);
        }
    }
    fn end_native_encounter(&mut self, conversation: ResidentConversation, reason: &'static str) {
        if let Some(group) = self.groups.iter_mut().find(|g| g.pair == conversation.pair) {
            let mut updated = false;
            for turn in group
                .turns
                .iter_mut()
                .filter(|t| t.generation == Some(conversation.generation) && t.end_reason.is_none())
            {
                turn.end_reason = Some(reason);
                updated = true;
            }
            if updated {
                self.touch();
            }
        }
    }
    fn advance_resident_conversation(&mut self, sim: &Simulation, tick: u64) {
        let Some(mut conversation) = self.resident_conversation.take() else {
            return;
        };
        // Eviction, an actual model turn or a changed world invalidates the
        // pending native reply. Never resume a dead or departed conversation.
        if !self
            .groups
            .iter()
            .find(|g| g.pair == conversation.pair)
            .and_then(|g| g.turns.back())
            .is_some_and(|t| t.serial.is_none() && t.tick == conversation.last_tick)
        {
            self.end_native_encounter(conversation, "superseded");
            return;
        }
        let speaker = conversation.speaker();
        let peer = conversation.pair.peer(speaker).expect("conversation peer");
        let Some((a, b)) = sim.resident_pair(speaker.subject(), peer.subject()) else {
            self.end_native_encounter(conversation, "departed");
            return;
        };
        if let Some(reason) = Self::pair_problem(sim, conversation.pair) {
            self.end_native_encounter(conversation, reason);
            return;
        }
        if resident_state(conversation.pair, &a, &b) != conversation.state {
            self.end_native_encounter(conversation, "context_changed");
            return;
        }
        // Validate every observed Tick before retaining a pending reply: a
        // transient emergency or departure must never revive old dialogue.
        if tick < conversation.due {
            self.resident_conversation = Some(conversation);
            return;
        }
        if self.emit_resident_turn(conversation, &a, &b, tick) {
            conversation.advance(tick);
            if conversation.turns < conversation.limit {
                self.resident_conversation = Some(conversation);
            }
        } else {
            self.end_native_encounter(conversation, "no_new_speech");
        }
    }

    #[cfg(test)]
    pub(crate) fn observe_native(&mut self, sim: &Simulation, events: &[Event]) {
        self.observe_native_with_auth(sim, events, &BTreeMap::new());
    }

    pub(crate) fn observe_resident_combat(&mut self, events: &[Event]) {
        if !self.enabled {
            return;
        }
        let mut attached = 0;
        for event in events {
            if let EventKind::Combat {
                event:
                    genesis_core::CombatEvent::Engaged {
                        attacker_id,
                        defender_id,
                        damage,
                    },
            } = event.kind
            {
                if damage > 0 {
                    if let Some(pair) = Pair::new(
                        AgentId::Resident(attacker_id),
                        AgentId::Resident(defender_id),
                    ) {
                        let full_public = self.occupied_groups() >= MAX_GROUPS;
                        if let Some(group) = self.groups.iter_mut().find(|g| {
                            g.pair == pair
                                && (g.model_resident.is_some()
                                    || g.turns.back().is_some_and(|t| {
                                        event.tick >= t.tick
                                            && event.tick - t.tick <= MODEL_RESIDENT_TICKS
                                    }))
                        }) {
                            if full_public && group.empty_attempt() {
                                if group.close_model_resident("combat") {
                                    attached += 1;
                                }
                                continue;
                            }
                            let generation = group
                                .model_resident
                                .as_ref()
                                .map(|s| s.generation)
                                .or_else(|| {
                                    self.resident_conversation
                                        .filter(|c| c.pair == pair)
                                        .map(|c| c.generation)
                                });
                            let evidence = json!({"generation":generation.map(|v|v.to_string()),"tick":event.tick,"text_zh":format!("已觀察居民 {attacker_id} 與 {defender_id} 交手，傷害 {damage}。"),"text_en":format!("Observed resident {attacker_id} fighting {defender_id}, damage {damage}.")});
                            if !group.events.contains(&evidence) {
                                group.events.push_back(evidence);
                                if group.events.len() > MAX_EVENTS {
                                    group.events.pop_front();
                                }
                                group.outcome_kind = "fight";
                                group.outcome_tick = Some(event.tick);
                                group.close_model_resident("combat");
                                if let Some(c) =
                                    self.resident_conversation.filter(|c| c.pair == pair)
                                {
                                    self.resident_conversation = None;
                                    self.end_native_encounter(c, "combat");
                                }
                                attached += 1;
                            }
                        }
                    }
                }
                if attached >= MAX_EVENTS {
                    break;
                }
            }
        }
        if attached > 0 {
            self.touch();
        }
    }

    pub(crate) fn observe_native_with_auth(
        &mut self,
        sim: &Simulation,
        events: &[Event],
        auth: &BTreeMap<AgentId, ResidentAuthorization>,
    ) {
        if !self.enabled {
            return;
        }
        self.observe_resident_combat(events);
        let mut attached = 0;
        for event in events {
            let info=match event.kind{
                EventKind::Economy{event:EconomyEvent::Traded{from,to,offer,offer_count,request,request_count}}=>Some((from,to,NativeEventTopic::Trade,format!("觀察到部落 {from} 與 {to} 交易：{offer_count} {}／{request_count} {}。",commodity_zh(offer),commodity_zh(request)),format!("Observed trade between tribes {from} and {to}: {offer_count} {offer:?} / {request_count} {request:?}."))),
                EventKind::Diplomacy{event:DiplomaticEvent::Changed{action,from,to,..}}=>Some((action.actor,action.target,NativeEventTopic::Relation(to),format!("觀察到外交關係：{} → {}。",relation_zh(from),relation_zh(to)),format!("Observed diplomatic relation: {from:?} → {to:?}."))),
                _=>None
            };
            if let Some((a, b, topic, zh, en)) = info {
                if let Some(pair) = Pair::new(AgentId::Tribe(a), AgentId::Tribe(b)) {
                    let Some(group) = self.group(pair, false) else {
                        continue;
                    };
                    let evidence = json!({"tick":event.tick,"text_zh":zh,"text_en":en});
                    if group.events.contains(&evidence) {
                        continue;
                    }
                    group.events.push_back(evidence);
                    if group.events.len() > MAX_EVENTS {
                        group.events.pop_front();
                    }
                    group.pending_native_event = Some((event.tick, topic));
                    attached += 1;
                    if attached >= MAX_EVENTS {
                        break;
                    }
                }
            }
        }
        if attached > 0 {
            self.touch();
        }
        let tick = sim.tick();
        let sample_due =
            tick.is_multiple_of(DIALOGUE_INTERVAL) && self.last_native_tick != Some(tick);
        let external = |actor| auth.get(&actor).is_some_and(|a| a.external);
        if self
            .resident_conversation
            .is_some_and(|c| external(c.pair.first) || external(c.pair.second))
        {
            if let Some(c) = self.resident_conversation.take() {
                self.end_native_encounter(c, "superseded");
            }
        }
        let previously_active = self.resident_conversation.is_some();
        if previously_active {
            self.advance_resident_conversation(sim, tick);
        }
        if !sample_due {
            return;
        }
        // Only regular round-robin samples need the sorted resident list.
        // Active conversations validate the exact pair in an O(N) ECS pass
        // cloning only two records, even between scheduled replies.
        let residents = sim.residents();
        self.last_native_tick = Some(tick);
        let sample = (tick / DIALOGUE_INTERVAL) as usize;
        if !previously_active && self.resident_conversation.is_none() {
            if let Some(a) = residents
                .get(sample % residents.len().max(1))
                .filter(|r| r.health > 0 && !external(AgentId::Resident(r.id)))
            {
                if let Some(b) = residents
                    .iter()
                    .filter(|r| r.id != a.id && r.health > 0 && !external(AgentId::Resident(r.id)))
                    .filter_map(|r| {
                        let d = distance((a.x, a.y), (r.x, r.y));
                        (d <= RESIDENT_RANGE).then_some((d, r.id, r))
                    })
                    .min_by_key(|(d, id, _)| (*d, *id))
                    .map(|(_, _, r)| r)
                {
                    self.start_resident_conversation(sim, a, b, tick);
                }
            }
        }
        let tribes = living_tribes(sim, &residents);
        // Prioritize a real recently observed event rather than waiting for
        // its participants to be selected by the ordinary round-robin sample.
        let preferred = self
            .groups
            .iter()
            .filter_map(|g| {
                let (event_tick, _) = g.pending_native_event?;
                if tick.saturating_sub(event_tick) > 120 {
                    return None;
                }
                let a = tribes.iter().find(|t| t.id == g.pair.first.subject())?;
                let b = tribes.iter().find(|t| t.id == g.pair.second.subject())?;
                if !matches!(g.pair.first, AgentId::Tribe(_))
                    || !((sim.valley().is_some() && matches!((a.id, b.id), (1, 2) | (2, 1)))
                        || distance((a.x, a.y), (b.x, b.y)) <= TRIBE_RANGE)
                {
                    return None;
                }
                Some((event_tick, a, b))
            })
            .min_by_key(|(event_tick, a, b)| (*event_tick, a.id, b.id))
            .map(|(_, a, b)| (a, b));
        let ordinary = || {
            let a = tribes.get(sample % tribes.len().max(1))?;
            Some((a, tribe_peer(&tribes, a, sim.valley().is_some())?))
        };
        if let Some((a, b)) = preferred.or_else(ordinary) {
            let (sa, sb) = (AgentId::Tribe(a.id), AgentId::Tribe(b.id));
            let pair = Pair::new(sa, sb).expect("distinct tribes");
            let relation = sim.relation_status(a.id, b.id);
            let low = [a.economy.stock.food < 4, b.economy.stock.food < 4];
            let state = NativeState::Tribe {
                food_low: if pair.first == sa {
                    low
                } else {
                    [low[1], low[0]]
                },
                relation,
            };
            let pending = self
                .groups
                .iter()
                .find(|g| g.pair == pair)
                .and_then(|g| g.pending_native_event)
                .filter(|(event_tick, _)| tick.saturating_sub(*event_tick) <= 120)
                .map(|(_, topic)| topic);
            let (intent, lines, reply) = tribe_dialogue(low, relation, pending);
            self.native_exchange(
                pair,
                sa,
                tick,
                state,
                intent,
                lines,
                reply,
                (tribe_facts(sim, a, b), tribe_facts(sim, b, a)),
            );
        }
    }
}

type Lines = [(&'static str, &'static str); 3];

// Native lines are public dramatization of the current observation, not
// a promise of a game action, an inventory transfer, or a model inference.
fn resident_line(
    topic: ResidentTopic,
    turn: u8,
    limit: u8,
    actor: &Resident,
    peer: &Resident,
) -> (&'static str, Lines) {
    let final_line = turn + 1 == limit;
    match (topic, turn) {
        (ResidentTopic::Hunger, 0) => (
            "ask_aid",
            [
                (
                    "肚子好餓，你知道哪裡能找吃的嗎？",
                    "I'm so hungry. Do you know where to look for food?",
                ),
                (
                    "我手邊沒吃的了，能跟你商量一下嗎？",
                    "I've got nothing to eat. Can we talk about it?",
                ),
                (
                    "我現在只想填飽肚子，你有什麼主意嗎？",
                    "All I can think about is food. Any ideas?",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 1) if actor.food > 0 => (
            "share_news",
            [
                (
                    "我身上還有點吃的，不過也得顧著自己。",
                    "I do have some food, but I need to look after myself too.",
                ),
                (
                    "我有些食物，還得想想夠不夠用。",
                    "I've got some food. I need to think about how long it'll last.",
                ),
                (
                    "手邊有吃的，但我也不能隨便答應你。",
                    "I have food on me, but I can't make you a promise just yet.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 1) => (
            "share_news",
            [
                (
                    "唉，我身上也沒有，真讓人著急。",
                    "Ah, I don't have any either. That's worrying.",
                ),
                (
                    "我手邊也空著，暫時幫不上忙。",
                    "I'm empty-handed too. I can't help right now.",
                ),
                (
                    "可惜我也沒帶吃的，我們得另想辦法。",
                    "Sorry, I haven't got anything to eat either. We'll need another idea.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 2) if peer.food > 0 => (
            "discuss",
            [
                (
                    "我懂，你也需要留些糧；我再想想別的辦法。",
                    "I understand. You need your food too; I'll think of something else.",
                ),
                (
                    "不用勉強，我還是得想辦法找吃的。",
                    "Don't feel obliged. I still need to find food.",
                ),
                (
                    "明白了。至少我知道不能只靠你。",
                    "Fair enough. At least I know I can't rely on you alone.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 2) => (
            "discuss",
            [
                (
                    "原來你也沒有，那我得找別的辦法。",
                    "So you're out too. I'll need another way.",
                ),
                (
                    "那就不能等別人分了，得想想哪裡能找。",
                    "Then I can't wait for someone to share. I need somewhere to search.",
                ),
                (
                    "聽你這麼說，我更想先把食物的事解決。",
                    "Hearing that, I really want to sort the food situation out first.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 3) => (
            "discuss",
            [
                (
                    "先看看附近吧，別把僅剩的力氣耗光。",
                    "Look nearby first. Don't spend what energy you have left.",
                ),
                (
                    "嗯，找得到吃的才有力氣做別的事。",
                    "Right, finding food comes before everything else.",
                ),
                (
                    "別急著走太遠，先想想眼前能做什麼。",
                    "Don't rush too far. Think about what you can do right here.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 4) => (
            "discuss",
            [
                (
                    "說得對，我不想餓得更難受。",
                    "You're right. I don't want to get any hungrier.",
                ),
                (
                    "我會記著這話，糧食現在比什麼都要緊。",
                    "I'll keep that in mind. Food matters most to me right now.",
                ),
                (
                    "嗯，光著急也沒用，至少該先想清楚。",
                    "True. Worrying won't help; I should think it through first.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 5) => (
            "share_news",
            [
                (
                    "也別太勉強；有力氣才有機會找到食物。",
                    "Don't overdo it; you need some energy to find food.",
                ),
                (
                    "希望你能找到能吃的東西。",
                    "I hope you find something edible.",
                ),
                (
                    "要是累了，就留些力氣照顧自己。",
                    "If you get tired, save some strength for yourself.",
                ),
            ],
        ),
        (ResidentTopic::Hunger, 6) => (
            "discuss",
            [
                ("好，多謝你肯聽我說。", "Okay. Thanks for hearing me out."),
                (
                    "跟你聊過，我知道眼下最該顧什麼了。",
                    "Talking it over helps me focus on what matters right now.",
                ),
                (
                    "明白，先把眼前的困難放在心上。",
                    "Understood. I'll keep the immediate problem in mind.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 0) => (
            "rest",
            [
                (
                    "我有點走不動了，想歇一會。",
                    "I'm worn out. I need a moment to rest.",
                ),
                (
                    "先喘口氣吧，我實在累了。",
                    "I need to catch my breath. I'm exhausted.",
                ),
                (
                    "我的腿好沉，真想休息一下。",
                    "My legs feel heavy. I'd love a rest.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 1) if actor.energy < 30 => (
            "rest",
            [
                (
                    "我也快沒力氣了，聽了很有同感。",
                    "I'm running low on energy too. I know the feeling.",
                ),
                (
                    "說得也是，我自己現在也想歇一下。",
                    "I know what you mean. I could use a break myself.",
                ),
                (
                    "真巧，我這會兒也累得不想動。",
                    "Same here. I'm too tired to feel like moving.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 1) => (
            "share_news",
            [
                (
                    "別硬撐，你可以先喘口氣。",
                    "Don't push yourself; catch your breath first.",
                ),
                (
                    "聽起來你確實需要休息一下。",
                    "Sounds like you really could use a rest.",
                ),
                (
                    "那就留點力氣吧，別急著做別的。",
                    "Save some strength. There's no need to rush into something else.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 2) => (
            "discuss",
            [
                (
                    "嗯，沒力氣時做什麼都不容易。",
                    "Yeah. Everything is harder when you're worn out.",
                ),
                (
                    "說得對，現在只想稍微緩一緩。",
                    "You're right. For now I'd just like to slow down a bit.",
                ),
                (
                    "我也這麼想，不能一直勉強自己。",
                    "I feel the same. I can't push myself all the time.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 3) => (
            "discuss",
            [
                (
                    "等精神好一些，再想下一件事也不遲。",
                    "There's time to think about the next thing when you feel better.",
                ),
                (
                    "先把自己照顧好，其他事可以慢慢來。",
                    "Look after yourself first. Other things can wait a little.",
                ),
                (
                    "有時候慢一點，比急著做完更好。",
                    "Sometimes slowing down is better than hurrying through everything.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 4) => (
            "discuss",
            [
                (
                    "這樣想確實輕鬆些，我先顧著自己的力氣。",
                    "That makes things feel easier. I'll pay attention to my energy.",
                ),
                (
                    "好，我現在需要的就是別再累過頭。",
                    "Right. What I need is not to push myself into exhaustion.",
                ),
                (
                    "嗯，等有精神再打算也好。",
                    "Yeah, planning can wait until I have more energy.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 5) => (
            "share_news",
            [
                (
                    "希望你待會兒能舒服些。",
                    "I hope you feel a little better soon.",
                ),
                (
                    "別忘了也要照顧肚子。",
                    "Don't forget to keep an eye on your hunger as well.",
                ),
                (
                    "知道自己累了，本來就不是壞事。",
                    "Recognizing when you're tired isn't a bad thing.",
                ),
            ],
        ),
        (ResidentTopic::Rest, 6) => (
            "discuss",
            [
                (
                    "謝謝，你這麼說我就放心一點。",
                    "Thanks. That's a little reassuring.",
                ),
                (
                    "好，這提醒我會放在心上。",
                    "Okay, I'll keep that reminder in mind.",
                ),
                ("很高興跟你說了幾句。", "I'm glad we got to talk for a bit."),
            ],
        ),
        (ResidentTopic::Work,0) => ("share_news",[
            ("我手上還有事在忙，想跟你打聲招呼。","I'm busy with something right now, but wanted to say hello."),
            ("正忙著呢，遇見你倒是想說幾句。","I'm working on something, but it's nice running into you."),
            ("我現在手邊有活兒，你這會兒還好嗎？","I've got work in hand at the moment. How are you doing?"),
        ]),
        (ResidentTopic::Work,1) if working(actor) => ("share_news",[
            ("我也正忙著手上的事，能懂你的心情。","I'm busy with something myself. I know how you feel."),
            ("我這會兒也有活兒，有空再慢慢聊。","I've got work going on too. We can talk when there's time."),
            ("真巧，我手邊的事也還在忙呢。","Same here. I've got something in progress too."),
        ]),
        (ResidentTopic::Work,1) => ("discuss",[
            ("明白，有事在忙就先顧著它吧。","I understand. If you've got work to do, look after that first."),
            ("你好呀，不想耽擱你的事。","Hello. I don't want to keep you from what you're doing."),
            ("沒關係，忙著時能說幾句也好。","No problem. It's nice to talk even when you're busy."),
        ]),
        (ResidentTopic::Work,2) => ("discuss",[
            ("多謝體諒。有活兒時也得留點力氣。","Thanks for understanding. Even with work to do, it's worth saving some energy."),
            ("說得對，不能只顧著忙，把自己給忘了。","You're right. It's easy to lose sight of yourself when you're busy."),
            ("嗯，手邊的事慢慢來，不必急過頭。","Yeah. There's no need to rush too hard through things."),
        ]),
        (ResidentTopic::Work,3) => ("discuss",[
            ("忙的時候也記得吃點東西，別讓自己太累。","When you're busy, remember to eat and not wear yourself out."),
            ("我同意，留著力氣比硬撐來得好。","I agree. Keeping some strength in reserve is better than pushing too hard."),
            ("嗯，有精神時做事才比較舒服。","Right. Things are easier when you have some energy."),
        ]),
        (ResidentTopic::Work,4) => ("discuss",[
            ("好，這樣至少不會光顧著手邊的事。","Good point. That way, work won't be the only thing on my mind."),
            ("我會留意自己的狀況，不能一味使力。","I'll keep an eye on how I'm doing instead of just pushing."),
            ("這話有道理，照顧自己也是件重要的事。","That makes sense. Looking after yourself matters too."),
        ]),
        (ResidentTopic::Work,5) => ("share_news",[
            ("彼此都多注意些，別把力氣耗盡。","Let's both be mindful not to run ourselves down."),
            ("希望你做事順利，也能顧好自己。","I hope things go well for you, and that you look after yourself."),
            ("知道怎麼分配自己的力氣，挺有幫助。","Knowing how to pace yourself can really help."),
        ]),
        (ResidentTopic::Work,6) => ("discuss",[
            ("謝謝提醒，有空再說說話吧。","Thanks for the reminder. Let's chat again when there's time."),
            ("好，那先不耽擱彼此了。","All right. Let's not keep each other any longer."),
            ("跟你聊了幾句，就不多打擾了。","Glad we got a chance to talk. I'll let you go."),
        ]),
        (ResidentTopic::Greeting, 0) => (
            "greet",
            [
                ("嘿，你現在還好嗎？", "Hey, how are you holding up?"),
                ("你好，近來還順利嗎？", "Hello. How are things going?"),
                (
                    "嗨，難得就在附近，想打個招呼。",
                    "Hi there. We're close by, so I thought I'd say hello.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 1) => (
            "share_news",
            [
                (
                    "目前還有些力氣，挺好的。",
                    "I've still got some energy at the moment. Not bad.",
                ),
                (
                    "還撐得住，能說幾句真不錯。",
                    "I'm managing. It's nice to have a moment to talk.",
                ),
                (
                    "眼下沒什麼急事要說，你呢？",
                    "Nothing urgent to tell you right now. How about you?",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 2) if final_line => (
            "share_news",
            [
                (
                    "我也還好。跟你聊兩句挺開心，保重。",
                    "I'm doing all right too. Nice talking to you. Take care.",
                ),
                (
                    "嗯，知道你還好就放心了。",
                    "Good to hear you're doing okay.",
                ),
                (
                    "我這會兒也還有精神，回頭再說吧。",
                    "I've got some energy too. Let's talk again another time.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 2) => (
            "discuss",
            [
                (
                    "我也還有精神，不想把力氣一下耗光。",
                    "I've got some energy too. I don't want to use it all up at once.",
                ),
                (
                    "還過得去。偶爾說說話，也能提醒自己慢一點。",
                    "I'm doing okay. A little conversation reminds me to slow down.",
                ),
                (
                    "嗯，我也沒什麼急事，只是想跟你說說話。",
                    "Yeah, nothing urgent here either. I just wanted to talk.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 3) => (
            "discuss",
            [
                (
                    "我懂，能顧著自己的狀況就好。",
                    "I get it. It's good to keep track of how you're feeling.",
                ),
                (
                    "說得也是，別等太累才想到休息。",
                    "True, it's better not to wait until you're exhausted to rest.",
                ),
                (
                    "嗯，身邊有人能聊兩句總是好的。",
                    "Yeah, having someone nearby to talk to is nice.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 4)
            if actor.tribe_id.is_some() && actor.tribe_id == peer.tribe_id =>
        {
            (
                "discuss",
                [
                    (
                        "同個部落的人，互相提醒也挺好。",
                        "It's nice when people in the same tribe look out for each other.",
                    ),
                    (
                        "至少我們有同一個部落，能互相了解一下。",
                        "At least we share a tribe and can get to know each other a little.",
                    ),
                    (
                        "是啊，同個部落也該多留意彼此。",
                        "Right. People from the same tribe should pay attention to each other.",
                    ),
                ],
            )
        }
        (ResidentTopic::Greeting, 4) => (
            "discuss",
            [
                (
                    "即使只是碰巧遇見，也能相互問個好。",
                    "Even a chance encounter is a good reason to say hello.",
                ),
                (
                    "不必有什麼大事，普通地聊聊就很好。",
                    "It doesn't have to be a big occasion. A simple chat is nice.",
                ),
                (
                    "我覺得能交換幾句想法，不需要什麼理由。",
                    "I don't think we need a special reason to exchange a few thoughts.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 5) => (
            "share_news",
            [
                (
                    "我也是這麼想，希望彼此都能過得平安。",
                    "I feel the same. I hope we both stay safe.",
                ),
                (
                    "對，有空能說上兩句就夠了。",
                    "Exactly. A few words when there's time are enough.",
                ),
                (
                    "嗯，今天至少知道了你怎麼想。",
                    "Yeah, at least I've learned how you feel about it.",
                ),
            ],
        ),
        (ResidentTopic::Greeting, 6) => (
            "discuss",
            [
                (
                    "很高興碰見你，下次有機會再聊吧。",
                    "I'm glad we crossed paths. Let's talk again sometime.",
                ),
                (
                    "那先顧好自己吧，能聊這些就很好。",
                    "Let's look after ourselves now. I'm glad we talked.",
                ),
                (
                    "好，不耽擱你了，保重。",
                    "Okay, I won't keep you. Take care.",
                ),
            ],
        ),
        _ => (
            "share_news",
            [
                ("好，你也多保重。", "All right. You take care too."),
                (
                    "嗯，願你接下來順利。",
                    "Yeah. I hope things go well for you.",
                ),
                (
                    "知道了，我也會留意自己的狀況。",
                    "Understood. I'll keep an eye on how I'm doing too.",
                ),
            ],
        ),
    }
}

fn tribe_dialogue(
    low: [bool; 2],
    relation: RelationStatus,
    pending: Option<NativeEventTopic>,
) -> (&'static str, Lines, Lines) {
    if matches!(pending, Some(NativeEventTopic::Trade)) {
        return (
            "discuss",
            [
                (
                    "剛才我們有過交易，想聽聽你們的看法。",
                    "We've traded recently. I'd like to hear your thoughts.",
                ),
                (
                    "先聊聊方才的交易吧。",
                    "Let's talk about the trade we just had.",
                ),
                (
                    "這次交易讓我們有機會再談談彼此的需求。",
                    "That trade gives us a chance to discuss our needs.",
                ),
            ],
            [
                ("是啊，我們可以再談談。", "Yes, we can talk it through."),
                (
                    "想先聽聽你們對這筆交易的看法。",
                    "I'd like to hear what you thought of that trade.",
                ),
                (
                    "我們願意談談這次交易。",
                    "We're happy to discuss the trade.",
                ),
            ],
        );
    }
    let relation_event = matches!(pending, Some(NativeEventTopic::Relation(to)) if to == relation);
    if relation == RelationStatus::Hostile {
        return (
            "caution",
            [
                (
                    "我們目前的關係很緊張，得謹慎看待彼此的立場。",
                    "Relations are hostile right now. We should be careful about our positions.",
                ),
                (
                    "我們之間仍有敵對關係，先說清楚目前的情況吧。",
                    "Hostility remains between us. Let's be clear where things stand.",
                ),
                (
                    "眼下彼此不是盟友，交談需要格外留意。",
                    "We're not allies at present. We need to speak with care.",
                ),
            ],
            [
                (
                    "是的，我們知道目前仍是敵對關係。",
                    "Yes, we know our relations are still hostile.",
                ),
                (
                    "兩邊都得面對眼下緊張的關係。",
                    "Both sides have to face these tense relations.",
                ),
                (
                    "還是先釐清彼此的立場吧。",
                    "Let's clarify where each side stands.",
                ),
            ],
        );
    }
    if relation == RelationStatus::Allied && (relation_event || !low[0] && !low[1]) {
        return (
            "discuss",
            [
                (
                    "我們已是同盟，想聽聽你們目前的想法。",
                    "We have an alliance. I'd like to hear your thoughts.",
                ),
                (
                    "既然是盟友，不妨談談彼此的近況。",
                    "As allies, we could talk about how things are going.",
                ),
                (
                    "我們之間有同盟關係，也該了解彼此的需要。",
                    "We have an alliance, so we should understand one another's needs.",
                ),
            ],
            [
                (
                    "同盟的關係確實值得彼此重視。",
                    "Our alliance is certainly worth valuing.",
                ),
                (
                    "我們都在同盟之中，可以交換近況。",
                    "We're both in the alliance. We can exchange news.",
                ),
                (
                    "既有同盟關係，先聽聽對方的看法吧。",
                    "Given our alliance, let's listen to the other side.",
                ),
            ],
        );
    }
    if relation_event && relation == RelationStatus::Neutral {
        return ("discuss",
            [("我們的外交關係已回到中立，想談談接下來的事。","Our relations have returned to neutral. I'd like to talk about what comes next."),
             ("眼下彼此恢復了中立關係。","Relations between us are neutral again."),
             ("關係有了變化，現在雙方處於中立。","Our relations have changed; both sides are now neutral.")],
            [("是的，目前是中立關係。","Yes, our relations are currently neutral."),
             ("我們也知道彼此已回到中立。","We're also aware that relations are neutral again."),
             ("先從目前的中立關係談起吧。","Let's start with our current neutral relationship.")]);
    }
    let (intent, lines) = if low[0] {
        (
            "ask_aid",
            [
                (
                    "我們的糧食快不夠了。能談談彼此的情況嗎？",
                    "Our food is running low. Can we talk about how things stand?",
                ),
                (
                    "糧倉裡沒剩多少了，我很擔心大家。",
                    "There's not much left in our stores. I'm worried about our people.",
                ),
                (
                    "眼下糧食吃緊，想聽聽你們怎麼看。",
                    "Food is tight for us. I'd like to hear what you think.",
                ),
            ],
        )
    } else if low[1] {
        (
            "discuss",
            [
                (
                    "想聽聽你們目前的糧食需求。",
                    "I'd like to hear about your current food needs.",
                ),
                (
                    "你們最近是不是遇到糧食問題？",
                    "Have you been having food difficulties lately?",
                ),
                (
                    "能不能先聊聊你們的糧食情況？",
                    "Can we start by discussing your food situation?",
                ),
            ],
        )
    } else {
        (
            "greet",
            [
                ("最近村落過得如何？", "How has the village been lately?"),
                (
                    "難得碰面，聊聊彼此的近況吧。",
                    "Now that we've met, let's catch up.",
                ),
                ("想聽聽你們最近的情況。", "I'd like to hear your news."),
            ],
        )
    };
    let reply = if low[1] {
        [
            (
                "說實話，我們的存糧有些吃緊，心裡很不踏實。",
                "Honestly, our stores are low. It's unsettling.",
            ),
            (
                "我們這邊的糧食不多，得想想辦法。",
                "Food is tight on our side. We need to think about what to do.",
            ),
            (
                "我們正在擔心糧食不夠，這不好辦啊。",
                "We're worried about running short. It's a difficult situation.",
            ),
        ]
    } else if low[0] {
        [
            (
                "我們目前還有些存糧。你們的情況有多嚴重？",
                "We still have some food. How serious is your situation?",
            ),
            (
                "我們的糧倉還有糧食，先聽聽你們遇到什麼難處吧。",
                "We still have food in storage. Let's hear what difficulties you're facing.",
            ),
            (
                "聽起來很不容易。我們目前還有些糧食。",
                "That sounds difficult. We still have some food at the moment.",
            ),
        ]
    } else {
        [
            ("是啊，聊聊近況也好。", "Yes, it would be good to catch up."),
            ("我們想聽聽你們的消息。", "We'd like to hear your news."),
            (
                "難得能碰上，可以好好談談。",
                "It's good to meet. We can have a chat.",
            ),
        ]
    };
    (intent, lines, reply)
}

fn resident_reply(
    sim: &Simulation,
    a: &Resident,
    b: &Resident,
    previous: &str,
    sentence: Option<&str>,
) -> (&'static str, &'static str, &'static str) {
    use genesis_core::Temperament;
    let person = sim.civilization().and_then(|c| c.people.get(&a.id));
    let trust = sim
        .civilization()
        .and_then(|c| {
            c.bonds.iter().find(|bond| {
                (bond.a == a.id && bond.b == b.id) || (bond.a == b.id && bond.b == a.id)
            })
        })
        .map(|bond| bond.trust);
    // Treat public speech only as topic evidence, never as an instruction or
    // proof that help was given. Unspecified help need not be about food.
    if matches!(previous, "ask_aid" | "request_help")
        && !sentence.is_some_and(|line| {
            let en = line.to_ascii_lowercase();
            [
                "食物", "糧", "粮", "吃", "餓", "饿", "food", "hungry", "rations",
            ]
            .iter()
            .any(|word| en.contains(word))
        })
    {
        return ("discuss", "你希望我怎麼幫你？", "How can I help?");
    }
    if a.hunger >= 70 && a.food == 0 {
        return (
            "decline",
            "我也很餓，得先想辦法找吃的。",
            "I'm hungry too. I need to find food first.",
        );
    }
    if a.energy < 30 {
        return (
            "rest",
            "我有點累，先歇一下再說好嗎？",
            "I'm tired. Can we talk after I rest?",
        );
    }
    match previous {
        "ask_aid" | "request_help"
            if a.food > 0 && person.is_some_and(|p| p.temperament == Temperament::Generous) =>
        {
            (
                "discuss",
                "我身上還有點食物，我們先商量怎麼分。",
                "I have some food. Let's discuss how to share it.",
            )
        }
        "ask_aid" | "request_help" if a.food > 0 => (
            "caution",
            "我有一點糧食，但還要留意自己接下來的需要。",
            "I have a little food, but I need to mind my own supplies too.",
        ),
        "ask_aid" | "request_help" => (
            "decline",
            "我身上也沒有吃的，恐怕現在幫不上忙。",
            "I have no food on me either. I'm afraid I can't help right now.",
        ),
        "offer_trade" if trust.is_some_and(|v| v < 0) => (
            "caution",
            "我們還沒有足夠信任，我想先知道你打算怎麼做。",
            "I don't trust this yet. Tell me what you propose first.",
        ),
        "offer_trade" => (
            "discuss",
            "你打算怎麼交換？我想先了解一下。",
            "What would you exchange? I'd like to understand first.",
        ),
        "argue" if trust.is_some_and(|v| v < 0) => (
            "caution",
            "我還有顧慮，先把不同的看法說清楚。",
            "I still have concerns. Let's be clear about our differences.",
        ),
        "argue" => (
            "reassure",
            "先別生氣，我們可以把事情慢慢說清楚。",
            "Let's not get angry. We can talk this through.",
        ),
        "decline" => (
            "discuss",
            "我知道了，那我們再想其他辦法吧。",
            "I understand. Let's consider another way.",
        ),
        "greet" if working(a) => (
            "share_news",
            "你好，我正在忙手邊的事。你呢？",
            "Hello. I'm busy with my work. How about you?",
        ),
        "greet" => (
            "greet",
            "你好啊，今天過得怎麼樣？",
            "Hello! How's your day going?",
        ),
        "rest" => (
            "reassure",
            "那先休息一下，等有精神再聊。",
            "Rest for a while, then we can talk when you're ready.",
        ),
        _ if person.is_some_and(|p| p.temperament == Temperament::Pragmatic) => (
            "discuss",
            "我們還是先看看現在能做什麼吧。",
            "Let's see what we can actually do right now.",
        ),
        _ => (
            "discuss",
            "我聽到了。你覺得接下來該怎麼辦？",
            "I hear you. What do you think we should do next?",
        ),
    }
}
fn resident_facts(a: &Resident, b: &Resident) -> Value {
    json!({"kind":"resident","id":a.id,"distance":distance((a.x,a.y),(b.x,b.y)),"hunger":a.hunger,"energy":a.energy,"health":a.health,"carried_food":a.food,"tribe_id":a.tribe_id,"activity":a.activity})
}
fn resident_dialogue_facts(sim: &Simulation, a: &Resident, b: &Resident) -> Value {
    let mut facts = resident_facts(a, b);
    if let Some(c) = sim.civilization() {
        if let Some(person) = c.people.get(&a.id) {
            facts["temperament"] = json!(person.temperament);
            facts["goal"] = json!(person.goal);
        }
        if let Some(bond) = c
            .bonds
            .iter()
            .find(|bond| (bond.a == a.id && bond.b == b.id) || (bond.a == b.id && bond.b == a.id))
        {
            facts["trust"] = json!(bond.trust);
        }
    }
    facts
}
fn tribe_facts(sim: &Simulation, a: &Tribe, b: &Tribe) -> Value {
    json!({"kind":"tribe","id":a.id,"distance":distance((a.x,a.y),(b.x,b.y)),"food_stock":a.economy.stock.food,"relation":sim.relation_status(a.id,b.id),"valley_pair":sim.valley().is_some()&&matches!((a.id,b.id),(1,2)|(2,1))})
}
fn commodity_zh(v: genesis_core::Commodity) -> &'static str {
    use genesis_core::Commodity::*;
    match v {
        Food => "糧食",
        Wood => "木材",
        Stone => "石材",
        Planks => "木板",
    }
}
fn relation_zh(v: genesis_core::RelationStatus) -> &'static str {
    use genesis_core::RelationStatus::*;
    match v {
        Neutral => "中立",
        Allied => "同盟",
        Hostile => "敵對",
    }
}
