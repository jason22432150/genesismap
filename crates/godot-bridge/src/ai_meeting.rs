//! Session-only, typed, host-ticket-bound diplomatic meetings.

use genesis_ai::{AgentId, Ticket};
use genesis_core::{
    BilateralAgreement, BilateralReadiness, DiplomaticEvent, DiplomaticRejection, Event, EventKind,
    Relation, RelationStatus, Simulation,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::VecDeque;

const MAX_MEETINGS: usize = 24;
/// User preference captured exactly once at meeting creation/request.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) struct MeetingLimit(usize);
impl Default for MeetingLimit {
    fn default() -> Self {
        Self(24)
    }
}
impl MeetingLimit {
    pub fn from_i64(value: i64) -> Option<Self> {
        match value {
            12 | 24 | 36 | 48 => Some(Self(value as usize)),
            _ => None,
        }
    }
    pub fn attempts(self) -> usize {
        self.0
    }
    pub fn deadline_ms(self) -> u64 {
        self.0 as u64 * 15_000
    }
    pub fn deadline_seconds(self) -> u64 {
        self.deadline_ms() / 1000
    }
}

const MEETING_REOPEN_MS: u64 = 30_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Intent {
    Invite,
    Discuss,
    Propose,
    Accept,
    Decline,
    Defer,
    End,
}

#[derive(Debug)]
pub(crate) struct MeetingResponse {
    intent: Intent,
    proposal: Option<BilateralAgreement>,
    speech: String,
}

/// No ordinary game action in meeting mode. The transport does not supply
/// actor, target, proposal version or authority; those derive from the
/// immutable host binding. Public text passes the existing dialogue validator.
pub(crate) fn parse_response(raw: &str) -> Option<MeetingResponse> {
    if raw.len() > genesis_ai::MAX_RESPONSE_BYTES {
        return None;
    }
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Wire {
        action: String,
        meeting_intent: Intent,
        proposal: Option<BilateralAgreement>,
        speech: String,
    }
    let wire: Wire = serde_json::from_str(raw).ok()?;
    if wire.action != "wait" {
        return None;
    }
    let intent = wire.meeting_intent;
    if (intent == Intent::Propose) != wire.proposal.is_some() {
        return None;
    }
    let text = &wire.speech;
    if !text.chars().any(char::is_alphabetic) || text.chars().count() > 80 {
        return None;
    }
    let speech_wire = json!({"action":"wait","speech_intent":"discuss","speech":text});
    genesis_ai::dialogue_wire::parse_turn(&speech_wire.to_string()).ok()?;
    if intent == Intent::Discuss && normalized_discussion(text).is_none() {
        return None;
    }
    Some(MeetingResponse {
        intent,
        proposal: wire.proposal,
        speech: wire.speech,
    })
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Phase {
    Inviting,
    AwaitingResponse,
    Discussing,
    Proposed,
    AwaitingConfirmation,
    Confirmed,
    Rejected,
    Declined,
    Deferred,
    Broken,
    NoConsensus,
    Expired,
    Cancelled,
}
impl Phase {
    fn active(self) -> bool {
        matches!(
            self,
            Self::Inviting
                | Self::AwaitingResponse
                | Self::Discussing
                | Self::Proposed
                | Self::AwaitingConfirmation
        )
    }
    fn agenda_stage(self) -> &'static str {
        match self {
            Self::Inviting | Self::AwaitingResponse => "opening",
            Self::Discussing => "discussion",
            Self::Proposed => "proposal",
            Self::AwaitingConfirmation => "confirmation",
            _ => "result",
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct PairStamp {
    relation: Option<Relation>,
    leaders: [Option<u64>; 2],
    world_seed: u64,
}
impl PairStamp {
    fn current(sim: &Simulation, a: u64, b: u64) -> Option<Self> {
        if !sim.bilateral_contact(a, b) {
            return None;
        }
        let civilization = sim.civilization()?;
        Some(Self {
            relation: sim.relation_record(a, b),
            leaders: [
                civilization.cultures.get(&a)?.leader,
                civilization.cultures.get(&b)?.leader,
            ],
            world_seed: sim.seed(),
        })
    }
    fn legal_agreement(self) -> Option<BilateralAgreement> {
        match self.relation.map_or(RelationStatus::Neutral, |r| r.status) {
            RelationStatus::Neutral => Some(BilateralAgreement::Pact),
            RelationStatus::Hostile => Some(BilateralAgreement::Peace),
            RelationStatus::Allied => None,
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct Offer {
    token: u64,
    proposer: u64,
    agreement: BilateralAgreement,
    /// The other party must explicitly accept, then the proposer separately
    /// confirms the very same host-generated offer version.
    peer_accepted: bool,
}
impl Offer {
    fn view(self) -> Value {
        json!({
            "token": self.token.to_string(),
            "proposer":self.proposer,
            "agreement":self.agreement,
            "peer_accepted":self.peer_accepted,
        })
    }
}

#[derive(Debug)]
pub(crate) struct MeetingContext {
    pub id: u64,
    pub version: u64,
    pub input: Value,
    actor: AgentId,
    epoch: u64,
    offer_token: Option<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct MeetingBinding {
    id: u64,
    version: u64,
    epoch: u64,
    offer_token: Option<u64>,
    pub ticket: Ticket,
}

#[derive(Debug)]
struct Turn {
    ticket: Ticket,
    tick: u64,
    intent: Intent,
    proposal: Option<BilateralAgreement>,
    offer_token: Option<u64>,
    speech: String,
}
impl Turn {
    fn public_intent(&self) -> Value {
        json!({"speaker_id":self.ticket.agent.subject(),"intent":self.intent,"proposal":self.proposal,"proposal_token":self.offer_token.map(|v|v.to_string()),"tick":self.tick,"public_speech":self.speech})
    }
    fn view(&self, meeting_id: u64) -> Value {
        let text = &self.speech;
        json!({
            "id":format!("meeting:{meeting_id}:{}",self.ticket.serial),
            "speaker_kind":"tribe","speaker_id":self.ticket.agent.subject(),
            "source":"model","tick":self.tick,"text_zh":text,"text_en":text,
            "intent":self.intent,"proposal":self.proposal,
            "proposal_token":self.offer_token.map(|v|v.to_string()),
            "status":"recorded","error":null,"facts":null,
        })
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum InvalidMeetingResponse {
    Intent,
    RepeatedDiscussion,
}
fn normalized_discussion(text: &str) -> Option<String> {
    let normalized: String = text
        .chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect();
    // Require actual words rather than blank, punctuation or a numeric marker.
    // This is a structural test, not consent or semantic inference.
    (normalized.chars().filter(|c| c.is_alphabetic()).count() >= 2).then_some(normalized)
}

struct Meeting {
    id: u64,
    version: u64,
    epoch: u64,
    pair: [u64; 2],
    stamp: PairStamp,
    expected: u64,
    deadline_ms: u64,
    phase: Phase,
    reason: Option<&'static str>,
    terminal_ms: Option<u64>,
    bound: Option<MeetingBinding>,
    offer: Option<Offer>,
    turns: Vec<Turn>,
    native_event: Option<Event>,
    attempts: usize,
    limit: MeetingLimit,
    invalid_retry_used: bool,
    native_wait: Option<(u64, u64)>, // current Tick, ready Tick
    native_rejection: Option<DiplomaticRejection>,
}
impl Meeting {
    fn includes(&self, actor: u64) -> bool {
        self.pair.contains(&actor)
    }
    fn other(&self, actor: u64) -> u64 {
        if actor == self.pair[0] {
            self.pair[1]
        } else {
            self.pair[0]
        }
    }
    fn valid(&self, sim: &Simulation) -> bool {
        PairStamp::current(sim, self.pair[0], self.pair[1]) == Some(self.stamp)
    }
    fn matches_binding(&self, binding: MeetingBinding, epoch: u64) -> bool {
        self.phase.active()
            && self.bound == Some(binding)
            && self.epoch == epoch
            && self.version == binding.version
            && self.offer.map(|o| o.token) == binding.offer_token
    }
    fn discussion_sides(&self) -> Vec<u64> {
        self.pair
            .iter()
            .copied()
            .filter(|actor| {
                self.turns
                    .iter()
                    .any(|t| t.ticket.agent.subject() == *actor && t.intent == Intent::Discuss)
            })
            .collect()
    }
    fn discussion_ready(&self) -> bool {
        self.discussion_sides().len() == 2
    }
    /// Opening and the first two discussion turns remain available. After
    /// both spoke, any proposed native agreement must be ready before another
    /// dispatch; once offered, all later dispatches retain that exact offer.
    fn native_readiness(&self, sim: &Simulation) -> Option<BilateralReadiness> {
        let (actor, agreement) = if let Some(offer) = self.offer {
            (offer.proposer, offer.agreement)
        } else if self.phase == Phase::Discussing && self.discussion_ready() {
            (self.expected, self.stamp.legal_agreement()?)
        } else {
            return None;
        };
        Some(sim.bilateral_agreement_readiness(actor, self.other(actor), agreement))
    }
    fn native_dispatch_ready(&self, sim: &Simulation) -> bool {
        matches!(
            self.native_readiness(sim),
            None | Some(BilateralReadiness::Ready)
        )
    }
    fn native_wait_fields(&self) -> Value {
        let (current, ready) = self.native_wait.unzip();
        json!({
            "native_ready_tick":ready,
            "native_current_tick":current,
            "native_wait_remaining_ticks":self.native_wait.map(|(current,ready)|ready.saturating_sub(current)),
            "native_rejection":self.native_rejection,
        })
    }
    fn allowed_intents(&self) -> Vec<Intent> {
        use Intent::*;
        match self.phase {
            Phase::Inviting => vec![Invite, Defer, End],
            Phase::AwaitingResponse => vec![Accept, Decline, Defer, End],
            Phase::Discussing => {
                let mut out = vec![Discuss, Decline, Defer, End];
                if self.discussion_ready() && self.stamp.legal_agreement().is_some() {
                    out.push(Propose);
                }
                out
            }
            Phase::Proposed => {
                let mut out = vec![Discuss, Decline, Defer, End];
                if self
                    .offer
                    .is_some_and(|offer| offer.proposer != self.expected && !offer.peer_accepted)
                {
                    out.push(Accept);
                }
                out
            }
            Phase::AwaitingConfirmation => {
                let mut out = vec![Decline, Defer, End];
                if self
                    .offer
                    .is_some_and(|offer| offer.proposer == self.expected && offer.peer_accepted)
                {
                    out.push(Accept);
                }
                out
            }
            _ => Vec::new(),
        }
    }
    fn rejection(&self, response: &MeetingResponse) -> Option<InvalidMeetingResponse> {
        if !self.allowed_intents().contains(&response.intent)
            || response
                .proposal
                .is_some_and(|p| Some(p) != self.stamp.legal_agreement())
        {
            return Some(InvalidMeetingResponse::Intent);
        }
        if response.intent == Intent::Discuss {
            let Some(text) = normalized_discussion(&response.speech) else {
                return Some(InvalidMeetingResponse::Intent);
            };
            if self
                .turns
                .iter()
                .filter(|turn| turn.intent == Intent::Discuss)
                .any(|turn| normalized_discussion(&turn.speech).is_some_and(|old| old == text))
            {
                return Some(InvalidMeetingResponse::RepeatedDiscussion);
            }
        }
        None
    }
    /// A returned invalid intent is not participant speech. The first bad
    /// completion gets one correction under a fresh exact ticket, preserving
    /// participant, phase and current offer token. No new budget or worker.
    fn invalidate_response(&mut self, now: u64, invalid: InvalidMeetingResponse) -> &'static str {
        if !self.invalid_retry_used && self.attempts < self.limit.attempts() {
            self.invalid_retry_used = true;
            self.bound = None;
            self.version = self.version.saturating_add(1);
            self.reason = Some("retry_invalid_response");
            "retry_invalid_response"
        } else if invalid == InvalidMeetingResponse::RepeatedDiscussion {
            self.finish(Phase::NoConsensus, "repeated_discussion", now);
            "repeated_discussion"
        } else {
            self.finish(Phase::Deferred, "invalid_meeting_intent", now);
            "invalid_meeting_intent"
        }
    }
    fn finish(&mut self, phase: Phase, reason: &'static str, now: u64) {
        self.phase = phase;
        self.reason = Some(reason);
        self.terminal_ms = Some(now);
        self.bound = None;
        if self.native_wait.take().is_some() && phase != Phase::Rejected {
            self.native_rejection = None;
        }
        self.version = self.version.saturating_add(1);
    }
    fn view(&self) -> Value {
        let native_events = self
            .native_event
            .as_ref()
            .map(|event| {
                let (zh, en) = if matches!(
                    event.kind,
                    EventKind::Diplomacy {
                        event: DiplomaticEvent::Changed { .. }
                    }
                ) {
                    (
                        "原生核心已確認雙方協議。",
                        "The native core confirmed the bilateral agreement.",
                    )
                } else {
                    (
                        "原生核心拒絕協議，未改變關係。",
                        "The native core rejected the agreement; the relation did not change.",
                    )
                };
                vec![json!({"tick":event.tick,"text_zh":zh,"text_en":en,"native_event":event})]
            })
            .unwrap_or_default();
        let reason = if self.native_wait.is_some() {
            Some("waiting_for_native_cooldown")
        } else {
            self.reason
        };
        let mut view = json!({
            "id":format!("meeting:{}",self.id),"meeting_id":self.id.to_string(),
            "title_zh":format!("外交會議 {} ↔ {}",self.pair[0],self.pair[1]),
            "title_en":format!("Meeting {} ↔ {}",self.pair[0],self.pair[1]),
            "kind":"meeting","participants":self.pair.iter().map(|id|json!({"kind":"tribe","id":id})).collect::<Vec<_>>(),
            "turns":self.turns.iter().map(|t|t.view(self.id)).collect::<Vec<_>>(),"events":native_events,
            "meeting_state":self.phase,"status":self.phase,"reason":reason,"meeting_reason":reason,
            "expected_speaker":if self.phase.active(){Some(self.expected)}else{None},
            "waiting_for_model":self.bound.is_some(),"offer":self.offer.map(Offer::view),
            "attempts_dispatched":self.attempts,"attempts_limit":self.limit.attempts(),"attempts_remaining":self.limit.attempts().saturating_sub(self.attempts),"deadline_seconds":self.limit.deadline_seconds(),"invalid_retry_used":self.invalid_retry_used,
            "agenda_stage":self.phase.agenda_stage(),"discussion_sides":self.discussion_sides(),"discussion_ready":self.discussion_ready(),
        });
        view.as_object_mut().expect("object").extend(
            self.native_wait_fields()
                .as_object()
                .expect("object")
                .clone(),
        );
        view
    }
}

#[derive(Default)]
pub(crate) struct MeetingLedger {
    epoch: u64,
    last_id: u64,
    last_ticket: u64,
    last_now_ms: u64,
    revision: u64,
    groups: VecDeque<Meeting>,
    limit: MeetingLimit,
}
impl MeetingLedger {
    pub fn meeting_limit(&self) -> MeetingLimit {
        self.limit
    }
    pub fn set_meeting_limit(&mut self, limit: i64) -> Result<(), String> {
        let value = MeetingLimit::from_i64(limit).ok_or("invalid_meeting_limit")?;
        if self.limit != value {
            self.limit = value;
            self.touched();
        }
        Ok(())
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    fn touched(&mut self) {
        self.revision = self.revision.saturating_add(1);
    }
    fn clock(&mut self, now: u64) -> u64 {
        self.last_now_ms = self.last_now_ms.max(now);
        self.last_now_ms
    }
    pub fn clear_world(&mut self) {
        self.groups.clear();
        self.epoch = self.epoch.saturating_add(1);
        self.touched();
    }
    /// Identity and version only, never model text or undisclosed context.
    pub fn removal_impacts(&self, actors: &[AgentId]) -> Vec<Value> {
        self.groups
            .iter()
            .filter(|group| {
                group.phase.active()
                    && actors
                        .iter()
                        .any(|actor| matches!(actor, AgentId::Tribe(id) if group.includes(*id)))
            })
            .map(|group| {
                json!({
                    "kind":"active","id":group.id.to_string(),"version":group.version.to_string(),
                    "epoch":group.epoch.to_string(),"pair":group.pair,
                    "phase":group.phase,"expected":group.expected,
                    "binding":group.bound.map(|binding| json!({
                        "serial":binding.ticket.serial.to_string(),
                        "revision":binding.ticket.revision.to_string(),
                        "actor":binding.ticket.agent,
                    })),
                })
            })
            .collect()
    }

    pub fn cancel_actor(&mut self, actor: AgentId) {
        let AgentId::Tribe(id) = actor else { return };
        let mut changed = false;
        for group in &mut self.groups {
            if group.phase.active() && group.includes(id) {
                group.finish(Phase::Cancelled, "authorization_changed", self.last_now_ms);
                changed = true;
            }
        }
        if changed {
            self.touched();
        }
    }
    pub fn has_active(&self, actor: AgentId) -> bool {
        let AgentId::Tribe(id) = actor else {
            return false;
        };
        self.groups
            .iter()
            .any(|m| m.phase.active() && m.includes(id))
    }
    pub fn can_open(&self, sim: &Simulation, now_ms: u64, initiator: u64, peer: u64) -> bool {
        let now = now_ms.max(self.last_now_ms);
        PairStamp::current(sim, initiator, peer).is_some()
            && self.last_id < u64::MAX
            && !self.groups.iter().any(|m| {
                if m.phase.active() {
                    return m.includes(initiator) || m.includes(peer);
                }
                let same = m.pair.contains(&initiator) && m.pair.contains(&peer);
                same && m
                    .terminal_ms
                    .is_some_and(|end| now.saturating_sub(end) < MEETING_REOPEN_MS)
            })
            && (self.groups.len() < MAX_MEETINGS
                || self.groups.iter().any(|m| {
                    m.terminal_ms
                        .is_some_and(|end| now.saturating_sub(end) >= MEETING_REOPEN_MS)
                }))
    }
    pub fn open(
        &mut self,
        sim: &Simulation,
        now_ms: u64,
        initiator: u64,
        peer: u64,
    ) -> Option<u64> {
        self.open_with_limit(sim, now_ms, initiator, peer, self.limit)
    }
    pub fn open_with_limit(
        &mut self,
        sim: &Simulation,
        now_ms: u64,
        initiator: u64,
        peer: u64,
        limit: MeetingLimit,
    ) -> Option<u64> {
        let now = self.clock(now_ms);
        if !self.can_open(sim, now, initiator, peer) {
            return None;
        }
        if self.groups.len() == MAX_MEETINGS {
            let i = self.groups.iter().position(|m| {
                m.terminal_ms
                    .is_some_and(|end| now.saturating_sub(end) >= MEETING_REOPEN_MS)
            })?;
            self.groups.remove(i);
        }
        let stamp = PairStamp::current(sim, initiator, peer)?;
        let deadline_ms = now.checked_add(limit.deadline_ms())?;
        self.last_id = self.last_id.checked_add(1)?;
        let id = self.last_id;
        self.groups.push_back(Meeting {
            id,
            version: 1,
            epoch: self.epoch,
            pair: [initiator, peer],
            stamp,
            expected: initiator,
            deadline_ms,
            phase: Phase::Inviting,
            reason: None,
            terminal_ms: None,
            bound: None,
            offer: None,
            turns: Vec::new(),
            native_event: None,
            attempts: 0,
            limit,
            invalid_retry_used: false,
            native_wait: None,
            native_rejection: None,
        });
        self.touched();
        Some(id)
    }
    fn ready(&self, sim: &Simulation, now_ms: u64, actor: AgentId) -> Option<&Meeting> {
        let AgentId::Tribe(id) = actor else {
            return None;
        };
        let now = now_ms.max(self.last_now_ms);
        self.groups.iter().find(|m| {
            m.phase.active()
                && m.expected == id
                && m.bound.is_none()
                && m.attempts < m.limit.attempts()
                && now < m.deadline_ms
                && m.valid(sim)
                && m.native_dispatch_ready(sim)
        })
    }
    /// Readiness checks do not construct the model observation. Build the
    /// current typed context only after a physical worker slot is reserved.
    pub fn can_dispatch(&self, sim: &Simulation, now_ms: u64, actor: AgentId) -> bool {
        self.ready(sim, now_ms, actor).is_some()
    }
    pub fn context(&self, sim: &Simulation, now_ms: u64, actor: AgentId) -> Option<MeetingContext> {
        let m = self.ready(sim, now_ms, actor)?;
        let id = actor.subject();
        let agreement = m.stamp.legal_agreement();
        let allowed = m.allowed_intents();
        let tribes = sim.tribes();
        let residents = sim.residents();
        let civ = sim.civilization()?;
        let participants=m.pair.iter().filter_map(|&id| {
            let tribe=tribes.iter().find(|t|t.id==id)?;
            let culture=civ.cultures.get(&id)?;
            Some(json!({
                "id":id,"living":residents.iter().filter(|r|r.tribe_id==Some(id)&&r.health>0).count(),
                "food_stock":tribe.economy.stock.food,"leader":culture.leader,
                "legitimacy":culture.legitimacy,"faith":culture.faith,
            }))
        }).collect::<Vec<_>>();
        let input = json!({
            "meeting_id":m.id.to_string(),"version":m.version.to_string(),
            "speaker_id":id,"participants":participants,"phase":m.phase,
            "relation":sim.relation_status(m.pair[0],m.pair[1]),
            "current_tick":sim.tick(),"relation_cooldown_until":m.stamp.relation.map(|r|r.cooldown_until),
            "native_readiness":if m.native_readiness(sim).is_some(){Some("ready")}else{None},
            "requires_current_native_validation":true,

            "allowed_intents":allowed,"agenda_stage":m.phase.agenda_stage(),
            "discussion_sides":m.discussion_sides(),"discussion_ready":m.discussion_ready(),
            "potential_agreement":agreement,"allowed_proposals":agreement.filter(|_|allowed.contains(&Intent::Propose)).into_iter().collect::<Vec<_>>(),
            "proposal":m.offer.map(Offer::view),
            "turns_remaining":m.limit.attempts().saturating_sub(m.turns.len()),
            "attempts_limit":m.limit.attempts(),"deadline_seconds":m.limit.deadline_seconds(),"deadline_remaining_seconds":m.deadline_ms.saturating_sub(now_ms.max(self.last_now_ms)).div_ceil(1000),"attempts_remaining":m.limit.attempts().saturating_sub(m.attempts),"retry_invalid_response":m.reason==Some("retry_invalid_response"),
            "previous_intents":m.turns.iter().rev().take(6).rev().map(Turn::public_intent).collect::<Vec<_>>(),
            "related_world_events":civ.history.iter().rev().filter(|story|story.scope==genesis_core::Scope::Tribe && m.pair.contains(&story.actor)&&m.pair.contains(&story.target)).take(4).collect::<Vec<_>>(),

        });
        Some(MeetingContext {
            id: m.id,
            version: m.version,
            input,
            actor,
            epoch: m.epoch,
            offer_token: m.offer.map(|o| o.token),
        })
    }
    pub fn bind(&mut self, ctx: &MeetingContext, ticket: Ticket) -> Option<MeetingBinding> {
        if ticket.serial == 0
            || ticket.serial <= self.last_ticket
            || ticket.agent != ctx.actor
            || ctx.epoch != self.epoch
        {
            return None;
        }
        let m = self.groups.iter_mut().find(|m| {
            m.id == ctx.id
                && m.epoch == ctx.epoch
                && m.version == ctx.version
                && m.phase.active()
                && m.bound.is_none()
                && m.attempts < m.limit.attempts()
                && AgentId::Tribe(m.expected) == ctx.actor
                && m.offer.map(|o| o.token) == ctx.offer_token
        })?;
        let binding = MeetingBinding {
            id: ctx.id,
            version: ctx.version,
            epoch: ctx.epoch,
            offer_token: ctx.offer_token,
            ticket,
        };
        m.bound = Some(binding);
        m.attempts += 1;
        self.last_ticket = ticket.serial;
        self.touched();
        Some(binding)
    }
    /// Exact bound turn still valid, without advancing the ledger clock or
    /// changing meeting state. Used only for native world pacing.
    pub fn has_valid_bound_ticket(
        &self,
        sim: &Simulation,
        now_ms: u64,
        ticket: Ticket,
        authorized: impl Fn(AgentId) -> bool,
    ) -> bool {
        let now = now_ms.max(self.last_now_ms);
        self.groups.iter().any(|m| {
            m.phase.active()
                && now < m.deadline_ms
                && m.epoch == self.epoch
                && m.bound.is_some_and(|b| {
                    b.ticket == ticket
                        && b.version == m.version
                        && b.epoch == m.epoch
                        && b.offer_token == m.offer.map(|o| o.token)
                })
                && m.valid(sim)
                && m.pair.iter().all(|&id| authorized(AgentId::Tribe(id)))
        })
    }

    pub fn maintain(
        &mut self,
        sim: &Simulation,
        now_ms: u64,
        authorized: impl Fn(AgentId) -> bool,
    ) {
        let now = self.clock(now_ms);
        let mut changed = false;
        for m in &mut self.groups {
            if !m.phase.active() {
                continue;
            }
            if now >= m.deadline_ms {
                m.finish(Phase::Expired, "deadline", now);
            } else if !m.valid(sim) {
                m.finish(Phase::Cancelled, "world_conditions_changed", now);
            } else if !m.pair.iter().all(|&id| authorized(AgentId::Tribe(id))) {
                m.finish(Phase::Cancelled, "authorization_changed", now);
            } else if m.bound.is_none() {
                match m.native_readiness(sim) {
                    Some(BilateralReadiness::CoolingDown { ready_tick }) => {
                        let wait = Some((sim.tick(), ready_tick));
                        if m.native_wait != wait {
                            m.native_wait = wait;
                            m.native_rejection = Some(DiplomaticRejection::Cooldown);
                            changed = true;
                        }
                    }
                    Some(BilateralReadiness::Rejected { reason }) => {
                        m.native_rejection = Some(reason);
                        m.finish(Phase::Rejected, "native_rejected", now);
                        changed = true;
                    }
                    _ => {
                        if m.native_wait.take().is_some() {
                            m.native_rejection = None;
                            changed = true;
                        }
                    }
                }
                continue;
            } else {
                continue;
            }
            changed = true;
        }
        if changed {
            self.touched();
        }
    }
    pub fn fail(&mut self, binding: MeetingBinding, now_ms: u64) {
        self.fail_with_reason(binding, now_ms, "model_no_response");
    }
    pub fn fail_timeout(&mut self, binding: MeetingBinding, now_ms: u64) {
        self.fail_with_reason(binding, now_ms, "model_timeout");
    }
    /// Provider envelope, size or output-budget validation already failed.
    /// No usable completion reached the meeting parser, and no retry is allowed.
    pub fn fail_invalid_provider_response(&mut self, binding: MeetingBinding, now_ms: u64) {
        self.fail_with_reason(binding, now_ms, "model_response_invalid");
    }
    fn fail_with_reason(
        &mut self,
        binding: MeetingBinding,
        now_ms: u64,
        technical_reason: &'static str,
    ) {
        let now = self.clock(now_ms);
        if let Some(m) = self
            .groups
            .iter_mut()
            .find(|m| m.matches_binding(binding, self.epoch))
        {
            let (phase, reason) = if now >= m.deadline_ms {
                (Phase::Expired, "deadline")
            } else {
                (Phase::Deferred, technical_reason)
            };
            m.finish(phase, reason, now);
            self.touched();
        }
    }
    pub fn cancel_binding(&mut self, binding: MeetingBinding, now_ms: u64, stale_world: bool) {
        let now = self.clock(now_ms);
        if let Some(m) = self
            .groups
            .iter_mut()
            .find(|m| m.matches_binding(binding, self.epoch))
        {
            let (phase, reason) = if now >= m.deadline_ms {
                (Phase::Expired, "deadline")
            } else if stale_world {
                (Phase::Cancelled, "world_conditions_changed")
            } else {
                (Phase::Cancelled, "authorization_changed")
            };
            m.finish(phase, reason, now);
            self.touched();
        }
    }
    /// Strict current intent/offer eligibility before retiring the scheduler
    /// receipt. Invalid response and cancelled/expired authority are distinct.
    pub fn response_allowed(
        &self,
        sim: &Simulation,
        now_ms: u64,
        binding: MeetingBinding,
        response: &MeetingResponse,
    ) -> bool {
        let now = now_ms.max(self.last_now_ms);
        self.groups.iter().any(|m| {
            m.matches_binding(binding, self.epoch)
                && now < m.deadline_ms
                && m.valid(sim)
                && m.rejection(response).is_none()
        })
    }
    pub fn invalid_response(
        &mut self,
        sim: &Simulation,
        binding: MeetingBinding,
        now_ms: u64,
        response: Option<&MeetingResponse>,
    ) -> Option<&'static str> {
        let now = self.clock(now_ms);
        let m = self
            .groups
            .iter_mut()
            .find(|m| m.matches_binding(binding, self.epoch))?;
        let reason = if now >= m.deadline_ms {
            m.finish(Phase::Expired, "deadline", now);
            "deadline"
        } else if !m.valid(sim) {
            m.finish(Phase::Cancelled, "world_conditions_changed", now);
            "world_conditions_changed"
        } else {
            m.invalidate_response(
                now,
                response
                    .and_then(|r| m.rejection(r))
                    .unwrap_or(InvalidMeetingResponse::Intent),
            )
        };
        self.touched();
        Some(reason)
    }
    /// Complete a current host-authenticated ticket only. Runtime is
    /// responsible for checking both assignments and profile/world epochs
    /// immediately before calling; a cleared or cancelled binding is inert.
    pub fn complete(
        &mut self,
        sim: &mut Simulation,
        now_ms: u64,
        binding: MeetingBinding,
        response: MeetingResponse,
    ) -> Option<Event> {
        let now = self.clock(now_ms);
        let m = self
            .groups
            .iter_mut()
            .find(|m| m.matches_binding(binding, self.epoch))?;
        if now >= m.deadline_ms {
            m.finish(Phase::Expired, "deadline", now);
            self.touched();
            return None;
        }
        if !m.valid(sim) {
            m.finish(Phase::Cancelled, "world_conditions_changed", now);
            self.touched();
            return None;
        }
        let actor = binding.ticket.agent.subject();
        if let Some(invalid) = m.rejection(&response) {
            m.invalidate_response(now, invalid);
            self.touched();
            return None;
        }
        m.bound = None;
        m.reason = None;
        // New response consumes authority for its old version and invalidates
        // any late response after a counterproposal changes the offer token.
        m.version = m.version.saturating_add(1);
        let mut accepted = None;
        let token = if response.intent == Intent::Propose {
            Some(m.version)
        } else {
            m.offer.map(|o| o.token)
        };
        m.turns.push(Turn {
            ticket: binding.ticket,
            tick: sim.tick(),
            intent: response.intent,
            proposal: response.proposal,
            offer_token: token,
            speech: response.speech,
        });
        match response.intent {
            Intent::Invite => {
                m.phase = Phase::AwaitingResponse;
                m.expected = m.other(actor);
            }
            Intent::Discuss => {
                // After a proposal, questions and answers preserve the exact
                // offer. Only its peer may accept; the proposer may clarify.
                m.expected = m.other(actor);
            }
            Intent::Propose => {
                m.offer = Some(Offer {
                    token: m.version,
                    proposer: actor,
                    agreement: response.proposal.expect("validated proposal"),
                    peer_accepted: false,
                });
                m.phase = Phase::Proposed;
                m.expected = m.other(actor);
            }
            Intent::Accept => match m.phase {
                Phase::AwaitingResponse => {
                    m.phase = Phase::Discussing;
                    m.expected = m.other(actor);
                }
                Phase::Proposed => {
                    let offer = m.offer.as_mut().expect("offered");
                    if offer.proposer == actor {
                        m.finish(Phase::Deferred, "invalid_acceptor", now);
                    } else {
                        offer.peer_accepted = true;
                        m.expected = offer.proposer;
                        m.phase = Phase::AwaitingConfirmation;
                    }
                }
                Phase::AwaitingConfirmation => {
                    let offer = m.offer.expect("offered");
                    if offer.proposer == actor && offer.peer_accepted {
                        accepted = Some(offer);
                    } else {
                        m.finish(Phase::Deferred, "invalid_confirmation", now);
                    }
                }
                _ => unreachable!("validated acceptance phase"),
            },
            Intent::Decline => m.finish(Phase::Declined, "participant_declined", now),
            Intent::Defer => m.finish(Phase::Deferred, "participant_deferred", now),
            Intent::End => {
                if matches!(m.phase, Phase::Inviting | Phase::AwaitingResponse) {
                    m.finish(Phase::NoConsensus, "participant_ended", now);
                } else {
                    m.finish(Phase::Broken, "participant_ended", now);
                }
            }
        }
        let result = accepted.map(|offer| {
            // No application while pending; exact pair at the current
            // boundary, never a serialized Command or a different target.
            let event = sim.settle_bilateral_agreement(
                offer.proposer,
                m.other(offer.proposer),
                offer.agreement,
            );
            let (phase, reason) = if matches!(
                event.kind,
                EventKind::Diplomacy {
                    event: DiplomaticEvent::Changed { .. }
                }
            ) {
                (Phase::Confirmed, "native_confirmed")
            } else {
                (Phase::Rejected, "native_rejected")
            };
            if let EventKind::Diplomacy {
                event: DiplomaticEvent::Rejected { reason, .. },
            } = event.kind
            {
                m.native_rejection = Some(reason);
            }
            m.native_event = Some(event.clone());
            m.finish(phase, reason, now);
            event
        });
        if m.phase.active() {
            if m.turns.len() >= m.limit.attempts() {
                m.finish(Phase::NoConsensus, "round_limit", now);
            } else if m.attempts >= m.limit.attempts() {
                m.finish(Phase::NoConsensus, "attempt_limit", now);
            }
        }
        self.touched();
        result
    }
    /// Indicates that this exact authenticated response actually produced a
    /// public typed meeting turn (not simply a scheduler transport receipt).
    pub fn response_recorded(&self, binding: MeetingBinding) -> bool {
        self.groups.iter().any(|m| {
            m.id == binding.id
                && m.epoch == binding.epoch
                && m.turns.iter().any(|turn| turn.ticket == binding.ticket)
        })
    }
    pub fn view(&self) -> Value {
        json!({"revision":self.revision.to_string(),"meeting_limit":self.limit.attempts(),"groups":self.groups.iter().map(Meeting::view).collect::<Vec<_>>()})
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use genesis_core::{Command, DiplomaticAction, DiplomaticKind, EventKind, RelationStatus};
    const MEETING_DEADLINE_MS: u64 = 180_000;

    fn talk(
        ledger: &mut MeetingLedger,
        sim: &mut Simulation,
        actor: u64,
        serial: u64,
        now: u64,
        raw: &str,
    ) -> Option<Event> {
        let ctx = ledger.context(sim, now, AgentId::Tribe(actor)).unwrap();
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial,
                    revision: 1,
                    agent: AgentId::Tribe(actor),
                },
            )
            .unwrap();
        if let Some(response) = parse_response(raw) {
            ledger.complete(sim, now + 1, binding, response)
        } else {
            ledger.invalid_response(sim, binding, now + 1, None);
            None
        }
    }
    const INVITE: &str = r#"{"action":"wait","meeting_intent":"invite","speech":"一起討論吧。"}"#;
    const ACCEPT: &str = r#"{"action":"wait","meeting_intent":"accept","speech":"我同意。"}"#;
    const PROPOSE: &str = r#"{"action":"wait","meeting_intent":"propose","proposal":"pact","speech":"我們互相合作吧。"}"#;
    fn distinct_discussion(serial: u64) -> String {
        json!({"action":"wait","meeting_intent":"discuss","speech":format!("關於議題 {serial}，我希望再聽聽你的看法。")}).to_string()
    }
    const DECLINE: &str =
        r#"{"action":"wait","meeting_intent":"decline","speech":"現在不適合合作。"}"#;

    const DISCUSS_NEED: &str = r#"{"action":"wait","meeting_intent":"discuss","speech":"我們希望穩定存糧，你們眼下最擔心什麼？"}"#;
    const DISCUSS_REPLY: &str = r#"{"action":"wait","meeting_intent":"discuss","speech":"我們也重視存糧，但得先了解彼此需求。"}"#;
    const CLARIFY: &str =
        r#"{"action":"wait","meeting_intent":"discuss","speech":"同盟會改變我們現在的關係嗎？"}"#;
    const CLARIFY_REPLY: &str = r#"{"action":"wait","meeting_intent":"discuss","speech":"我們希望改善關係，還要等原生規則確認。"}"#;
    fn has_intent(ctx: &MeetingContext, intent: &str) -> bool {
        ctx.input["allowed_intents"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v == intent)
    }

    #[test]
    fn cooldown_wait_after_discussion_preserves_authority_without_dispatch() {
        let mut snap = Simulation::civilization_demo().unwrap().snapshot();
        snap.tick = 61;
        let culture = snap
            .civilization
            .as_mut()
            .unwrap()
            .cultures
            .get_mut(&2)
            .unwrap();
        culture.last_decision = 60;
        culture.last_model_decision = 60;
        let mut sim = Simulation::restore(snap).unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        let world = sim.snapshot();
        ledger.maintain(&sim, 41, |_| true);
        let group = ledger.view()["groups"][0].clone();
        assert_eq!(group["meeting_reason"], "waiting_for_native_cooldown");
        assert_eq!(group["native_ready_tick"], 160);
        assert_eq!(group["native_wait_remaining_ticks"], 99);
        assert_eq!(group["attempts_dispatched"], 4);
        assert!(!ledger.can_dispatch(&sim, 42, AgentId::Tribe(1)));
        assert!(!ledger.can_dispatch(&sim, 42, AgentId::Tribe(2)));
        assert!(ledger.has_active(AgentId::Tribe(1)));
        assert_eq!(sim.snapshot(), world);
        // Synthetic world clock fixture keeps the pair stamp unchanged;
        // actual continuously ticking HTTP integration is tested separately.
        let mut later = sim.snapshot();
        later.tick = 160;
        sim = Simulation::restore(later).unwrap();
        ledger.maintain(&sim, 43, |_| true);
        assert!(ledger.can_dispatch(&sim, 44, AgentId::Tribe(1)));
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        talk(&mut ledger, &mut sim, 2, 6, 60, ACCEPT);
        assert!(talk(&mut ledger, &mut sim, 1, 7, 70, ACCEPT).is_some());
        assert_eq!(ledger.view()["groups"][0]["meeting_state"], "confirmed");
    }

    #[test]
    fn later_cooldown_preserves_offer_and_cancellation_never_settles() {
        for mode in ["resume", "revoke", "deadline", "world_change"] {
            let mut sim = Simulation::civilization_demo().unwrap();
            let mut ledger = MeetingLedger::default();
            ledger.open(&sim, 0, 1, 2).unwrap();
            talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
            talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
            talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
            talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
            talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
            talk(&mut ledger, &mut sim, 2, 6, 60, ACCEPT);
            let offer = ledger.view()["groups"][0]["offer"].clone();
            let mut snap = sim.snapshot();
            let culture = snap
                .civilization
                .as_mut()
                .unwrap()
                .cultures
                .get_mut(&2)
                .unwrap();
            culture.last_decision = snap.tick;
            culture.last_model_decision = snap.tick;
            let ready = snap.tick + 100;
            sim = Simulation::restore(snap).unwrap();
            let before = sim.snapshot();
            ledger.maintain(&sim, 61, |_| true);
            assert!(!ledger.can_dispatch(&sim, 62, AgentId::Tribe(1)));
            let view = ledger.view();
            assert_eq!(view["groups"][0]["offer"], offer);
            assert_eq!(view["groups"][0]["attempts_dispatched"], 6);
            assert_eq!(view["groups"][0]["native_ready_tick"], ready);
            match mode {
                "resume" => {
                    let mut later = sim.snapshot();
                    later.tick = ready;
                    sim = Simulation::restore(later).unwrap();
                    ledger.maintain(&sim, 63, |_| true);
                    assert_eq!(ledger.view()["groups"][0]["offer"], offer);
                    assert!(talk(&mut ledger, &mut sim, 1, 7, 70, ACCEPT).is_some());
                    assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
                }
                "revoke" => {
                    ledger.maintain(&sim, 63, |actor| actor != AgentId::Tribe(2));
                    assert_eq!(
                        ledger.view()["groups"][0]["meeting_reason"],
                        "authorization_changed"
                    );
                    assert_eq!(sim.snapshot(), before);
                }
                "deadline" => {
                    ledger.maintain(&sim, 360000, |_| true);
                    assert_eq!(ledger.view()["groups"][0]["meeting_reason"], "deadline");
                    assert_eq!(sim.snapshot(), before);
                }
                _ => {
                    ledger.clear_world();
                    assert_eq!(sim.snapshot(), before);
                    assert!(!ledger.has_active(AgentId::Tribe(1)));
                    continue;
                }
            }
            assert!(!ledger.has_active(AgentId::Tribe(1)));
            assert_eq!(
                ledger.view()["groups"][0]["native_wait_remaining_ticks"],
                Value::Null
            );
            if mode != "resume" {
                assert_eq!(ledger.view()["groups"][0]["events"], json!([]));
            }
        }
    }

    #[test]
    fn every_intent_requires_actual_public_speech() {
        for intent in [
            "invite", "accept", "discuss", "propose", "defer", "decline", "end",
        ] {
            let mut wire = json!({"action":"wait","meeting_intent":intent});
            if intent == "propose" {
                wire["proposal"] = json!("pact");
            }
            assert!(
                parse_response(&wire.to_string()).is_none(),
                "missing speech for {intent}"
            );
            for invalid in ["  ", "！？", "42"] {
                wire["speech"] = json!(invalid);
                assert!(parse_response(&wire.to_string()).is_none());
            }
            wire["speech"] = json!("願意進一步談談。");
            assert!(parse_response(&wire.to_string()).is_some());
        }
    }
    #[test]
    fn both_sides_must_discuss_before_offer_and_clarification_preserves_exact_token() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        assert_eq!(
            ledger.context(&sim, 1, AgentId::Tribe(1)).unwrap().input["agenda_stage"],
            "opening"
        );
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        let ctx = ledger.context(&sim, 30, AgentId::Tribe(1)).unwrap();
        assert!(!has_intent(&ctx, "propose"));
        assert_eq!(ctx.input["agenda_stage"], "discussion");
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        let ctx = ledger.context(&sim, 40, AgentId::Tribe(2)).unwrap();
        assert!(!has_intent(&ctx, "propose"));
        assert_eq!(ctx.input["discussion_sides"], json!([1]));
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        let ctx = ledger.context(&sim, 50, AgentId::Tribe(1)).unwrap();
        assert!(has_intent(&ctx, "propose"));
        assert_eq!(ctx.input["discussion_ready"], true);
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        let peer = ledger.context(&sim, 60, AgentId::Tribe(2)).unwrap();
        let offer = peer.input["proposal"].clone();
        assert!(
            has_intent(&peer, "discuss")
                && has_intent(&peer, "accept")
                && !has_intent(&peer, "propose")
        );
        talk(&mut ledger, &mut sim, 2, 6, 60, CLARIFY);
        let proposer = ledger.context(&sim, 70, AgentId::Tribe(1)).unwrap();
        assert_eq!(proposer.input["proposal"], offer);
        assert!(
            has_intent(&proposer, "discuss")
                && !has_intent(&proposer, "accept")
                && !has_intent(&proposer, "propose")
        );
        talk(&mut ledger, &mut sim, 1, 7, 70, CLARIFY_REPLY);
        let peer = ledger.context(&sim, 80, AgentId::Tribe(2)).unwrap();
        assert_eq!(peer.input["proposal"], offer);
        assert_eq!(sim.snapshot(), before);
        talk(&mut ledger, &mut sim, 2, 8, 80, ACCEPT);
        let proposer = ledger.context(&sim, 90, AgentId::Tribe(1)).unwrap();
        assert_eq!(proposer.input["agenda_stage"], "confirmation");
        assert!(
            has_intent(&proposer, "accept")
                && !has_intent(&proposer, "discuss")
                && !has_intent(&proposer, "propose")
        );
        assert_eq!(sim.snapshot(), before);
        assert!(talk(&mut ledger, &mut sim, 1, 9, 90, ACCEPT).is_some());
        assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
        assert_eq!(ledger.view()["groups"][0]["agenda_stage"], "result");
    }

    #[test]
    fn normalized_repeat_discussion_is_not_credited_and_one_correction_ends_truthfully() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        let first =
            r#"{"action":"wait","meeting_intent":"discuss","speech":"Our grain reserve matters."}"#;
        let repeated = r#"{"action":"wait","meeting_intent":"discuss","speech":"our GRAIN reserve matters！"}"#;
        talk(&mut ledger, &mut sim, 1, 3, 30, first);
        talk(&mut ledger, &mut sim, 2, 4, 40, repeated);
        assert_eq!(
            ledger.view()["groups"][0]["reason"],
            "retry_invalid_response"
        );
        assert_eq!(ledger.view()["groups"][0]["discussion_sides"], json!([1]));
        talk(&mut ledger, &mut sim, 2, 5, 50, repeated);
        let view = ledger.view();
        assert_eq!(view["groups"][0]["reason"], "repeated_discussion");
        assert_eq!(view["groups"][0]["status"], "no_consensus");
        assert_eq!(view["groups"][0]["turns"].as_array().unwrap().len(), 3);
        assert_eq!(sim.snapshot(), before);
    }

    #[test]
    fn empty_or_nonword_discussion_never_satisfies_required_side() {
        for raw in [
            r#"{"action":"wait","meeting_intent":"discuss"}"#,
            r#"{"action":"wait","meeting_intent":"discuss","speech":"！？"}"#,
        ] {
            let mut sim = Simulation::civilization_demo().unwrap();
            let before = sim.snapshot();
            let mut ledger = MeetingLedger::default();
            ledger.open(&sim, 0, 1, 2).unwrap();
            talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
            talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
            talk(&mut ledger, &mut sim, 1, 3, 30, raw);
            let group = ledger.view()["groups"][0].clone();
            assert_eq!(group["reason"], "retry_invalid_response");
            assert_eq!(group["discussion_sides"], json!([]));
            assert_eq!(group["turns"].as_array().unwrap().len(), 2);
            talk(&mut ledger, &mut sim, 1, 4, 40, DISCUSS_NEED);
            assert_eq!(ledger.view()["groups"][0]["discussion_sides"], json!([1]));
            assert_eq!(sim.snapshot(), before);
        }
    }

    #[test]
    fn configurable_caps_are_frozen_at_open_and_all_deadlines_are_exact() {
        let mut preference = MeetingLedger::default();
        assert_eq!(preference.meeting_limit().attempts(), 24);
        for invalid in [-1, 0, 11, 13, 47, 49, 1000] {
            assert!(preference.set_meeting_limit(invalid).is_err());
            assert_eq!(preference.meeting_limit().attempts(), 24);
        }
        for cap in [12, 24, 36, 48] {
            let sim = Simulation::civilization_demo().unwrap();
            let mut ledger = MeetingLedger::default();
            ledger.set_meeting_limit(cap).unwrap();
            ledger.open(&sim, 100, 1, 2).unwrap();
            ledger
                .set_meeting_limit(if cap == 48 { 12 } else { 48 })
                .unwrap();
            let ctx = ledger.context(&sim, 101, AgentId::Tribe(1)).unwrap();
            assert_eq!(ctx.input["attempts_limit"], cap);
            assert_eq!(ctx.input["deadline_seconds"], cap * 15);
            assert_eq!(ctx.input["deadline_remaining_seconds"], cap * 15);
            assert_eq!(ledger.view()["groups"][0]["attempts_limit"], cap);
            let deadline = 100 + cap as u64 * 15_000;
            ledger.maintain(&sim, deadline - 1, |_| true);
            assert!(ledger.has_active(AgentId::Tribe(1)));
            ledger.maintain(&sim, deadline, |_| true);
            assert_eq!(ledger.view()["groups"][0]["reason"], "deadline");
            assert!(
                ledger.context(&sim, 101, AgentId::Tribe(1)).is_none(),
                "wall clock cannot rewind"
            );
        }
        preference.set_meeting_limit(36).unwrap();
        preference.clear_world();
        assert_eq!(preference.meeting_limit().attempts(), 36);
    }

    #[test]
    fn configured_meetings_can_record_all_24_or_48_distinct_turns_without_implicit_consent() {
        for cap in [24, 48] {
            let mut sim = Simulation::civilization_demo().unwrap();
            let before = sim.snapshot();
            let mut ledger = MeetingLedger::default();
            ledger.set_meeting_limit(cap).unwrap();
            ledger.open(&sim, 0, 1, 2).unwrap();
            talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
            talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
            for serial in 3..=cap as u64 {
                let actor = if serial % 2 == 1 { 1 } else { 2 };
                talk(
                    &mut ledger,
                    &mut sim,
                    actor,
                    serial,
                    serial * 10,
                    &distinct_discussion(serial),
                );
            }
            let view = ledger.view();
            assert_eq!(view["groups"][0]["attempts_dispatched"], cap);
            assert_eq!(
                view["groups"][0]["turns"].as_array().unwrap().len(),
                cap as usize
            );
            assert_eq!(view["groups"][0]["reason"], "round_limit");
            assert!(ledger.context(&sim, 1000, AgentId::Tribe(1)).is_none());
            assert_eq!(sim.snapshot(), before);
        }
    }

    #[test]
    fn explicit_speech_length_and_bare_wait_are_strictly_validated() {
        assert!(parse_response(r#"{"action":"wait"}"#).is_none());
        assert!(parse_response(r#"{"action":"wait","meeting_intent":null}"#).is_none());
        for length in [80, 81] {
            let response =
                json!({"action":"wait","meeting_intent":"invite","speech":"聊".repeat(length)});
            assert_eq!(
                parse_response(&response.to_string()).is_some(),
                length == 80
            );
        }
        assert!(parse_response(
            r#"{"action":"wait","meeting_intent":"defer","speech":"現在糧食不足。"}"#
        )
        .is_some());
    }
    #[test]
    fn malformed_or_illegal_intent_retries_once_with_same_actor_offer_and_fresh_ticket() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        let old = ledger.context(&sim, 60, AgentId::Tribe(2)).unwrap();
        let bound = ledger
            .bind(
                &old,
                Ticket {
                    serial: 6,
                    revision: 1,
                    agent: AgentId::Tribe(2),
                },
            )
            .unwrap();
        assert_eq!(
            ledger.invalid_response(&sim, bound, 61, None),
            Some("retry_invalid_response")
        );
        assert!(!ledger.response_recorded(bound));
        assert_eq!(
            ledger.view()["groups"][0]["reason"],
            "retry_invalid_response"
        );
        let retry = ledger.context(&sim, 62, AgentId::Tribe(2)).unwrap();
        assert!(retry.version > old.version);
        assert_eq!(retry.input["phase"], old.input["phase"]);
        assert_eq!(retry.input["proposal"], old.input["proposal"]);
        assert_eq!(
            retry.input["previous_intents"][0]["public_speech"],
            "一起討論吧。"
        );
        assert!(ledger
            .bind(
                &old,
                Ticket {
                    serial: 7,
                    ..bound.ticket
                }
            )
            .is_none());
        let fresh = ledger
            .bind(
                &retry,
                Ticket {
                    serial: 7,
                    ..bound.ticket
                },
            )
            .unwrap();
        assert!(ledger
            .complete(&mut sim, 43, bound, parse_response(ACCEPT).unwrap())
            .is_none());
        assert!(ledger.invalid_response(&sim, bound, 63, None).is_none());
        assert!(!ledger.response_allowed(&sim, 63, fresh, &parse_response(INVITE).unwrap()));
        assert!(ledger
            .complete(&mut sim, 64, fresh, parse_response(INVITE).unwrap())
            .is_none());
        assert_eq!(
            ledger.view()["groups"][0]["reason"],
            "invalid_meeting_intent"
        );
        assert_eq!(ledger.view()["groups"][0]["attempts_dispatched"], 7);
        assert_eq!(
            ledger.view()["groups"][0]["turns"]
                .as_array()
                .unwrap()
                .len(),
            5
        );
        assert_eq!(sim.snapshot(), before);
        assert!(ledger.context(&sim, 65, AgentId::Tribe(2)).is_none());
    }

    #[test]
    fn explicitly_deferred_no_response_timeout_deadline_and_revocation_are_distinct() {
        for expected in [
            "participant_deferred",
            "model_no_response",
            "model_timeout",
            "model_response_invalid",
            "deadline",
            "authorization_changed",
        ] {
            let mut sim = Simulation::civilization_demo().unwrap();
            let before = sim.snapshot();
            let mut ledger = MeetingLedger::default();
            ledger.set_meeting_limit(12).unwrap();
            ledger.open(&sim, 0, 1, 2).unwrap();
            let ctx = ledger.context(&sim, 1, AgentId::Tribe(1)).unwrap();
            let bound = ledger
                .bind(
                    &ctx,
                    Ticket {
                        serial: 1,
                        revision: 1,
                        agent: AgentId::Tribe(1),
                    },
                )
                .unwrap();
            match expected {
                "participant_deferred" => {
                    ledger.complete(&mut sim,2,bound,parse_response(r#"{"action":"wait","meeting_intent":"defer","speech":"糧食不足，稍後再談。"}"#).unwrap());
                }
                "model_no_response" => ledger.fail(bound, 2),
                "model_timeout" => ledger.fail_timeout(bound, 2),
                "model_response_invalid" => ledger.fail_invalid_provider_response(bound, 2),
                "deadline" => {
                    ledger.invalid_response(&sim, bound, MEETING_DEADLINE_MS, None);
                }
                _ => {
                    ledger.cancel_actor(AgentId::Tribe(2));
                    assert!(ledger.invalid_response(&sim, bound, 2, None).is_none());
                }
            }
            let view = ledger.view();
            assert_eq!(view["groups"][0]["reason"], expected);
            assert_eq!(view["groups"][0]["attempts_dispatched"], 1);
            assert!(ledger.context(&sim, 3, AgentId::Tribe(1)).is_none());
            assert_eq!(sim.snapshot(), before);
        }
    }

    #[test]
    fn invalid_retry_attempts_count_toward_absolute_twelve_dispatch_cap() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        let ctx = ledger.context(&sim, 1, AgentId::Tribe(1)).unwrap();
        let bad = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 1,
                    revision: 1,
                    agent: AgentId::Tribe(1),
                },
            )
            .unwrap();
        assert_eq!(
            ledger.invalid_response(&sim, bad, 2, None),
            Some("retry_invalid_response")
        );
        talk(&mut ledger, &mut sim, 1, 2, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 3, 20, ACCEPT);
        for serial in 4..=12 {
            let actor = if serial % 2 == 0 { 1 } else { 2 };
            talk(
                &mut ledger,
                &mut sim,
                actor,
                serial,
                serial * 10,
                &distinct_discussion(serial),
            );
        }
        let view = ledger.view();
        assert_eq!(view["groups"][0]["attempts_dispatched"], 12);
        assert_eq!(view["groups"][0]["turns"].as_array().unwrap().len(), 11);
        assert_eq!(view["groups"][0]["reason"], "attempt_limit");
        assert!(ledger.context(&sim, 130, AgentId::Tribe(2)).is_none());
        assert_eq!(sim.snapshot(), before);
    }

    #[test]
    fn bilateral_explicit_acceptance_once_only_and_native_receipt() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        let before = sim.snapshot();
        let id = ledger.open(&sim, 0, 1, 2).unwrap();
        assert!(ledger.open(&sim, 0, 2, 1).is_none());
        assert!(ledger.context(&sim, 0, AgentId::Tribe(2)).is_none());
        assert!(ledger.context(&sim, 0, AgentId::Tribe(3)).is_none());
        assert!(talk(&mut ledger, &mut sim, 1, 1, 10, INVITE).is_none());
        assert!(talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT).is_none());
        assert!(talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED).is_none());
        assert!(talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY).is_none());
        assert!(talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE).is_none());
        assert_eq!(sim.snapshot(), before);
        let ctx = ledger.context(&sim, 60, AgentId::Tribe(2)).unwrap();
        assert_eq!(ctx.input["proposal"]["agreement"], "pact");
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 6,
                    revision: 1,
                    agent: AgentId::Tribe(2),
                },
            )
            .unwrap();
        assert!(ledger.bind(&ctx, binding.ticket).is_none());
        assert!(ledger
            .complete(&mut sim, 61, binding, parse_response(ACCEPT).unwrap())
            .is_none());
        assert_eq!(sim.snapshot(), before);
        assert!(ledger
            .complete(&mut sim, 62, binding, parse_response(ACCEPT).unwrap())
            .is_none());
        let event = talk(&mut ledger, &mut sim, 1, 7, 70, ACCEPT).unwrap();
        assert!(matches!(
            event.kind,
            EventKind::Diplomacy {
                event: DiplomaticEvent::Changed {
                    action: DiplomaticAction {
                        actor: 1,
                        target: 2,
                        kind: DiplomaticKind::Pact
                    },
                    ..
                }
            }
        ));
        assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
        assert_eq!(sim.relation_status(1, 3), RelationStatus::Neutral);
        assert_eq!(sim.snapshot().pending, before.pending);
        assert_eq!(ledger.view()["groups"][0]["id"], format!("meeting:{id}"));
        assert_eq!(ledger.view()["groups"][0]["status"], "confirmed");
        assert_eq!(
            ledger.view()["groups"][0]["turns"]
                .as_array()
                .unwrap()
                .len(),
            7
        );
        assert!(ledger.context(&sim, 80, AgentId::Tribe(1)).is_none());
    }

    #[test]
    fn rejection_timeout_revocation_and_world_replacement_cannot_create_agreement() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        let first = ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, DECLINE);
        assert_eq!(ledger.view()["groups"][0]["status"], "declined");
        assert_eq!(sim.snapshot(), before);
        assert!(ledger.open(&sim, 30, 1, 2).is_none());
        let base = 21 + MEETING_REOPEN_MS;
        let second = ledger.open(&sim, base, 1, 2).unwrap();
        assert!(second > first);
        let ctx = ledger.context(&sim, base + 1, AgentId::Tribe(1)).unwrap();
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 3,
                    revision: 1,
                    agent: AgentId::Tribe(1),
                },
            )
            .unwrap();
        ledger.maintain(&sim, base + MEETING_DEADLINE_MS, |_| true);
        assert!(ledger
            .complete(
                &mut sim,
                base + MEETING_DEADLINE_MS,
                binding,
                parse_response(INVITE).unwrap()
            )
            .is_none());
        assert_eq!(ledger.view()["groups"][1]["status"], "expired");
        let now = base + MEETING_DEADLINE_MS + MEETING_REOPEN_MS;
        ledger.open(&sim, now, 1, 2).unwrap();
        let ctx = ledger.context(&sim, now, AgentId::Tribe(1)).unwrap();
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 4,
                    revision: 1,
                    agent: AgentId::Tribe(1),
                },
            )
            .unwrap();
        ledger.maintain(&sim, now + 1, |actor| actor == AgentId::Tribe(1));
        assert!(ledger
            .complete(&mut sim, now + 2, binding, parse_response(INVITE).unwrap())
            .is_none());
        assert_eq!(ledger.view()["groups"][2]["status"], "cancelled");
        let now = now + 1 + MEETING_REOPEN_MS;
        ledger.open(&sim, now + 3, 1, 2).unwrap();
        let ctx = ledger.context(&sim, now + 4, AgentId::Tribe(1)).unwrap();
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 5,
                    revision: 1,
                    agent: AgentId::Tribe(1),
                },
            )
            .unwrap();
        ledger.clear_world();
        assert!(ledger
            .complete(&mut sim, now + 5, binding, parse_response(INVITE).unwrap())
            .is_none());
        assert!(ledger.view()["groups"].as_array().unwrap().is_empty());
        assert_eq!(sim.snapshot(), before);
        let loaded = Simulation::restore(before.clone()).unwrap();
        assert_eq!(loaded.snapshot(), before);
    }

    #[test]
    fn model_cannot_make_arbitrary_agreement_or_impersonate_another_actor() {
        for raw in [
            r#"{"action":"civilization","choice":"declare_war"}"#,
            r#"{"action":"wait","meeting_intent":"accept","proposal":"pact"}"#,
            r#"{"action":"wait","meeting_intent":"propose","proposal":"declare_war"}"#,
            r#"{"action":"wait","meeting_intent":"propose"}"#,
            r#"{"action":"wait","meeting_intent":"accept","target":3}"#,
            r#"{"action":"wait","meeting_intent":"accept","meeting_intent":"propose"}"#,
            r#"{"action":"wait","meeting_intent":"accept","speech":"https://example.com"}"#,
        ] {
            assert!(parse_response(raw).is_none(), "{raw}");
        }
        assert!(parse_response(r#"{"action":"wait"}"#).is_none());
        let sim = Simulation::civilization_demo().unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        let ctx = ledger.context(&sim, 0, AgentId::Tribe(1)).unwrap();
        assert!(ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 1,
                    revision: 1,
                    agent: AgentId::Tribe(3)
                }
            )
            .is_none());
        assert!(ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 1,
                    revision: 1,
                    agent: AgentId::Resident(1)
                }
            )
            .is_none());
    }

    #[test]
    fn pacing_requires_exact_current_bound_meeting_and_is_read_only() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        let ctx = ledger.context(&sim, 10, AgentId::Tribe(1)).unwrap();
        let ticket = Ticket {
            serial: 1,
            revision: 1,
            agent: AgentId::Tribe(1),
        };
        assert!(!ledger.has_valid_bound_ticket(&sim, 10, ticket, |_| true));
        ledger.bind(&ctx, ticket).unwrap();
        let before = ledger.view();
        let revision = ledger.revision();
        assert!(ledger.has_valid_bound_ticket(&sim, 10, ticket, |_| true));
        assert!(!ledger.has_valid_bound_ticket(
            &sim,
            10,
            Ticket {
                serial: 2,
                ..ticket
            },
            |_| true
        ));
        assert!(
            !ledger.has_valid_bound_ticket(&sim, 10, ticket, |actor| actor != AgentId::Tribe(2))
        );
        assert!(!ledger.has_valid_bound_ticket(&sim, MEETING_DEADLINE_MS, ticket, |_| true));
        assert_eq!(ledger.view(), before);
        assert_eq!(ledger.revision(), revision);
        sim.queue(Command::Diplomacy {
            action: DiplomaticAction {
                actor: 1,
                target: 2,
                kind: DiplomaticKind::DeclareWar,
            },
        })
        .unwrap();
        sim.step();
        assert!(!ledger.has_valid_bound_ticket(&sim, 11, ticket, |_| true));
        assert_eq!(ledger.view(), before);
    }

    #[test]
    fn changed_relation_cancels_exact_meeting_without_action() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        let ctx = ledger.context(&sim, 60, AgentId::Tribe(2)).unwrap();
        let binding = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 6,
                    revision: 1,
                    agent: AgentId::Tribe(2),
                },
            )
            .unwrap();
        sim.queue(Command::Diplomacy {
            action: DiplomaticAction {
                actor: 1,
                target: 2,
                kind: DiplomaticKind::DeclareWar,
            },
        })
        .unwrap();
        sim.step();
        let before = sim.snapshot();
        assert!(ledger
            .complete(&mut sim, 62, binding, parse_response(ACCEPT).unwrap())
            .is_none());
        assert_eq!(sim.snapshot(), before);
        assert_eq!(ledger.view()["groups"][0]["status"], "cancelled");
    }

    #[test]
    fn six_round_bound_and_no_implicit_acceptance() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        for serial in 3..=12 {
            let actor = if serial % 2 == 1 { 1 } else { 2 };
            assert!(talk(
                &mut ledger,
                &mut sim,
                actor,
                serial,
                serial * 10,
                &distinct_discussion(serial)
            )
            .is_none());
        }
        assert!(ledger.context(&sim, 130, AgentId::Tribe(1)).is_none());
        assert_eq!(ledger.view()["groups"][0]["status"], "no_consensus");
        assert_eq!(sim.snapshot(), before);
    }

    #[test]
    fn same_agreement_cannot_be_reproposed_and_old_ticket_cannot_settle() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        let old = ledger.context(&sim, 60, AgentId::Tribe(2)).unwrap();
        let bound = ledger
            .bind(
                &old,
                Ticket {
                    serial: 6,
                    revision: 1,
                    agent: old.actor,
                },
            )
            .unwrap();
        let offer = old.input["proposal"].clone();
        assert!(!ledger.response_allowed(&sim, 60, bound, &parse_response(PROPOSE).unwrap()));
        assert!(ledger
            .complete(&mut sim, 61, bound, parse_response(PROPOSE).unwrap())
            .is_none());
        let retry = ledger.context(&sim, 62, AgentId::Tribe(2)).unwrap();
        assert_eq!(retry.input["proposal"], offer);
        assert!(retry.version > old.version);
        assert!(ledger
            .complete(&mut sim, 63, bound, parse_response(ACCEPT).unwrap())
            .is_none());
        assert!(ledger
            .bind(
                &old,
                Ticket {
                    serial: 7,
                    ..bound.ticket
                }
            )
            .is_none());
        assert!(ledger.bind(&retry, bound.ticket).is_none());
        assert!(talk(&mut ledger, &mut sim, 2, 7, 70, ACCEPT).is_none());
        assert_eq!(sim.snapshot(), before);
        assert!(talk(&mut ledger, &mut sim, 1, 8, 80, ACCEPT).is_some());
        assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
        assert_eq!(sim.relation_status(1, 3), RelationStatus::Neutral);
        assert_eq!(ledger.view()["groups"][0]["status"], "confirmed");
    }

    #[test]
    fn no_response_cancel_and_reopen_never_invent_speech() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let before = sim.snapshot();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        let revision = ledger.revision();
        ledger.open(&sim, 0, 1, 2).unwrap();
        assert!(ledger.revision() > revision);
        assert!(ledger.has_active(AgentId::Tribe(1)));
        let ctx = ledger.context(&sim, 0, AgentId::Tribe(1)).unwrap();
        let bound = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 1,
                    revision: 1,
                    agent: ctx.actor,
                },
            )
            .unwrap();
        ledger.fail(bound, 10);
        assert!(!ledger.response_recorded(bound));
        assert_eq!(ledger.view()["groups"][0]["status"], "deferred");
        assert!(ledger.view()["groups"][0]["turns"]
            .as_array()
            .unwrap()
            .is_empty());
        assert!(!ledger.has_active(AgentId::Tribe(1)));
        assert!(ledger
            .complete(&mut sim, 11, bound, parse_response(INVITE).unwrap())
            .is_none());
        let now = 10 + MEETING_REOPEN_MS;
        ledger.open(&sim, now, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 2, now + 1, INVITE);
        assert_eq!(
            ledger.view()["groups"][1]["turns"][0]["text_zh"],
            "一起討論吧。"
        );
        let ctx = ledger.context(&sim, now + 3, AgentId::Tribe(2)).unwrap();
        let bound = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 3,
                    revision: 1,
                    agent: ctx.actor,
                },
            )
            .unwrap();
        assert!(ledger.has_active(AgentId::Tribe(2)));
        ledger.cancel_actor(AgentId::Tribe(2));
        assert!(ledger
            .complete(&mut sim, now + 4, bound, parse_response(ACCEPT).unwrap())
            .is_none());
        assert_eq!(ledger.view()["groups"][1]["status"], "cancelled");
        assert_eq!(sim.snapshot(), before);
    }

    #[test]
    fn bilateral_offer_not_serializable_or_applied_before_second_confirmation() {
        let mut sim = Simulation::civilization_demo().unwrap();
        let mut ledger = MeetingLedger::default();
        ledger.set_meeting_limit(12).unwrap();
        ledger.open(&sim, 0, 1, 2).unwrap();
        talk(&mut ledger, &mut sim, 1, 1, 10, INVITE);
        talk(&mut ledger, &mut sim, 2, 2, 20, ACCEPT);
        talk(&mut ledger, &mut sim, 1, 3, 30, DISCUSS_NEED);
        talk(&mut ledger, &mut sim, 2, 4, 40, DISCUSS_REPLY);
        talk(&mut ledger, &mut sim, 1, 5, 50, PROPOSE);
        talk(&mut ledger, &mut sim, 2, 6, 60, ACCEPT);
        let ctx = ledger.context(&sim, 70, AgentId::Tribe(1)).unwrap();
        let bound = ledger
            .bind(
                &ctx,
                Ticket {
                    serial: 7,
                    revision: 1,
                    agent: ctx.actor,
                },
            )
            .unwrap();
        let save = sim.snapshot();
        assert!(save.pending.is_empty());
        let mut restored = Simulation::restore(save.clone()).unwrap();
        // Real load clears the nonserializable meeting ledger.
        ledger.clear_world();
        assert!(ledger
            .complete(&mut restored, 71, bound, parse_response(ACCEPT).unwrap())
            .is_none());
        assert_eq!(restored.snapshot(), save);
        assert_eq!(restored.relation_status(1, 2), RelationStatus::Neutral);
    }
}
