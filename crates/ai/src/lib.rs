//! Fixed-budget decisions. This crate performs no provider/network I/O.
//! The host dispatches each Request once; completion returns only typed actions.
mod proposal;

use genesis_core::{Activity, Command, Economy, Event, EventKind, Simulation, Species};
pub use proposal::{Proposal, MAX_RESPONSE_BYTES};
use serde::Serialize;
use std::collections::{BTreeMap, VecDeque};

pub const MAX_AGENTS: usize = 32;
pub const MAX_IN_FLIGHT: usize = 4;
pub const MAX_GLOBAL_ATTEMPTS: u32 = 100;
pub const MAX_PROFILE_ATTEMPTS: u32 = 40;
pub const MAX_AGENT_ATTEMPTS: u32 = 100;
pub const MIN_PERIOD_TICKS: u64 = 10;
pub const MAX_PERIOD_TICKS: u64 = 3600;
pub const MAX_PROFILE_LEN: usize = 32;
pub const LOCAL_PROFILE: &str = "local";
const ATTEMPT_MS: u64 = 5_000;
const DECISION_MS: u64 = 15_000;
const MAX_OBSERVATION_TICKS: u64 = 100;
const MAX_ATTEMPTS_PER_DECISION: u8 = 2;
const REPORT_CAP: usize = 64;
const RETRY_DELAY_MS: u64 = 250;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd, Serialize)]
#[serde(tag = "kind", content = "id", rename_all = "snake_case")]
pub enum AgentId {
    Tribe(u64),
    Resident(u64),
}
impl AgentId {
    pub fn subject(self) -> u64 {
        match self {
            Self::Tribe(id) | Self::Resident(id) => id,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Fallback {
    #[default]
    LocalRules,
    PauseAgent,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct AgentConfig {
    pub id: AgentId,
    pub profile: String,
    pub period_ticks: u64,
    pub budget: u32,
    pub fallback: Fallback,
}
impl AgentConfig {
    pub fn local(id: AgentId) -> Self {
        Self {
            id,
            profile: LOCAL_PROFILE.into(),
            period_ticks: 60,
            budget: 10,
            fallback: Fallback::LocalRules,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ScheduleError {
    InvalidConfig,
    UnknownAgent,
    QueueFull,
    Paused,
    UnknownTicket,
    Stale,
    Timeout,
    Budget,
    InvalidProposal,
    Unauthorized,
    WorldQueueFull,
    ProviderFailure,
    Exhausted,
}
impl std::fmt::Display for ScheduleError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for ScheduleError {}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct Ticket {
    pub serial: u64,
    pub revision: u64,
    pub agent: AgentId,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(tag = "scope", rename_all = "snake_case")]
pub enum Observation {
    Tribe {
        id: u64,
        species: Species,
        x: u32,
        y: u32,
        living_members: usize,
        economy: Economy,
    },
    Resident {
        id: u64,
        species: Species,
        tribe_id: Option<u64>,
        x: u32,
        y: u32,
        hunger: u16,
        energy: u16,
        health: u16,
        activity: Activity,
    },
}
impl Observation {
    fn current(world: &Simulation, agent: AgentId) -> Option<Self> {
        match agent {
            AgentId::Tribe(id) => {
                let tribe = world.tribes().into_iter().find(|tribe| tribe.id == id)?;
                let living_members = world
                    .residents()
                    .iter()
                    .filter(|r| r.tribe_id == Some(id))
                    .count();
                if living_members == 0 {
                    return None;
                }
                Some(Self::Tribe {
                    id,
                    species: tribe.species,
                    x: tribe.x,
                    y: tribe.y,
                    living_members,
                    economy: tribe.economy,
                })
            }
            AgentId::Resident(id) => {
                let r = world.residents().into_iter().find(|r| r.id == id)?;
                Some(Self::Resident {
                    id,
                    species: r.species,
                    tribe_id: r.tribe_id,
                    x: r.x,
                    y: r.y,
                    hunger: r.hunger,
                    energy: r.energy,
                    health: r.health,
                    activity: r.activity,
                })
            }
        }
    }

    fn still_current(&self, current: &Self) -> bool {
        match (self, current) {
            (
                Self::Resident {
                    id: a,
                    species: b,
                    tribe_id: c,
                    x: d,
                    y: e,
                    ..
                },
                Self::Resident {
                    id: f,
                    species: g,
                    tribe_id: h,
                    x: i,
                    y: j,
                    ..
                },
            ) => (a, b, c, d, e) == (f, g, h, i, j),
            _ => self == current,
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct Request {
    pub ticket: Ticket,
    pub agent: AgentId,
    pub profile: String,
    pub observation: Observation,
    pub attempt: u8,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PublicOutcome {
    LocalRules,
    Queued,
    Executed,
    Rejected,
    Wait,
    Fallback,
    Paused,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct PublicReport {
    pub agent: AgentId,
    pub tick: u64,
    pub outcome: PublicOutcome,
    pub reason: Option<ScheduleError>,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct PublicAgent {
    pub id: AgentId,
    pub external: bool,
    pub paused: bool,
    pub pending: bool,
    pub in_flight: bool,
    pub used_attempts: u32,
    pub attempt_budget: u32,
}

#[derive(Clone)]
struct Decision {
    observation: Observation,
    tick: u64,
    seed: u64,
    started_ms: u64,
    revision: u64,
}
struct Live {
    request: Request,
    decision: Decision,
    deadline_ms: u64,
}
enum Work {
    Idle,
    Queued,
    Retry {
        decision: Decision,
        attempt: u8,
        ready_ms: u64,
    },
    Active(Live),
}
struct Slot {
    config: AgentConfig,
    next_tick: u64,
    next_manual_ms: u64,
    followup: bool,
    revision: u64,
    used: u32,
    paused: bool,
    work: Work,
}
#[derive(Default)]
pub struct Scheduler {
    agents: BTreeMap<AgentId, Slot>,
    used_by_agent: BTreeMap<AgentId, u32>,
    reports: VecDeque<PublicReport>,
    awaiting: BTreeMap<u64, AgentId>,
    profile_attempts: BTreeMap<String, u32>,
    total_attempts: u32,
    serial: u64,
    last_ms: u64,
    cursor: Option<AgentId>,
}

impl Scheduler {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn configure(&mut self, config: AgentConfig) -> Result<(), ScheduleError> {
        if config.id.subject() == 0
            || config.profile.is_empty()
            || config.profile.len() > MAX_PROFILE_LEN
            || !config
                .profile
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.'))
            || !(MIN_PERIOD_TICKS..=MAX_PERIOD_TICKS).contains(&config.period_ticks)
            || !(1..=MAX_AGENT_ATTEMPTS).contains(&config.budget)
        {
            return Err(ScheduleError::InvalidConfig);
        }
        if !self.agents.contains_key(&config.id) && self.agents.len() == MAX_AGENTS {
            return Err(ScheduleError::QueueFull);
        }
        let used = self
            .used_by_agent
            .get(&config.id)
            .copied()
            .unwrap_or_default();
        let revision = self.agents.get(&config.id).map_or(0, |slot| slot.revision);
        self.agents.insert(
            config.id,
            Slot {
                config,
                next_tick: 0,
                next_manual_ms: 0,
                followup: false,
                revision,
                used,
                paused: false,
                work: Work::Idle,
            },
        );
        Ok(())
    }
    pub fn trigger(&mut self, id: AgentId) -> Result<(), ScheduleError> {
        let slot = self
            .agents
            .get_mut(&id)
            .ok_or(ScheduleError::UnknownAgent)?;
        if slot.paused {
            return Err(ScheduleError::Paused);
        }
        if matches!(slot.work, Work::Idle) {
            slot.work = Work::Queued;
        } else if matches!(slot.work, Work::Active(_) | Work::Retry { .. }) {
            slot.followup = true;
        }
        Ok(())
    }
    pub fn remove(&mut self, id: AgentId) -> bool {
        self.agents.remove(&id).is_some()
    }
    pub fn clear_world(&mut self) {
        self.agents.clear();
        self.used_by_agent.clear();
        self.reports.clear();
        self.awaiting.clear();
        self.cursor = None;
        // Keep globally billed/profile attempts and the serial; old responses can never match again.
    }
    pub fn reset_world(&mut self) {
        self.clear_world();
    }
    pub fn total_attempts(&self) -> u32 {
        self.total_attempts
    }
    pub fn public_reports(&self) -> Vec<PublicReport> {
        self.reports.iter().copied().collect()
    }
    pub fn public_agents(&self) -> Vec<PublicAgent> {
        self.agents
            .iter()
            .map(|(&id, slot)| PublicAgent {
                id,
                external: slot.config.profile != LOCAL_PROFILE,
                paused: slot.paused,
                pending: self.awaiting.values().any(|&awaiting| awaiting == id)
                    || slot.followup
                    || matches!(slot.work, Work::Queued | Work::Retry { .. }),
                in_flight: matches!(slot.work, Work::Active(_)),
                used_attempts: slot.used,
                attempt_budget: slot.config.budget,
            })
            .collect()
    }

    pub fn notify_events(&mut self, world: &Simulation, events: &[Event]) {
        // Only lifecycle events can enqueue. Results from an AI action do not
        // recursively trigger dispatch. Take bounded snapshots once.
        let mut residents = None;
        // Authoritative tick events are bounded by the core's command and population limits.
        for event in events {
            if let EventKind::ModelResolved { serial, applied } = event.kind {
                if let Some(agent) = self.awaiting.remove(&serial) {
                    self.report(
                        agent,
                        event.tick,
                        if applied {
                            PublicOutcome::Executed
                        } else {
                            PublicOutcome::Rejected
                        },
                        None,
                    );
                }
                continue;
            }
            let agent = match event.kind {
                EventKind::TribeFounded { id, .. } => Some(AgentId::Tribe(id)),
                EventKind::Born { id, .. } => residents
                    .get_or_insert_with(|| world.residents())
                    .iter()
                    .find(|r| r.id == id)
                    .and_then(|r| r.tribe_id)
                    .map(AgentId::Tribe),
                _ => None,
            };
            if let Some(agent) = agent {
                let _ = self.trigger(agent);
            }
        }
    }
    fn report(
        &mut self,
        agent: AgentId,
        tick: u64,
        outcome: PublicOutcome,
        reason: Option<ScheduleError>,
    ) {
        if self.reports.len() == REPORT_CAP {
            self.reports.pop_front();
        }
        self.reports.push_back(PublicReport {
            agent,
            tick,
            outcome,
            reason,
        });
    }
    fn fallback(&mut self, agent: AgentId, tick: u64, reason: ScheduleError) {
        let slot = self.agents.get_mut(&agent).expect("known agent");
        slot.work = Work::Idle;
        if slot.config.fallback == Fallback::PauseAgent
            || matches!(
                reason,
                ScheduleError::Budget | ScheduleError::Exhausted | ScheduleError::UnknownAgent
            )
        {
            slot.paused = true;
        }
        let outcome = if slot.config.fallback == Fallback::PauseAgent {
            PublicOutcome::Paused
        } else {
            PublicOutcome::Fallback
        };
        self.report(agent, tick, outcome, Some(reason));
    }
    fn fresh(world: &Simulation, decision: &Decision, id: AgentId, now: u64) -> bool {
        now.saturating_sub(decision.started_ms) < DECISION_MS
            && world.seed() == decision.seed
            && world.tick() >= decision.tick
            && world.tick() - decision.tick <= MAX_OBSERVATION_TICKS
            && Observation::current(world, id)
                .is_some_and(|o| decision.observation.still_current(&o))
    }
    fn retry_or_fallback(
        &mut self,
        world: &Simulation,
        id: AgentId,
        live: Live,
        now: u64,
        error: ScheduleError,
        retriable: bool,
    ) {
        if retriable
            && live.request.attempt < MAX_ATTEMPTS_PER_DECISION
            && Self::fresh(world, &live.decision, id, now)
            && now
                .saturating_add(RETRY_DELAY_MS)
                .saturating_sub(live.decision.started_ms)
                < DECISION_MS
        {
            self.agents.get_mut(&id).expect("known agent").work = Work::Retry {
                decision: live.decision,
                attempt: live.request.attempt + 1,
                ready_ms: now.saturating_add(RETRY_DELAY_MS),
            };
        } else {
            self.fallback(id, world.tick(), error);
        }
    }
    fn take_active(&mut self, ticket: Ticket) -> Result<Live, ScheduleError> {
        let slot = self
            .agents
            .get_mut(&ticket.agent)
            .ok_or(ScheduleError::UnknownTicket)?;
        if !matches!(&slot.work,Work::Active(live) if live.request.ticket==ticket) {
            return Err(ScheduleError::UnknownTicket);
        }
        match std::mem::replace(&mut slot.work, Work::Idle) {
            Work::Active(live) => Ok(live),
            _ => unreachable!("verified active"),
        }
    }
    fn now(&mut self, now_ms: u64) -> u64 {
        self.last_ms = self.last_ms.max(now_ms);
        self.last_ms
    }

    pub fn poll(&mut self, world: &Simulation, now_ms: u64) -> Vec<Request> {
        let now = self.now(now_ms);
        self.serial = self.serial.max(world.highest_pending_model_serial());
        let tick = world.tick();
        let expired: Vec<_> = self
            .agents
            .values()
            .filter_map(|slot| match &slot.work {
                Work::Active(live) if now >= live.deadline_ms => Some(live.request.ticket),
                _ => None,
            })
            .collect();
        for ticket in expired {
            if let Ok(live) = self.take_active(ticket) {
                self.retry_or_fallback(
                    world,
                    ticket.agent,
                    live,
                    now,
                    ScheduleError::Timeout,
                    true,
                );
            }
        }
        let mut active = self
            .agents
            .values()
            .filter(|slot| matches!(slot.work, Work::Active(_)))
            .count();
        let mut order: Vec<_> = self.agents.keys().copied().collect();
        if let Some(cursor) = self.cursor {
            let offset = order.partition_point(|&id| id <= cursor);
            order.rotate_left(offset);
        }
        let mut requests = Vec::new();
        for id in order {
            if self.awaiting.values().any(|&awaiting| awaiting == id) {
                continue;
            }
            let slot = self.agents.get_mut(&id).expect("known agent");
            if slot.paused {
                continue;
            }
            if slot.followup && matches!(slot.work, Work::Idle) {
                slot.work = Work::Queued;
                slot.followup = false;
            }
            let eligible = match slot.work {
                Work::Idle => tick >= slot.next_tick,
                Work::Queued => now >= slot.next_manual_ms,
                Work::Retry { .. } => true,
                Work::Active(_) => false,
            };
            if !eligible {
                continue;
            }
            if matches!(slot.work, Work::Active(_)) {
                continue;
            }
            let local = slot.config.profile == LOCAL_PROFILE;
            if !local && active == MAX_IN_FLIGHT {
                continue;
            }
            let (decision, attempt) = match std::mem::replace(&mut slot.work, Work::Idle) {
                Work::Retry {
                    decision,
                    attempt,
                    ready_ms,
                } => {
                    if now < ready_ms {
                        slot.work = Work::Retry {
                            decision,
                            attempt,
                            ready_ms,
                        };
                        continue;
                    }
                    if !Self::fresh(world, &decision, id, now) {
                        self.fallback(id, tick, ScheduleError::Stale);
                        continue;
                    }
                    (decision, attempt)
                }
                Work::Idle | Work::Queued => {
                    slot.next_tick = tick.saturating_add(slot.config.period_ticks);
                    slot.next_manual_ms = now.saturating_add(RETRY_DELAY_MS);
                    let Some(observation) = Observation::current(world, id) else {
                        self.fallback(id, tick, ScheduleError::UnknownAgent);
                        continue;
                    };
                    if local {
                        self.report(id, tick, PublicOutcome::LocalRules, None);
                        continue;
                    }
                    let Some(revision) = slot.revision.checked_add(1) else {
                        self.fallback(id, tick, ScheduleError::Exhausted);
                        continue;
                    };
                    slot.revision = revision;
                    (
                        Decision {
                            observation,
                            tick,
                            seed: world.seed(),
                            started_ms: now,
                            revision,
                        },
                        1,
                    )
                }
                Work::Active(_) => unreachable!("active skipped"),
            };
            if slot.used >= slot.config.budget
                || self.total_attempts >= MAX_GLOBAL_ATTEMPTS
                || self
                    .profile_attempts
                    .get(&slot.config.profile)
                    .copied()
                    .unwrap_or_default()
                    >= MAX_PROFILE_ATTEMPTS
            {
                self.fallback(id, tick, ScheduleError::Budget);
                continue;
            }
            let Some(serial) = self.serial.checked_add(1) else {
                self.fallback(id, tick, ScheduleError::Exhausted);
                continue;
            };
            self.serial = serial;
            let ticket = Ticket {
                serial,
                revision: decision.revision,
                agent: id,
            };
            let request = Request {
                ticket,
                agent: id,
                profile: slot.config.profile.clone(),
                observation: decision.observation.clone(),
                attempt,
            };
            self.total_attempts += 1;
            slot.used += 1;
            self.used_by_agent.insert(id, slot.used);
            *self
                .profile_attempts
                .entry(slot.config.profile.clone())
                .or_default() += 1;
            slot.work = Work::Active(Live {
                request: request.clone(),
                deadline_ms: now
                    .saturating_add(ATTEMPT_MS)
                    .min(decision.started_ms.saturating_add(DECISION_MS)),
                decision,
            });
            self.cursor = Some(id);
            active += 1;
            requests.push(request);
        }
        requests
    }

    pub fn complete(
        &mut self,
        world: &mut Simulation,
        ticket: Ticket,
        now_ms: u64,
        json: &str,
    ) -> Result<(), ScheduleError> {
        let now = self.now(now_ms);
        let live = self.take_active(ticket)?;
        if now >= live.deadline_ms {
            self.retry_or_fallback(world, ticket.agent, live, now, ScheduleError::Timeout, true);
            return Err(ScheduleError::Timeout);
        }
        let action = (|| {
            if !Self::fresh(world, &live.decision, ticket.agent, now) {
                return Err(ScheduleError::Stale);
            }
            let Some(action) = Proposal::parse(json)?.command(ticket.agent)? else {
                return Ok(PublicOutcome::Wait);
            };
            world
                .queue(Command::ModelProposal {
                    serial: ticket.serial,
                    action,
                })
                .map_err(|_| ScheduleError::WorldQueueFull)?;
            self.awaiting.insert(ticket.serial, ticket.agent);
            Ok(PublicOutcome::Queued)
        })();
        match action {
            Ok(outcome) => {
                self.report(ticket.agent, world.tick(), outcome, None);
                Ok(())
            }
            Err(error) => {
                self.fallback(ticket.agent, world.tick(), error);
                Err(error)
            }
        }
    }
    pub fn fail(
        &mut self,
        world: &Simulation,
        ticket: Ticket,
        now_ms: u64,
        retriable: bool,
    ) -> Result<(), ScheduleError> {
        let now = self.now(now_ms);
        let live = self.take_active(ticket)?;
        let error = if now >= live.deadline_ms {
            ScheduleError::Timeout
        } else {
            ScheduleError::ProviderFailure
        };
        self.retry_or_fallback(world, ticket.agent, live, now, error, retriable);
        Ok(())
    }
}
