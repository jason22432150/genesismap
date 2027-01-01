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
        let mut sim = fixture(1000);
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
            assert!(before == sim.snapshot());
        }
        assert_eq!(a.view(), b.view());
        let view: Value = serde_json::from_str(&a.view()).unwrap();
        let groups = view["groups"].as_array().unwrap();
        assert!(!groups.is_empty());
        assert!(groups.len() <= 24);
        assert!(groups
            .iter()
            .all(|g| g["turns"].as_array().unwrap().len() <= 16));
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
use genesis_core::{DiplomaticEvent, EconomyEvent, Event, EventKind, Resident, Simulation, Tribe};
use serde_json::{json, Value};
use std::collections::{BTreeSet, VecDeque};

const MAX_GROUPS: usize = 24;
const MAX_TURNS: usize = 16;
const MAX_EVENTS: usize = 8;
const MAX_SEEN: usize = MAX_GROUPS * MAX_TURNS * 2;
const DIALOGUE_INTERVAL: u64 = 12;
const RESIDENT_RANGE: u64 = 4;
const TRIBE_RANGE: u64 = 24;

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
        json!({"id":self.id,"source":if self.serial.is_some(){"model"}else{"native"},"speaker_kind":kind(self.speaker),"speaker_id":self.speaker.subject(),"tick":self.tick,"text_zh":self.text_zh,"text_en":self.text_en,"intent":self.intent,"proposal":self.proposal,"status":self.status,"error":self.error,"facts":self.facts})
    }
    fn context(&self) -> Option<Value> {
        (!self.intent.is_empty() && !matches!(self.status.as_str(),"failure"|"rejected"|"fallback"|"paused"|"cancelled"|"outcome_untracked")).then(||json!({"speaker_kind":kind(self.speaker),"speaker_id":self.speaker.subject(),"tick":self.tick,"intent":self.intent}))
    }
}
struct Group {
    pair: Pair,
    turns: VecDeque<Turn>,
    events: VecDeque<Value>,
}
impl Group {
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
    fn push(&mut self, turn: Turn) {
        self.turns.push_back(turn);
        if self.turns.len() > MAX_TURNS {
            self.turns.pop_front();
        }
    }
    fn view(&self) -> Value {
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
        json!({"id":self.pair.key(),"title_zh":format!("{label} {a} ↔ {label} {b}"),"title_en":format!("{english} {a} ↔ {english} {b}"),"kind":kind(self.pair.first),"participants":[{"kind":kind(self.pair.first),"id":a},{"kind":kind(self.pair.second),"id":b}],"turns":self.turns.iter().map(Turn::view).collect::<Vec<_>>(),"events":self.events})
    }
}
#[derive(Default)]
pub(crate) struct DialogueLedger {
    enabled: bool,
    revision: u64,
    groups: VecDeque<Group>,
    seen: VecDeque<u64>,
    last_native_tick: Option<u64>,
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
        self.touch();
    }
    pub(crate) fn reset_assignments(&mut self) {
        let mut changed = false;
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
    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }
    fn touch(&mut self) {
        self.revision = self.revision.saturating_add(1)
    }
    pub(crate) fn view(&self) -> String {
        json!({"enabled":self.enabled,"revision":self.revision.to_string(),"groups":self.groups.iter().map(Group::view).collect::<Vec<_>>()}).to_string()
    }
    fn group(&mut self, pair: Pair) -> &mut Group {
        if let Some(index) = self.groups.iter().position(|g| g.pair == pair) {
            return &mut self.groups[index];
        }
        if self.groups.len() == MAX_GROUPS {
            self.groups.pop_front();
        }
        self.groups.push_back(Group {
            pair,
            turns: VecDeque::new(),
            events: VecDeque::new(),
        });
        self.groups.back_mut().expect("inserted group")
    }
    pub(crate) fn context(
        &self,
        sim: &Simulation,
        actor: AgentId,
        max_turns: usize,
    ) -> Option<DialogueContext> {
        if !self.enabled {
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
        self.seen.push_back(ticket.serial);
        if self.seen.len() > MAX_SEEN {
            self.seen.pop_front();
        }
        self.group(pair).push(turn);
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
                    if status == "queued" && t.status != "queued" {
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
    ) {
        let id = format!("native:{}:{}:{}", pair.key(), tick, speaker.subject());
        self.group(pair).push(Turn {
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
        });
        self.touch();
    }
    pub(crate) fn observe_native(&mut self, sim: &Simulation, events: &[Event]) {
        if !self.enabled {
            return;
        }
        let mut attached = 0;
        for event in events {
            let info=match event.kind{
                EventKind::Economy{event:EconomyEvent::Traded{from,to,offer,offer_count,request,request_count}}=>Some((from,to,format!("觀察到部落 {from} 與 {to} 交易：{offer_count} {}／{request_count} {}。",commodity_zh(offer),commodity_zh(request)),format!("Observed trade between tribes {from} and {to}: {offer_count} {offer:?} / {request_count} {request:?}."))),
                EventKind::Diplomacy{event:DiplomaticEvent::Changed{action,from,to,..}}=>Some((action.actor,action.target,format!("觀察到外交關係：{} → {}。",relation_zh(from),relation_zh(to)),format!("Observed diplomatic relation: {from:?} → {to:?}."))),
                _=>None
            };
            if let Some((a, b, zh, en)) = info {
                if let Some(group) = Pair::new(AgentId::Tribe(a), AgentId::Tribe(b))
                    .and_then(|p| self.groups.iter_mut().find(|g| g.pair == p))
                {
                    group
                        .events
                        .push_back(json!({"tick":event.tick,"text_zh":zh,"text_en":en}));
                    if group.events.len() > MAX_EVENTS {
                        group.events.pop_front();
                    }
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
        if !tick.is_multiple_of(DIALOGUE_INTERVAL) || self.last_native_tick == Some(tick) {
            return;
        }
        self.last_native_tick = Some(tick);
        // Sample at most one actor per category. A nearest-peer linear scan,
        // never all pairs, even in a 1000-resident simulation.
        let residents = sim.residents();
        let sample = (tick / DIALOGUE_INTERVAL) as usize;
        if let Some(a) = residents
            .get(sample % residents.len().max(1))
            .filter(|r| r.health > 0)
        {
            if let Some(b) = resident_peer(&residents, a) {
                let (sa, sb) = (AgentId::Resident(a.id), AgentId::Resident(b.id));
                let pair = Pair::new(sa, sb).expect("distinct residents");
                let (intent, lines) = if a.hunger >= 70 && a.food == 0 {
                    (
                        "ask_aid",
                        [
                            (
                                "肚子好餓，你知道哪裡有吃的嗎？",
                                "I'm so hungry. Do you know where to find food?",
                            ),
                            (
                                "我手邊沒吃的了，能問問你嗎？",
                                "I've got nothing to eat. Can I ask you about food?",
                            ),
                            (
                                "有點撐不住了，附近有什麼能吃的嗎？",
                                "I'm really struggling with hunger. Anything to eat nearby?",
                            ),
                        ],
                    )
                } else if a.energy < 30 {
                    (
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
                                "我的腿好沉，得休息一下。",
                                "My legs feel heavy. I need a rest.",
                            ),
                        ],
                    )
                } else {
                    (
                        "greet",
                        [
                            ("嘿，你還好嗎？", "Hey, how are you holding up?"),
                            ("你好，今天過得還順利嗎？", "Hello. How's your day going?"),
                            ("嗨，見到你了。最近還好嗎？", "Hi there. How are you doing?"),
                        ],
                    )
                };
                let reply = if intent == "ask_aid" && b.food == 0 {
                    [
                        (
                            "我身上也沒吃的，真讓人著急。",
                            "I've got nothing to eat either. It's worrying.",
                        ),
                        (
                            "我也找不到手邊能吃的東西。",
                            "I don't have anything to eat on me either.",
                        ),
                        (
                            "唉，我手上也空著，得想想辦法。",
                            "Ah, I'm empty-handed too. We need to think.",
                        ),
                    ]
                } else if intent == "ask_aid" {
                    [
                        (
                            "我身上有點吃的，不過也得顧著自己。",
                            "I do have some food, though I have to look after myself too.",
                        ),
                        (
                            "我手邊還有吃的，咱們先說說情況吧。",
                            "I've got some food. Let's talk about the situation first.",
                        ),
                        (
                            "我還有吃的，你是餓得很難受嗎？",
                            "I have some food. Is the hunger getting bad?",
                        ),
                    ]
                } else if b.energy < 30 {
                    [
                        (
                            "我也累壞了，真想歇一會。",
                            "I'm worn out too. I'd love a rest.",
                        ),
                        ("我也沒多少力氣了。", "I'm running low on energy myself."),
                        (
                            "老實說，我現在也想休息。",
                            "Honestly, I could use a rest too.",
                        ),
                    ]
                } else if b.hunger >= 70 && b.food == 0 {
                    [
                        (
                            "還撐得住，就是肚子餓得慌。",
                            "I'm holding up, but I'm terribly hungry.",
                        ),
                        (
                            "我現在最擔心的是沒吃的。",
                            "What worries me most right now is having no food.",
                        ),
                        (
                            "我也得想想怎麼填飽肚子。",
                            "I need to think about getting something to eat too.",
                        ),
                    ]
                } else if intent == "rest" {
                    [
                        ("嗯，你先喘口氣吧。", "Sure, catch your breath."),
                        (
                            "別勉強自己，歇會兒也好。",
                            "Don't push yourself. A rest sounds good.",
                        ),
                        (
                            "知道了，你看起來很需要休息。",
                            "I understand. You need some rest.",
                        ),
                    ]
                } else {
                    [
                        ("我還撐得住，你呢？", "I'm managing. How about you?"),
                        (
                            "還不錯，能跟你說說話真好。",
                            "Not too bad. It's nice to talk to you.",
                        ),
                        (
                            "目前還好，希望你也沒事。",
                            "I'm doing all right for now. I hope you are too.",
                        ),
                    ]
                };
                let (zh, en) = variant(lines, tick, a.id);
                let (reply_zh, reply_en) = variant(reply, tick, b.id);
                let facts_a = resident_facts(a, b);
                let facts_b = resident_facts(b, a);
                self.native_turn(
                    pair,
                    sa,
                    tick,
                    intent,
                    (zh.into(), en.into()),
                    Some(json!({"actor":facts_a,"peer":facts_b})),
                );
                self.native_turn(
                    pair,
                    sb,
                    tick,
                    "share_news",
                    (reply_zh.into(), reply_en.into()),
                    Some(json!({"actor":facts_b,"peer":facts_a})),
                );
            }
        }
        let tribes = living_tribes(sim, &residents);
        if let Some(a) = tribes.get(sample % tribes.len().max(1)) {
            if let Some(b) = tribe_peer(&tribes, a, sim.valley().is_some()) {
                let (sa, sb) = (AgentId::Tribe(a.id), AgentId::Tribe(b.id));
                let pair = Pair::new(sa, sb).expect("distinct tribes");
                let (intent, lines) = if a.economy.stock.food < 4 {
                    ("ask_aid",[("我們的糧食快不夠了。能談談彼此的情況嗎？","Our food is running low. Can we talk about how things stand?"),("糧倉裡沒剩多少了，我很擔心大家。","There's not much left in our stores. I'm worried about our people."),("眼下糧食吃緊，想聽聽你們怎麼看。","Food is tight for us. I'd like to hear what you think.")])
                } else {
                    (
                        "discuss",
                        [
                            (
                                "我們現在還有糧食，你們那邊情況如何？",
                                "We still have food. How are things on your side?",
                            ),
                            (
                                "想跟你們聊聊糧食的事，最近還好嗎？",
                                "I'd like to talk about food. How are you getting on?",
                            ),
                            (
                                "我們手邊還有些糧食，你們那邊呢？",
                                "We've still got some food. What about you?",
                            ),
                        ],
                    )
                };
                let reply = if b.economy.stock.food < 4 {
                    [
                        (
                            "說實話，我們的存糧也不多，心裡很不踏實。",
                            "Honestly, our stores are low too. It's unsettling.",
                        ),
                        (
                            "我們這邊的糧食也很吃緊。",
                            "Food is tight on our side as well.",
                        ),
                        (
                            "我們也正在擔心糧食不夠，這不好辦啊。",
                            "We're worried about running short too. It's a difficult situation.",
                        ),
                    ]
                } else if intent == "ask_aid" {
                    [("我們目前還有些存糧。你們的情況有多嚴重？","We still have some food. How serious is your situation?"),("我們的糧倉還有糧食，先聽聽你們遇到什麼難處吧。","We still have food in storage. Let's hear what difficulties you're facing."),("聽起來很不容易。我們目前還有些糧食。","That sounds difficult. We still have some food at the moment.")]
                } else {
                    [
                        (
                            "我們手頭還有些糧食，暫時不用發愁。",
                            "We still have some food. It's not an immediate worry.",
                        ),
                        (
                            "目前還有存糧，你們想聊些什麼？",
                            "We have food in storage for now. What did you want to discuss?",
                        ),
                        (
                            "眼下還有糧食，能談談近況也好。",
                            "We have food at the moment. It would be good to talk.",
                        ),
                    ]
                };
                let (zh, en) = variant(lines, tick, a.id);
                let (reply_zh, reply_en) = variant(reply, tick, b.id);
                let facts_a = tribe_facts(sim, a, b);
                let facts_b = tribe_facts(sim, b, a);
                self.native_turn(
                    pair,
                    sa,
                    tick,
                    intent,
                    (zh.into(), en.into()),
                    Some(json!({"actor":facts_a,"peer":facts_b})),
                );
                self.native_turn(
                    pair,
                    sb,
                    tick,
                    "share_news",
                    (reply_zh.into(), reply_en.into()),
                    Some(json!({"actor":facts_b,"peer":facts_a})),
                );
            }
        }
    }
}
fn variant<'a>(lines: [(&'a str, &'a str); 3], tick: u64, id: u64) -> (&'a str, &'a str) {
    lines[((tick / DIALOGUE_INTERVAL).wrapping_add(id) % 3) as usize]
}
fn resident_facts(a: &Resident, b: &Resident) -> Value {
    json!({"kind":"resident","id":a.id,"distance":distance((a.x,a.y),(b.x,b.y)),"hunger":a.hunger,"energy":a.energy,"health":a.health,"carried_food":a.food,"tribe_id":a.tribe_id})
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
