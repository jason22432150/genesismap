//! Host-owned bounded learning. No model output touches live simulation or permissions.
use genesis_ai::{
    learning::{self, Lesson, ReplayMetrics, Strategy},
    AgentId, Proposal, PublicOutcome, PublicReport, Ticket,
};
use genesis_ai_provider::{
    complete_for_scope_before_observed_tuned, Profile, ProposalScope, RequestTuning,
};
use genesis_core::{Council, Simulation};
use ring::digest::{self, Context, SHA256};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, VecDeque},
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc::{channel, Receiver, TryRecvError},
        Arc,
    },
    thread::JoinHandle,
    time::{Duration, Instant},
};

pub const DEFAULT_LIMIT: u32 = 12;
const JOB_CALLS: u32 = 5;
const MAX_CASES: usize = 4;
const MAX_VERSIONS: usize = 8;
const REFLECTION_SYSTEM: &str = r#"You are a learning component for the game's current council, not a user assistant. Propose one typed strategy lesson. Return only {"strategy":"balanced|cautious|cooperative|reciprocal","mechanic":"surplus|spoilage|reciprocity|timing","evidence_round":NUMBER} with values chosen from the specified enums, not the literal pipe strings. Mechanics handbook v3 (peace-only, random regional natural resources) is immutable: each 60-tick season only the harvest donor can pledge; harvest may add up to 18, neighbour spoilage removes up to 14, gifts preserve at least 4 donor food, limited by need and room, at most 6. Repay only if donor owes neighbour; waiting creates no new pledge. Native forecasts are not guarantees. Learn only from the provided actual settled rounds. Select evidence from those rounds. Select a strategy compatible with your community's own survival and its own long-term cooperation or reciprocity goal. No free text, tools, commands, quantities or powers. The host evaluates a proposal on isolated copies before adoption."#;

#[derive(Clone)]
struct Captured {
    ticket: Ticket,
    round: u64,
    snapshot: String,
    observation: String,
}
#[derive(Clone)]
struct Case {
    capture: Captured,
    actual: Council,
}
#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Comparison {
    train_round: u64,
    holdout_round: u64,
    train: [ReplayMetrics; 2],
    holdout: [ReplayMetrics; 2],
    promoted: bool,
}
impl Comparison {
    fn valid_adoption(self, donor: u64) -> bool {
        self.train_round > 0
            && (self.train_round - 1) % 2 + 1 == donor
            && self.holdout_round > 0
            && (self.holdout_round - 1) % 2 + 1 == donor
            && self.holdout_round > self.train_round
            && self.train.iter().chain(self.holdout.iter()).all(|m| {
                m.first_gift <= 6
                    && m.first_donor_food <= 120
                    && (m.first_gift == 0 || m.first_donor_food >= 4)
                    && usize::try_from(m.first_reserve_shortfall)
                        .is_ok_and(|v| v <= genesis_core::POPULATION_LIMIT)
                    && (0..2).all(|i| {
                        usize::from(m.living[i]) <= genesis_core::POPULATION_LIMIT
                            && m.food[i] <= 120
                            && m.foodless_hungry[i] <= m.living[i]
                            && m.food_shortfall[i]
                                == u32::from(m.living[i]).saturating_sub(m.food[i])
                    })
            })
            && self.promoted
            && learning::improves(donor, self.train, self.holdout)
    }
}

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Version {
    number: u32,
    lesson: Option<Lesson>,
    parent: Option<usize>,
    comparison: Option<Comparison>,
}
struct Agent {
    profile_revision: u64,
    identity: String,
    generation: u64,
    enabled: bool,
    versions: Vec<Version>,
    active: usize,
    pending: Option<Captured>,
    recorded: Option<(Captured, genesis_core::GranaryChoice)>,
    cases: VecDeque<Case>,
    last_seen: u64,
    last_evaluation: u64,
    no_improvement: u8,
    errors: u8,
    last_pledge: u64,
    last_comparison: Option<Comparison>,
    state: &'static str,
    reason: &'static str,
}
impl Agent {
    fn new(profile_revision: u64, identity: String, last_seen: u64) -> Self {
        Self {
            profile_revision,
            identity,
            generation: 0,
            enabled: true,
            versions: vec![Version {
                number: 1,
                lesson: None,
                parent: None,
                comparison: None,
            }],
            active: 0,
            pending: None,
            recorded: None,
            cases: VecDeque::new(),
            last_seen,
            last_evaluation: 0,
            no_improvement: 0,
            errors: 0,
            last_pledge: 0,
            last_comparison: None,
            state: "collecting",
            reason: "",
        }
    }
    fn current(&self) -> Version {
        self.versions[self.active]
    }
    fn invalidate(&mut self) {
        self.generation = self.generation.saturating_add(1);
        self.pending = None;
        self.recorded = None;
    }
}

const ARCHIVE_SCHEMA: u32 = 1;
const MAX_ARCHIVES: usize = 16;
const MAX_METADATA: usize = 65_536;

fn digest(data: &[u8]) -> String {
    digest::digest(&SHA256, data)
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}
pub fn profile_identity(p: &Profile) -> String {
    let mut m = Context::new(&SHA256);
    m.update(b"genesismap-valley-learning-profile-v1");
    for s in [p.alias(), p.model(), p.endpoint()] {
        m.update(&(s.len() as u64).to_le_bytes());
        m.update(s.as_bytes());
    }
    m.finish()
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Archive {
    tribe: u64,
    identity: String,
    versions: Vec<Version>,
    active: usize,
}
impl Archive {
    fn valid(&self) -> bool {
        matches!(self.tribe, 1 | 2)
            && valid_digest(&self.identity)
            && (2..=MAX_VERSIONS).contains(&self.versions.len())
            && self.active < self.versions.len()
            && self.versions.iter().enumerate().all(|(i, v)| {
                v.number == (i + 1) as u32
                    && if i == 0 {
                        v.lesson.is_none() && v.parent.is_none() && v.comparison.is_none()
                    } else {
                        v.lesson.is_some_and(|l| l.evidence_round > 0)
                            && v.parent.is_some_and(|p| p < i)
                            && v.comparison.is_some_and(|c| {
                                c.valid_adoption(self.tribe)
                                    && v.lesson.is_some_and(|l| {
                                        l.evidence_round <= c.train_round
                                            && (l.evidence_round - 1) % 2 + 1 == self.tribe
                                    })
                            })
                    }
            })
    }
}
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Metadata {
    schema: u32,
    mechanics: u32,
    world_digest: String,
    archives: Vec<Archive>,
}
fn valid_digest(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn parse_metadata(s: &str) -> Result<Metadata, &'static str> {
    if s.len() > MAX_METADATA {
        return Err("metadata_too_large");
    }
    let m: Metadata = serde_json::from_str(s).map_err(|_| "metadata_invalid")?;
    let mut keys = std::collections::BTreeSet::new();
    if m.schema != ARCHIVE_SCHEMA
        || m.mechanics != learning::MECHANICS_VERSION
        || !valid_digest(&m.world_digest)
        || m.archives.len() > MAX_ARCHIVES
        || !m
            .archives
            .iter()
            .all(|a| a.valid() && keys.insert((a.tribe, a.identity.as_str())))
    {
        return Err("metadata_invalid");
    }
    Ok(m)
}

struct Job {
    actor: AgentId,
    generation: u64,
    profile_revision: u64,
    cancel: Arc<AtomicBool>,
    // The immutable backend lease belongs to the physical worker, not the
    // current logical assignment. Cancel, load, or reassignment cannot move it.
    backend: String,
    worker: JoinHandle<()>,
    rx: Receiver<Finished>,
}
struct Finished {
    attempts: u32,
    lesson: Option<Lesson>,
    train: Option<[ReplayMetrics; 2]>,
    holdout: Option<[ReplayMetrics; 2]>,
    rounds: Option<[u64; 2]>,
    reason: &'static str,
}
impl Finished {
    fn rejected(reason: &'static str, attempts: u32) -> Self {
        Self {
            attempts,
            lesson: None,
            train: None,
            holdout: None,
            rounds: None,
            reason,
        }
    }
}

pub struct Learning {
    agents: BTreeMap<AgentId, Agent>,
    archives: BTreeMap<(u64, String), Archive>,
    metadata_status: &'static str,
    job: Option<Job>,
    spent: u32,
    limit: u32,
    pub in_valley: bool,
}
impl Default for Learning {
    fn default() -> Self {
        Self {
            agents: BTreeMap::new(),
            archives: BTreeMap::new(),
            metadata_status: "none",
            job: None,
            spent: 0,
            limit: DEFAULT_LIMIT,
            in_valley: false,
        }
    }
}
impl Learning {
    pub fn set_limit(&mut self, limit: u32) -> Result<(), String> {
        if !matches!(limit, 12 | 24 | 48) {
            return Err("invalid learning limit; use 12, 24 or 48".into());
        }
        let reserved = if self.job.is_some() { JOB_CALLS } else { 0 };
        if limit < self.spent + reserved {
            return Err("cannot lower beneath spent plus reserved learning calls".into());
        }
        self.limit = limit;
        Ok(())
    }

    pub fn reserved_workers(&self) -> usize {
        usize::from(self.job.is_some())
    }
    pub fn reserved_backend_workers(&self) -> Vec<(String, usize)> {
        self.job
            .as_ref()
            .map(|job| vec![(job.backend.clone(), 1)])
            .unwrap_or_default()
    }
    pub fn clear_world(&mut self) {
        if let Some(job) = &self.job {
            job.cancel.store(true, Ordering::Release);
        }
        self.agents.clear();
        self.archives.clear();
        self.metadata_status = "none";
        self.in_valley = false;
        // Process/session budget and an in-flight physical worker survive reset.
    }
    fn archive_agent(&mut self, actor: AgentId, state: Agent) {
        if state.versions.len() >= 2 {
            let key = (actor.subject(), state.identity.clone());
            {
                self.archives.insert(
                    key,
                    Archive {
                        tribe: actor.subject(),
                        identity: state.identity,
                        versions: state.versions,
                        active: state.active,
                    },
                );
            }
        }
    }
    pub fn reset_assignments(&mut self) {
        if let Some(job) = &self.job {
            job.cancel.store(true, Ordering::Release);
        }
        for (actor, state) in std::mem::take(&mut self.agents) {
            self.archive_agent(actor, state);
        }
    }
    /// Registration revisions are runtime-wide unique. Show current learning
    /// state plus an outstanding physical job without leaking profile identity
    /// hashes, captured prompts, replay contents or credentials.
    pub fn removal_impacts(&self, revision: u64) -> Vec<Value> {
        let mut impacts: BTreeMap<AgentId, Value> = self
            .agents
            .iter()
            .filter(|(_, state)| state.profile_revision == revision)
            .map(|(&actor, state)| {
                (
                    actor,
                    json!({
                        "actor":actor,"generation":state.generation.to_string(),
                        "enabled":state.enabled,"version":state.current().number,
                        "evidence":state.cases.len(),"state":state.state,
                    }),
                )
            })
            .collect();
        if let Some(job) = self
            .job
            .as_ref()
            .filter(|job| job.profile_revision == revision)
        {
            impacts
                .entry(job.actor)
                .or_insert_with(|| json!({"actor":job.actor}))["physical_job"] = json!({
                "generation":job.generation.to_string(),
                "cancelled":job.cancel.load(Ordering::Acquire)
            });
        }
        impacts.into_values().collect()
    }

    /// Only revoke learning work owned by this connection revision; keep a
    /// physically running job's immutable backend reservation until join.
    pub fn remove_profile(&mut self, revision: u64) {
        let actors: Vec<_> = self
            .agents
            .iter()
            .filter_map(|(&actor, state)| (state.profile_revision == revision).then_some(actor))
            .collect();
        for actor in actors {
            if let Some(state) = self.agents.remove(&actor) {
                self.archive_agent(actor, state);
            }
        }
        if let Some(job) = self
            .job
            .as_ref()
            .filter(|job| job.profile_revision == revision)
        {
            job.cancel.store(true, Ordering::Release);
        }
    }

    pub fn remove_agent(&mut self, actor: AgentId) {
        if let Some(state) = self.agents.remove(&actor) {
            self.archive_agent(actor, state);
        }
        self.cancel_actor(actor);
    }
    fn cancel_actor(&self, actor: AgentId) {
        if let Some(job) = &self.job {
            if job.actor == actor {
                job.cancel.store(true, Ordering::Release);
            }
        }
    }
    pub fn enable(
        &mut self,
        actor: AgentId,
        profile_revision: u64,
        identity: String,
        enabled: bool,
        last_seen: u64,
    ) -> Result<(), String> {
        if !matches!(actor, AgentId::Tribe(1 | 2)) {
            return Err("invalid council actor".into());
        }
        if enabled {
            if self.spent + (if self.job.is_some() { JOB_CALLS } else { 0 }) + JOB_CALLS
                > self.limit
            {
                return Err("learning budget exhausted".into());
            }
            let key = (actor.subject(), identity.clone());
            if !self.archives.contains_key(&key)
                && self
                    .agents
                    .get(&actor)
                    .is_none_or(|a| a.identity != identity)
                && self.archives.len() + self.agents.len() >= MAX_ARCHIVES
            {
                return Err("learning archive limit".into());
            }
            let replace = self
                .agents
                .get(&actor)
                .is_none_or(|a| a.profile_revision != profile_revision || a.identity != identity);
            // Reject a full archive before mutating the active assignment.
            let version_count = self
                .agents
                .get(&actor)
                .filter(|a| a.identity == identity)
                .map(|a| a.versions.len())
                .or_else(|| {
                    self.archives
                        .get(&(actor.subject(), identity.clone()))
                        .map(|a| a.versions.len())
                })
                .unwrap_or(1);
            if version_count >= MAX_VERSIONS {
                return Err("learning version limit".into());
            }
            if replace {
                self.remove_agent(actor);
                let mut state = Agent::new(profile_revision, identity.clone(), last_seen);
                if let Some(archived) = self.archives.get(&(actor.subject(), identity.clone())) {
                    state.versions = archived.versions.clone();
                    state.active = archived.active;
                }
                self.agents.insert(actor, state);
            }
            let state = self.agents.get_mut(&actor).expect("created");
            state.no_improvement = 0;
            state.errors = 0;
            state.enabled = true;
            state.state = "collecting";
            state.reason = "";
        } else if let Some(state) = self.agents.get_mut(&actor) {
            state.enabled = false;
            state.state = "paused";
            state.invalidate();
            self.cancel_actor(actor);
        }
        Ok(())
    }
    pub fn rollback(&mut self, actor: AgentId) -> Result<(), String> {
        let state = self.agents.get_mut(&actor).ok_or("no learning version")?;
        let parent = state
            .current()
            .parent
            .ok_or("no previous learning version")?;
        state.active = parent;
        state.last_comparison = None;
        state.enabled = false;
        state.state = "paused";
        state.reason = "rolled_back";
        state.invalidate();
        self.cancel_actor(actor);
        Ok(())
    }
    pub fn enabled_for(&self, actor: AgentId) -> bool {
        self.agents.get(&actor).is_some_and(|state| state.enabled)
    }
    pub fn lesson(&self, actor: AgentId) -> Option<Lesson> {
        self.agents.get(&actor).and_then(|s| s.current().lesson)
    }
    pub fn capture(&mut self, world: &Simulation, ticket: Ticket, attempt: u8, observation: &str) {
        let Some(state) = self.agents.get_mut(&ticket.agent).filter(|s| s.enabled) else {
            return;
        };
        if attempt != 1 {
            state.pending = None;
            return;
        }
        let Some(quote) = world.valley_forecast() else {
            return;
        };
        if world
            .valley()
            .is_some_and(|v| v.crisis_mandate.is_some() || v.tension_until >= quote.round)
            || world.valley_crisis().is_some_and(|c| c.eligible)
        {
            state.pending = None;
            return;
        }
        if ticket.agent != AgentId::Tribe(quote.donor) {
            return;
        }
        // Bound world before expensive serialization; large maps can still
        // have sparse snapshots, but this v1 only accepts bounded worlds.
        if world.width().saturating_mul(world.height()) > 262_144 {
            state.reason = "replay_world_too_large";
            return;
        }
        let snapshot = world.snapshot();
        let Ok(encoded) = serde_json::to_string(&snapshot) else {
            return;
        };
        if encoded.len() > learning::MAX_REPLAY_BYTES || observation.len() > 16_384 {
            state.reason = "replay_too_large";
            return;
        }
        state.pending = Some(Captured {
            ticket,
            round: quote.round,
            snapshot: encoded,
            observation: observation.to_owned(),
        });
    }
    pub fn observe(&mut self, world: &Simulation, reports: &[PublicReport]) {
        self.in_valley = world.valley().is_some();
        let Some(valley) = world.valley() else {
            return;
        };
        for (&actor, state) in &mut self.agents {
            if !state.enabled {
                continue;
            }
            // A later accepted retry or override without a matching original
            // snapshot invalidates the older evidence; never pair stale inputs.
            for report in reports
                .iter()
                .filter(|r| r.agent == actor && r.outcome == PublicOutcome::PledgeRecorded)
            {
                let Some(serial) = report.decision_id.map(|id| id.value()) else {
                    continue;
                };
                if serial <= state.last_pledge {
                    continue;
                }
                state.last_pledge = serial;
                state.recorded = match report.action {
                    Some(Proposal::Granary { choice }) => state
                        .pending
                        .take()
                        .filter(|c| c.ticket.serial == serial)
                        .map(|c| (c, choice)),
                    _ => None,
                };
            }
            // Native Council records, not provider prose, are evidence.
            if let Some(council) = valley
                .history
                .iter()
                .rev()
                .find(|c| c.donor == actor.subject() && c.round > state.last_seen)
            {
                state.last_seen = council.round;
                if let Some((capture, choice)) = state.recorded.take() {
                    if council.model
                        && council.round == capture.round
                        && council.choice == choice
                        && !valley
                            .crisis_history
                            .iter()
                            .any(|c| c.round == council.round)
                        && valley.tension_until < council.round
                    {
                        if state.cases.len() == MAX_CASES {
                            state.cases.pop_front();
                        }
                        state.cases.push_back(Case {
                            capture,
                            actual: *council,
                        });
                    }
                }
                state.pending = state.pending.take().filter(|c| c.round > council.round);
            }
        }
    }
    pub fn poll_done(&mut self) {
        let Some(job) = self.job.as_ref() else {
            return;
        };
        // Sending the result does not prove that the thread has exited.
        // Never block the simulation tick or release its physical lease early.
        if !job.worker.is_finished() {
            return;
        }
        let result = match job.rx.try_recv() {
            Ok(finished) => finished,
            Err(TryRecvError::Empty) => return,
            Err(TryRecvError::Disconnected) => Finished::rejected("worker_failed", JOB_CALLS),
        };
        // A disconnection is conservatively charged the reservation.
        self.spent = self.spent.saturating_add(result.attempts.min(JOB_CALLS));
        let job = self.job.take().expect("checked");
        // is_finished() was checked above: joining cannot wait on I/O.
        let _ = job.worker.join();
        let Some(state) = self.agents.get_mut(&job.actor).filter(|s| {
            s.enabled
                && s.generation == job.generation
                && s.profile_revision == job.profile_revision
        }) else {
            return;
        };
        if !job.cancel.load(Ordering::Acquire) {
            state.last_comparison = None;
            if let (Some(lesson), Some(train), Some(holdout), Some(rounds)) =
                (result.lesson, result.train, result.holdout, result.rounds)
            {
                let promoted = learning::improves(job.actor.subject(), train, holdout)
                    && state.versions.len() < MAX_VERSIONS;
                let comparison = Comparison {
                    train_round: rounds[0],
                    holdout_round: rounds[1],
                    train,
                    holdout,
                    promoted,
                };
                state.last_comparison = Some(comparison);
                if promoted {
                    let parent = state.active;
                    let number = state.versions.last().unwrap().number + 1;
                    state.versions.push(Version {
                        number,
                        lesson: Some(lesson),
                        parent: Some(parent),
                        comparison: Some(comparison),
                    });
                    state.active = state.versions.len() - 1;
                    state.no_improvement = 0;
                    state.errors = 0;
                    state.state = "promoted";
                    state.reason = "paired_replay_improved";
                } else {
                    state.no_improvement = state.no_improvement.saturating_add(1);
                    state.errors = 0;
                    state.state = "retained";
                    state.reason = "no_verified_improvement";
                }
            } else {
                state.errors = state.errors.saturating_add(1);
                state.no_improvement = 0;
                state.state = "retained";
                state.reason = result.reason;
            }
            if state.no_improvement >= 3
                || state.errors >= 3
                || state.versions.len() >= MAX_VERSIONS
            {
                state.enabled = false;
                state.state = "paused";
                state.reason = if state.versions.len() >= MAX_VERSIONS {
                    "version_limit"
                } else if state.errors >= 3 {
                    "consecutive_errors"
                } else {
                    "no_better_candidate"
                };
            } else if self.spent + JOB_CALLS > self.limit {
                state.enabled = false;
                state.state = "budget_exhausted";
                state.reason = "learning_budget";
            }
        }
    }
    pub fn next_actor(&mut self) -> Option<AgentId> {
        if self.job.is_some() {
            return None;
        }
        if self.spent + JOB_CALLS > self.limit {
            for state in self.agents.values_mut().filter(|s| s.enabled) {
                state.state = "budget_exhausted";
                state.reason = "learning_budget";
                state.enabled = false;
            }
            return None;
        }
        self.agents
            .iter()
            .find(|(_, s)| {
                s.enabled
                    && s.cases.len() >= MAX_CASES
                    && s.cases.back().is_some_and(|c| {
                        s.last_evaluation == 0
                            || c.actual.round >= s.last_evaluation.saturating_add(8)
                    })
            })
            .map(|(&actor, _)| actor)
    }
    pub fn start_with_backend(
        &mut self,
        actor: AgentId,
        profile: Profile,
        profile_revision: u64,
        base: &str,
        backend: String,
    ) {
        if self.job.is_some() || self.spent + JOB_CALLS > self.limit {
            return;
        }
        let Some(state) = self.agents.get_mut(&actor).filter(|s| {
            s.enabled && s.profile_revision == profile_revision && s.cases.len() >= MAX_CASES
        }) else {
            return;
        };
        let cases: Vec<_> = state.cases.iter().cloned().collect();
        state.last_evaluation = cases.last().unwrap().actual.round;
        let incumbent = state.current().lesson;
        let (tx, rx) = channel();
        let cancel = Arc::new(AtomicBool::new(false));
        let flag = Arc::clone(&cancel);
        let base = base.to_owned();
        let donor = actor.subject();
        let spawned = std::thread::Builder::new().spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                evaluate(&profile, donor, &base, incumbent, cases, &flag)
            }))
            .unwrap_or_else(|_| Finished::rejected("worker_failed", JOB_CALLS));
            let _ = tx.send(result);
        });
        let Ok(worker) = spawned else {
            state.state = "retained";
            state.reason = "worker_failed";
            return;
        };
        state.state = "evaluating";
        state.reason = "";
        self.job = Some(Job {
            actor,
            generation: state.generation,
            profile_revision,
            cancel,
            backend,
            worker,
            rx,
        });
    }
    fn sidecar(path: &str) -> std::path::PathBuf {
        let mut p = std::path::PathBuf::from(path).into_os_string();
        p.push(format!(".learning-v{}.sqlite", learning::MECHANICS_VERSION));
        p.into()
    }
    fn check_sidecar(path: &std::path::Path) -> Result<bool, &'static str> {
        match std::fs::symlink_metadata(path) {
            Ok(meta) => {
                if !meta.is_file() || meta.file_type().is_symlink() {
                    return Err("metadata_not_regular");
                }
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    if meta.permissions().mode() & 0o077 != 0 {
                        return Err("metadata_not_private");
                    }
                }
                Ok(true)
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(false),
            Err(_) => Err("metadata_access"),
        }
    }
    fn publish_new_sidecar(
        sidecar: &std::path::Path,
        payload: &str,
        save: impl FnOnce(&std::path::Path, &str) -> Result<(), &'static str>,
    ) -> Result<(), &'static str> {
        use std::sync::atomic::AtomicU64;
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let mut temp_name = sidecar.as_os_str().to_os_string();
        temp_name.push(format!(
            ".new-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let temp = std::path::PathBuf::from(temp_name);
        let mut options = std::fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        options.open(&temp).map_err(|_| "metadata_create")?;
        // Only publish a complete, closed SQLite DB. Link is atomic and
        // refuses overwrite. Never delete a sidecar that pre-existed.
        let result = save(&temp, payload)
            .and_then(|()| std::fs::hard_link(&temp, sidecar).map_err(|_| "metadata_publish"));
        let _ = std::fs::remove_file(&temp);
        result
    }
    pub fn write_metadata(&self, path: &str, snapshot: &str) -> Result<(), &'static str> {
        let sidecar = Self::sidecar(path);
        let exists = Self::check_sidecar(&sidecar)?;
        if !exists && !self.has_metadata() {
            return Ok(());
        }
        let payload = self.metadata(snapshot)?;
        if exists {
            let old = genesis_storage::load(&sidecar, genesis_storage::Slot::Current)
                .map_err(|_| "metadata_existing_invalid")?;
            if !Self::validate_metadata(&old) {
                return Err("metadata_existing_invalid");
            }
            genesis_storage::save(&sidecar, &payload).map_err(|_| "metadata_write")
        } else {
            Self::publish_new_sidecar(&sidecar, &payload, |temp, data| {
                genesis_storage::save(temp, data).map_err(|_| "metadata_write")
            })
        }
    }
    pub fn read_metadata(
        &mut self,
        path: &str,
        snapshot: &str,
        previous: bool,
    ) -> Result<(), &'static str> {
        let sidecar = Self::sidecar(path);
        if !Self::check_sidecar(&sidecar)? {
            return Ok(());
        }
        // World and learning DB commits are separate. After an interrupted
        // sidecar save, the same world digest may be in the opposite slot.
        let slots = if previous {
            [
                genesis_storage::Slot::Previous,
                genesis_storage::Slot::Current,
            ]
        } else {
            [
                genesis_storage::Slot::Current,
                genesis_storage::Slot::Previous,
            ]
        };
        for slot in slots {
            if let Ok(payload) = genesis_storage::load(&sidecar, slot) {
                if self.stage_metadata(snapshot, &payload).is_ok() {
                    return Ok(());
                }
            }
        }
        Err("metadata_no_matching_world")
    }

    pub fn has_metadata(&self) -> bool {
        !self.archives.is_empty() || self.agents.values().any(|a| a.versions.len() >= 2)
    }
    pub fn metadata(&self, world_snapshot: &str) -> Result<String, &'static str> {
        let mut archives = self.archives.clone();
        for (&actor, state) in &self.agents {
            if state.versions.len() >= 2 {
                archives.insert(
                    (actor.subject(), state.identity.clone()),
                    Archive {
                        tribe: actor.subject(),
                        identity: state.identity.clone(),
                        versions: state.versions.clone(),
                        active: state.active,
                    },
                );
            }
        }
        if archives.len() > MAX_ARCHIVES {
            return Err("metadata_limit");
        }
        let m = Metadata {
            schema: ARCHIVE_SCHEMA,
            mechanics: learning::MECHANICS_VERSION,
            world_digest: digest(world_snapshot.as_bytes()),
            archives: archives.into_values().collect(),
        };
        let s = serde_json::to_string(&m).map_err(|_| "metadata_invalid")?;
        parse_metadata(&s)?;
        Ok(s)
    }
    pub fn stage_metadata(
        &mut self,
        saved_snapshot: &str,
        payload: &str,
    ) -> Result<(), &'static str> {
        let metadata = parse_metadata(payload)?;
        if metadata.world_digest != digest(saved_snapshot.as_bytes()) {
            return Err("metadata_world_mismatch");
        }
        self.archives = metadata
            .archives
            .into_iter()
            .map(|a| ((a.tribe, a.identity.clone()), a))
            .collect();
        self.metadata_status = "staged";
        Ok(())
    }
    pub fn mark_metadata_error(&mut self) {
        self.metadata_status = "metadata_invalid";
    }
    pub fn validate_metadata(payload: &str) -> bool {
        parse_metadata(payload).is_ok()
    }
    pub fn agent_status(
        &self,
        actor: AgentId,
        profile: &str,
        model: &str,
        eligible: bool,
        identity: &str,
    ) -> Value {
        let s = self.agents.get(&actor);
        let lesson = s.and_then(|x| x.current().lesson);
        let archive = self.archives.get(&(actor.subject(), identity.to_owned()));
        let versions = s
            .map(|x| x.versions.len())
            .or_else(|| archive.map(|a| a.versions.len()))
            .unwrap_or(1);
        let can_enable = eligible
            && !s.is_some_and(|x| x.enabled)
            && versions < MAX_VERSIONS
            && (archive.is_some()
                || s.is_some()
                || self.archives.len() + self.agents.len() < MAX_ARCHIVES)
            && self.spent + (if self.job.is_some() { JOB_CALLS } else { 0 }) + JOB_CALLS
                <= self.limit;
        json!({"tribe":actor.subject(),"profile":profile,"model":model,"eligible":eligible,"can_enable":can_enable,"enabled":s.is_some_and(|x|x.enabled),
            "version":s.map_or(1,|x|x.current().number),"strategy":lesson.map_or(Strategy::Balanced,|l|l.strategy),"lesson":lesson,
            "evidence":s.map_or(0,|x|x.cases.len()),"state":s.map_or("disabled",|x|x.state),
            "can_rollback":s.is_some_and(|x|x.current().parent.is_some()),"reason":s.map_or(if archive.is_some(){"saved_strategy_available"}else{""},|x|x.reason),"restorable_version":archive.map(|a|a.versions[a.active].number),"comparison":s.and_then(|x|x.last_comparison.or(x.current().comparison))})
    }
    pub fn status(&self, agents: Vec<Value>) -> Value {
        json!({"limit":self.limit,"spent":self.spent,"reserved":if self.job.is_some(){JOB_CALLS}else{0},"active_worker":self.job.is_some(),"metadata_status":self.metadata_status,"fixed_tuning":{"max_output_tokens":128,"timeout_ms":12000,"history_limit":4,"temperature_milli":0,"thinking_enabled":false,"mechanics_version":learning::MECHANICS_VERSION},"agents":agents})
    }
}

fn evaluate(
    profile: &Profile,
    donor: u64,
    base: &str,
    incumbent: Option<Lesson>,
    cases: Vec<Case>,
    cancel: &AtomicBool,
) -> Finished {
    let mut attempts = 0u32;
    let mut call = |scope,
                    system: &str,
                    observation: &str,
                    available: Option<Vec<serde_json::Value>>|
     -> Result<String, &'static str> {
        if cancel.load(Ordering::Acquire) {
            return Err("cancelled");
        }
        if profile.verify_unlimited_local_llama().is_err() {
            return Err("profile_unverified");
        }
        if cancel.load(Ordering::Acquire) {
            return Err("cancelled");
        }
        attempts += 1;
        let tuning = RequestTuning {
            temperature: 0.0,
            enable_thinking: false,
            reasoning_budget: None,
            available_proposals: available,
        };
        complete_for_scope_before_observed_tuned(
            profile,
            scope,
            system,
            observation,
            128,
            Instant::now() + Duration::from_secs(12),
            &tuning,
            |_| {},
        )
        .map(|result| result.content)
        .map_err(|_| "provider_failure")
    };
    // Holdout is not shown to the reflection model. Keep it blind until
    // the paired challenges on its original observation are issued.
    let evidence: Vec<_> = cases[..cases.len() - 1]
        .iter()
        .map(|c| c.actual.round)
        .collect();
    let records: Vec<_> = cases[..cases.len() - 1].iter().map(|c| c.actual).collect();
    let input = json!({"donor": donor, "current_strategy": incumbent, "actual_councils": records, "mechanics_version":learning::MECHANICS_VERSION}).to_string();
    let reflected = match call(
        ProposalScope::ValleyReflection,
        REFLECTION_SYSTEM,
        &input,
        None,
    ) {
        Ok(text) => text,
        Err(reason) => return Finished::rejected(reason, attempts),
    };
    let Ok(lesson) = learning::parse_lesson(&reflected, &evidence) else {
        return Finished::rejected("invalid_lesson", attempts);
    };
    if incumbent.is_some_and(|l| l.strategy == lesson.strategy && l.mechanic == lesson.mechanic) {
        return Finished::rejected("no_change", attempts);
    }
    let old = learning::strategy_prompt(base, incumbent);
    let new = learning::strategy_prompt(base, Some(lesson));
    let mut evaluate_case = |case: &Case| -> Result<[ReplayMetrics; 2], &'static str> {
        // Live, training and holdout share the exact captured native mask,
        // the same fixed tuning and strict JSON grammar. Never replay a v4
        // archive or accept an observation with mismatched eligible actions.
        let snapshot: genesis_core::Snapshot =
            serde_json::from_str(&case.capture.snapshot).map_err(|_| "invalid_evidence")?;
        let world = Simulation::restore(snapshot).map_err(|_| "invalid_evidence")?;
        let props = genesis_ai::available_proposals_for(&world, AgentId::Tribe(donor));
        let available: Vec<_> = props.iter().map(|p| p.wire_json()).collect();
        let observation: Value =
            serde_json::from_str(&case.capture.observation).map_err(|_| "invalid_evidence")?;
        if observation["available_actions"] != json!(available) {
            return Err("action_mask_mismatch");
        }
        let a = call(
            ProposalScope::ValleyCouncil,
            &old,
            &case.capture.observation,
            Some(available.clone()),
        )?;
        let b = call(
            ProposalScope::ValleyCouncil,
            &new,
            &case.capture.observation,
            Some(available),
        )?;
        if [&a, &b]
            .iter()
            .any(|raw| !Proposal::parse(raw).is_ok_and(|p| props.contains(&p)))
        {
            return Err("action_unavailable");
        }
        Ok([
            learning::replay(&case.capture.snapshot, donor, case.capture.round, &a)?,
            learning::replay(&case.capture.snapshot, donor, case.capture.round, &b)?,
        ])
    };
    // Train on the cited settled case (or later training case), never
    // earlier than the evidence, and reserve the latest independent holdout.
    let Some(training) = cases[..cases.len() - 1]
        .iter()
        .find(|c| c.actual.round >= lesson.evidence_round)
    else {
        return Finished::rejected("unknown_evidence", attempts);
    };
    let train = match evaluate_case(training) {
        Ok(result) => result,
        Err(reason) => return Finished::rejected(reason, attempts),
    };
    let holdout = match evaluate_case(cases.last().unwrap()) {
        Ok(result) => result,
        Err(reason) => return Finished::rejected(reason, attempts),
    };
    Finished {
        attempts,
        lesson: Some(lesson),
        train: Some(train),
        holdout: Some(holdout),
        rounds: Some([training.actual.round, cases.last().unwrap().actual.round]),
        reason: "",
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ai_runtime::AiRuntime;
    use genesis_ai::{AgentConfig, Fallback, Scheduler};
    use std::{
        io::{Read, Write},
        net::TcpListener,
        sync::Mutex,
        thread,
    };

    fn profile(url: &str, model: &str) -> Profile {
        genesis_ai_provider::Profile::new("fixture", url, model, false, 12000)
            .unwrap()
            .with_compatibility(genesis_ai_provider::ProviderCompatibility::LlamaCpp)
    }

    #[test]
    fn completed_message_does_not_release_learning_worker_until_thread_exits() {
        let actor = AgentId::Tribe(1);
        let (tx, rx) = channel();
        let (sent_tx, sent_rx) = channel();
        let (release_tx, release_rx) = channel();
        let worker = thread::spawn(move || {
            tx.send(Finished::rejected("synthetic", 1)).unwrap();
            sent_tx.send(()).unwrap();
            // Deliberately leave the worker alive after it sent the result.
            release_rx.recv().unwrap();
        });
        let mut learning = Learning {
            job: Some(Job {
                actor,
                generation: 1,
                profile_revision: 1,
                cancel: Arc::new(AtomicBool::new(false)),
                backend: "backend-lease-test".into(),
                worker,
                rx,
            }),
            ..Learning::default()
        };
        let lease = vec![("backend-lease-test".to_owned(), 1)];
        assert_eq!(learning.reserved_backend_workers(), lease);
        sent_rx.recv_timeout(Duration::from_secs(2)).unwrap();
        learning.clear_world();
        learning.reset_assignments();
        learning.remove_agent(actor);
        learning.poll_done();
        let reserved = learning.reserved_workers();
        let backend = learning.reserved_backend_workers();
        let spent = learning.spent;
        release_tx.send(()).unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while learning.reserved_workers() != 0 && Instant::now() < deadline {
            learning.poll_done();
            thread::yield_now();
        }
        assert_eq!(reserved, 1, "result delivery is not physical retirement");
        assert_eq!(spent, 0, "the still-running reservation remains unsettled");
        assert_eq!(backend, lease, "cancel never moves a live backend lease");
        assert_eq!(learning.reserved_workers(), 0);
        assert!(learning.reserved_backend_workers().is_empty());
        assert_eq!(learning.spent, 1);
    }

    #[test]
    fn replaced_assignment_cannot_adopt_old_backend_learning_result() {
        let actor = AgentId::Tribe(1);
        let mut learning = Learning::default();
        let old_revision = 1;
        let old_identity = "old-learning-profile";
        learning
            .enable(actor, old_revision, old_identity.into(), true, 0)
            .unwrap();
        let actual = adopted_archive(old_identity, 2).versions[1];
        let proof = actual.comparison.unwrap();
        assert!(proof.valid_adoption(actor.subject()));
        let (tx, rx) = channel();
        let (release_tx, release_rx) = channel();
        let worker = thread::spawn(move || {
            release_rx.recv().unwrap();
            tx.send(Finished {
                attempts: JOB_CALLS,
                lesson: actual.lesson,
                train: Some(proof.train),
                holdout: Some(proof.holdout),
                rounds: Some([proof.train_round, proof.holdout_round]),
                reason: "",
            })
            .unwrap();
        });
        learning.job = Some(Job {
            actor,
            generation: learning.agents[&actor].generation,
            profile_revision: old_revision,
            cancel: Arc::new(AtomicBool::new(false)),
            backend: "backend-old".into(),
            worker,
            rx,
        });
        // Even a recycled revision/generation cannot resurrect an old result.
        learning
            .enable(actor, old_revision, "new-learning-profile".into(), true, 0)
            .unwrap();
        assert!(learning
            .job
            .as_ref()
            .unwrap()
            .cancel
            .load(Ordering::Acquire));
        assert_eq!(
            learning.reserved_backend_workers(),
            vec![("backend-old".into(), 1)]
        );
        assert_eq!(learning.agents[&actor].current().number, 1);
        release_tx.send(()).unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while learning.reserved_workers() != 0 && Instant::now() < deadline {
            learning.poll_done();
            thread::yield_now();
        }
        assert_eq!(learning.reserved_workers(), 0);
        assert!(learning.reserved_backend_workers().is_empty());
        assert_eq!(learning.spent, JOB_CALLS);
        assert_eq!(learning.agents[&actor].current().number, 1);
        assert!(learning.agents[&actor].last_comparison.is_none());
    }

    struct ModelFixture {
        address: String,
        stop: Arc<AtomicBool>,
        calls: Arc<Mutex<Vec<(String, String, bool)>>>,
        worker: Option<thread::JoinHandle<()>>,
    }

    impl ModelFixture {
        fn start(always_share: bool, reflection_delay: Duration) -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            listener.set_nonblocking(true).unwrap();
            let address = format!(
                "http://{}/v1/chat/completions",
                listener.local_addr().unwrap()
            );
            let stop = Arc::new(AtomicBool::new(false));
            let calls = Arc::new(Mutex::new(Vec::new()));
            let running = Arc::clone(&stop);
            let observed = Arc::clone(&calls);
            let worker = thread::spawn(move || {
                while !running.load(Ordering::Acquire) {
                    let Ok((mut sock, _)) = listener.accept() else {
                        thread::sleep(Duration::from_millis(1));
                        continue;
                    };
                    sock.set_nonblocking(false).unwrap();
                    sock.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
                    let mut bytes = Vec::new();
                    let mut buf = [0u8; 4096];
                    let body = loop {
                        let n = sock.read(&mut buf).unwrap();
                        assert!(n > 0);
                        bytes.extend_from_slice(&buf[..n]);
                        if let Some(pos) = bytes.windows(4).position(|v| v == b"\r\n\r\n") {
                            let headers = String::from_utf8_lossy(&bytes[..pos]);
                            let len: usize = headers
                                .lines()
                                .find_map(|line| {
                                    let (key, val) = line.split_once(':')?;
                                    key.eq_ignore_ascii_case("content-length")
                                        .then(|| val.trim().parse().unwrap())
                                })
                                .unwrap();
                            if bytes.len() >= pos + 4 + len {
                                break bytes[pos + 4..pos + 4 + len].to_vec();
                            }
                        }
                    };
                    let request: Value = serde_json::from_slice(&body).unwrap();
                    let system = request["messages"][0]["content"].as_str().unwrap();
                    let raw = request["messages"][1]["content"].as_str().unwrap();
                    let input: Value = serde_json::from_str(raw).unwrap();
                    let schema = request["response_format"]["json_schema"]["name"]
                        .as_str()
                        .unwrap();
                    let candidate = system.contains("Native advisory strategy:");
                    observed
                        .lock()
                        .unwrap()
                        .push((schema.to_owned(), raw.to_owned(), candidate));
                    let content = if schema == "genesismap_valley_reflection" {
                        let evidence = input["actual_councils"].as_array().unwrap();
                        assert_eq!(evidence.len(), 3, "blind holdout must not be in reflection");
                        thread::sleep(reflection_delay);
                        assert!(evidence
                            .iter()
                            .all(|c| c["model"] == true && c["donor"] == 1));
                        json!({"strategy":"cooperative","mechanic":"surplus","evidence_round":evidence[0]["round"]}).to_string()
                    } else if schema == "genesismap_tribe_action"
                        && input["food_dispute"]["eligible"] == true
                    {
                        assert!(request["response_format"]["json_schema"]["schema"]["anyOf"]
                            .as_array()
                            .unwrap()
                            .iter()
                            .any(|v| v["properties"]["choice"]["enum"]
                                .as_array()
                                .is_some_and(|a| a.contains(&json!("food_dispute")))));
                        json!({"action":"civilization","choice":"food_dispute"}).to_string()
                    } else if schema == "genesismap_valley_crisis" {
                        assert_eq!(input["valley"]["crisis"]["eligible"], true);
                        assert_eq!(input["id"], input["valley"]["crisis"]["actor"]);
                        json!({"action":"crisis","choice":"raid"}).to_string()
                    } else {
                        assert_eq!(schema, "genesismap_valley_council");
                        let forecast = &input["valley"]["forecast"];
                        let own = forecast["donor"].as_u64().unwrap() as usize - 1;
                        let safe = forecast["stock_if_share"][own].as_u64().unwrap()
                            >= forecast["living"][own].as_u64().unwrap().max(4);
                        {
                            let share = json!({"action":"granary","choice":"share"});
                            let keep = json!({"action":"granary","choice":"keep"});
                            let actions = input.get("available_actions").and_then(Value::as_array);
                            if candidate
                                && (safe || always_share)
                                && actions.is_none_or(|a| a.contains(&share))
                            {
                                share.to_string()
                            } else if actions.is_none_or(|a| a.contains(&keep)) {
                                keep.to_string()
                            } else {
                                json!({"action":"wait"}).to_string()
                            }
                        }
                    };
                    let response=json!({"choices":[{"message":{"role":"assistant","content":content},"finish_reason":"stop"}],"usage":{"prompt_tokens":20,"completion_tokens":4}}).to_string();
                    write!(sock,"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", response.len(),response).unwrap();
                }
            });
            Self {
                address,
                stop,
                calls,
                worker: Some(worker),
            }
        }
    }
    impl Drop for ModelFixture {
        fn drop(&mut self) {
            self.stop.store(true, Ordering::Release);
            if let Some(worker) = self.worker.take() {
                let result = worker.join();
                if !thread::panicking() {
                    result.unwrap();
                }
            }
        }
    }

    #[test]
    fn civilization_food_dispute_loopback_native_receipt_and_settlement() {
        let fixture = ModelFixture::start(false, Duration::ZERO);
        let mut snap = Simulation::civilization_demo().unwrap().snapshot();
        // This historical raid persistence fixture tests the already-hostile
        // path. Neutral disputes now create a formal declaration intent.
        snap.tick = genesis_core::DIPLOMACY_COOLDOWN;
        snap.relations = vec![genesis_core::Relation {
            a: 1,
            b: 2,
            status: genesis_core::RelationStatus::Hostile,
            cooldown_until: snap.tick,
        }];
        snap.tribes[0].economy.stock.food = 0;
        snap.tribes[1].economy.stock.food = 25;
        for r in &mut snap.entities {
            if r.tribe_id == Some(1) {
                r.hunger = 80;
                r.food = 0;
            }
            if r.combat_duty == genesis_core::CombatDuty::Guard {
                r.x = if r.tribe_id == Some(1) { 28 } else { 29 };
                r.y = 22;
            }
        }
        let mut world = Simulation::restore(snap).unwrap();
        let mut runtime = AiRuntime::new();
        runtime
            .set_profile(
                "fixture",
                &fixture.address,
                "civ-fixture",
                false,
                false,
                true,
                false,
            )
            .unwrap();
        runtime
            .configure(&world, 0, 1, "fixture", 100, 8, false)
            .unwrap();
        runtime.tick(&mut world, &[]);
        for _ in 0..300 {
            runtime.tick(&mut world, &[]);
            if serde_json::from_str::<Value>(&runtime.status()).unwrap()["reports"]
                .as_array()
                .unwrap()
                .iter()
                .any(|r| r["outcome"] == "dispute_recorded")
            {
                break;
            }
            thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(world.highest_pending_model_serial(), 0);
        assert!(world.diplomatic_intents().is_empty());
        assert!(
            serde_json::from_str::<Value>(&runtime.status()).unwrap()["reports"]
                .as_array()
                .unwrap()
                .iter()
                .any(|r| r["outcome"] == "dispute_recorded")
        );
        assert!(world.civilization().unwrap().disputes.history.is_empty());
        for _ in 0..60 {
            world.step_with_ai_control([false; 2], &[1, 2, 3]);
            if world
                .civilization()
                .unwrap()
                .disputes
                .pending
                .first()
                .is_some_and(|p| p.contacts[0] > p.contacts[1])
            {
                break;
            }
        }
        let pending = world
            .civilization()
            .unwrap()
            .disputes
            .pending
            .first()
            .unwrap();
        assert!(pending.contacts[0] > pending.contacts[1]);
        let fixture_dir = std::env::var("GENESIS_DISPUTE_FIXTURE_DIR")
            .ok()
            .map(std::path::PathBuf::from);
        if let Some(d) = &fixture_dir {
            assert!(!d.join("pending.sqlite3").exists());
            genesis_storage::save(
                d.join("pending.sqlite3"),
                &serde_json::to_string(&world.snapshot()).unwrap(),
            )
            .unwrap();
        }
        let mut snap = world.snapshot();
        snap.tick = pending.expires - 1;
        snap.tribes[0].economy.stock.food = 0;
        snap.tribes[1].economy.stock.food = 25;
        for r in &mut snap.entities {
            if r.tribe_id == Some(1) {
                r.hunger = 80;
                r.food = 0;
            }
            r.combat_duty = genesis_core::CombatDuty::Civilian;
        }
        world = Simulation::restore(snap).unwrap();
        world.step_with_ai_control([false; 2], &[1, 2, 3]);
        let result = world
            .civilization()
            .unwrap()
            .disputes
            .history
            .last()
            .unwrap();
        assert_eq!(result.outcome, genesis_core::DisputeOutcome::Success);
        assert_eq!(
            result.stock_before.iter().sum::<u32>(),
            result.stock_after.iter().sum::<u32>()
        );
        println!("GENESIS_CIV_DISPUTE_NATIVE_MOCK {:?}", result);
        if let Some(d) = &fixture_dir {
            assert!(!d.join("settled.sqlite3").exists());
            genesis_storage::save(
                d.join("settled.sqlite3"),
                &serde_json::to_string(&world.snapshot()).unwrap(),
            )
            .unwrap();
        }
    }

    #[test]
    fn receiver_crisis_mock_goes_through_actual_runtime_and_native_settlement() {
        let fixture = ModelFixture::start(false, Duration::ZERO);
        let mut snapshot = Simulation::valley_demo().unwrap().snapshot();
        snapshot.tick = 59;
        snapshot.tribes[0].economy.stock.food = 20;
        snapshot.tribes[1].economy.stock.food = 0;
        for r in &mut snapshot.entities {
            if r.tribe_id == Some(2) {
                r.hunger = 85;
                r.food = 0;
            }
        }
        let mut world = Simulation::restore(snapshot).unwrap();
        assert!(world.valley_crisis().unwrap().eligible);
        let mut runtime = AiRuntime::new();
        runtime
            .set_profile(
                "fixture",
                &fixture.address,
                "crisis-fixture",
                false,
                false,
                true,
                false,
            )
            .unwrap();
        runtime
            .configure(&world, 0, 2, "fixture", 60, 8, false)
            .unwrap();
        runtime.tick(&mut world, &[]);
        for _ in 0..300 {
            runtime.tick(&mut world, &[]);
            if world.highest_pending_model_serial() != 0 {
                break;
            }
            thread::sleep(Duration::from_millis(5));
        }
        assert!(world.highest_pending_model_serial() != 0);
        world
            .queue(genesis_core::Command::ModelProposal {
                serial: 999,
                action: genesis_core::ModelAction::Granary {
                    tribe_id: 1,
                    choice: genesis_core::GranaryChoice::Keep,
                },
            })
            .unwrap();
        let events = world.step_with_crisis_control(runtime.crisis_external_control());
        runtime.tick(&mut world, &events);
        let valley = world.valley().unwrap();
        let result = valley
            .crisis_history
            .last()
            .expect("native crisis settlement");
        assert!(result.model && result.actor == 2 && result.round == 1);
        assert_eq!(
            result.stock_before,
            valley.history.last().unwrap().stock_after
        );
        assert_eq!(
            result.stock_before.iter().sum::<u32>(),
            result.stock_after.iter().sum::<u32>()
        );
        assert_eq!(
            fixture.calls.lock().unwrap()[0].0,
            "genesismap_valley_crisis"
        );
        assert!(
            serde_json::from_str::<Value>(&runtime.status()).unwrap()["reports"]
                .as_array()
                .unwrap()
                .iter()
                .any(|r| r["outcome"] == "crisis_recorded")
        );
        println!("GENESIS_CRISIS_NATIVE_MOCK {:?}", result);
        // Opt-in QA handoff of this synthetic fixture; normal runs write nothing.
        if let Ok(path) = std::env::var("GENESIS_CRISIS_FIXTURE_PATH") {
            assert!(
                !std::path::Path::new(&path).exists(),
                "fixture must be a new path"
            );
            genesis_storage::save(
                std::path::Path::new(&path),
                &serde_json::to_string(&world.snapshot()).unwrap(),
            )
            .unwrap();
        }
    }
    #[test]
    fn local_runtime_reflects_on_settled_cases_and_evaluates_blind_pairs() {
        let fixture = ModelFixture::start(false, Duration::ZERO);
        let mut world = Simulation::valley_demo().unwrap();
        let mut runtime = AiRuntime::new();
        runtime
            .set_profile(
                "fixture",
                &fixture.address,
                "model-v1",
                false,
                false,
                true,
                false,
            )
            .unwrap();
        runtime
            .configure(&world, 0, 1, "fixture", 60, 8, false)
            .unwrap();
        assert!(
            runtime.set_learning(&world, 1, true).is_err(),
            "finite model must not learn"
        );
        runtime
            .set_profile(
                "fixture",
                &fixture.address,
                "model-v1",
                false,
                false,
                true,
                true,
            )
            .unwrap();
        runtime
            .configure(&world, 0, 1, "fixture", 60, 8, false)
            .unwrap();
        let status: Value = serde_json::from_str(&runtime.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["enabled"], false);
        runtime.set_learning(&world, 1, true).unwrap();
        runtime.tick(&mut world, &[]);
        while world.tick() < 420 {
            let events = world.step();
            runtime.tick(&mut world, &events);
            // Loopback provider completion is allowed, not a production pause.
            thread::sleep(Duration::from_millis(3));
        }
        let before = world.snapshot();
        for _ in 0..1000 {
            runtime.tick(&mut world, &[]);
            let status: Value = serde_json::from_str(&runtime.status()).unwrap();
            if status["learning"]["spent"] == 5 && status["learning"]["active_worker"] == false {
                break;
            }
            thread::sleep(Duration::from_millis(3));
        }
        let status: Value = serde_json::from_str(&runtime.status()).unwrap();
        println!("LEARNING_MOCK_RESULT {}", status["learning"]);
        assert_eq!(status["learning"]["spent"], 5);
        assert_eq!(status["learning"]["agents"][0]["evidence"], 4);
        assert_eq!(status["learning"]["agents"][0]["state"], "promoted");
        assert_eq!(status["learning"]["agents"][0]["version"], 2);
        assert_eq!(
            world.snapshot(),
            before,
            "learning cannot modify live world"
        );
        let calls = fixture.calls.lock().unwrap();
        let index = calls
            .iter()
            .position(|c| c.0 == "genesismap_valley_reflection")
            .unwrap();
        assert_eq!(calls.len() - index, 5);
        assert_eq!(calls[index + 1].1, calls[index + 2].1);
        assert_eq!(calls[index + 3].1, calls[index + 4].1);
        assert_ne!(calls[index + 1].1, calls[index + 3].1);
        assert!(
            !calls[index + 1].2 && calls[index + 2].2 && !calls[index + 3].2 && calls[index + 4].2
        );
        drop(calls);

        // Owner-private sidecar; no raw endpoint, transcript or native world
        // change. A fresh runtime stages the version and requires user opt-in.
        let snapshot = serde_json::to_string(&world.snapshot()).unwrap();
        let dir = std::env::temp_dir().join(format!(
            "genesis-learning-{}-{}",
            std::process::id(),
            Instant::now().elapsed().as_nanos()
        ));
        std::fs::create_dir(&dir).unwrap();
        let save = dir.join("world.sqlite3");
        genesis_storage::save(&save, &snapshot).unwrap();
        runtime
            .write_learning_metadata(save.to_str().unwrap(), &snapshot)
            .unwrap();
        let metadata_path = Learning::sidecar(save.to_str().unwrap());
        let payload =
            genesis_storage::load(&metadata_path, genesis_storage::Slot::Current).unwrap();
        assert!(!payload.contains(&fixture.address));
        assert!(!payload.contains("actual_councils"));
        let mut restored = AiRuntime::new();
        restored.read_learning_metadata(save.to_str().unwrap(), &snapshot, false, true);
        restored
            .set_profile(
                "fixture",
                &fixture.address,
                "model-v1",
                false,
                false,
                true,
                true,
            )
            .unwrap();
        restored
            .configure(&world, 0, 1, "fixture", 60, 8, false)
            .unwrap();
        let status: Value = serde_json::from_str(&restored.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["enabled"], false);
        assert_eq!(status["learning"]["agents"][0]["restorable_version"], 2);
        assert_eq!(status["learning"]["agents"][0]["version"], 1);
        restored.set_learning(&world, 1, true).unwrap();
        let status: Value = serde_json::from_str(&restored.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["version"], 2);
        restored.set_learning_defaults(true, 24).unwrap();
        restored.rollback_learning(&world, 1).unwrap();
        let status: Value = serde_json::from_str(&restored.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["version"], 1);
        assert_eq!(status["learning"]["agents"][0]["enabled"], false);
        assert_eq!(status["learning"]["agents"][0]["default_suppressed"], true);
        restored
            .configure(&world, 0, 1, "fixture", 60, 8, false)
            .unwrap();
        let status: Value = serde_json::from_str(&restored.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["enabled"], false);
        assert_eq!(status["learning"]["agents"][0]["default_suppressed"], true);
        assert_eq!(status["learning"]["default_enabled"], true);
        restored.set_learning(&world, 1, true).unwrap();
        let status: Value = serde_json::from_str(&restored.status()).unwrap();
        assert_eq!(status["learning"]["agents"][0]["enabled"], true);
        assert_eq!(status["learning"]["agents"][0]["default_suppressed"], false);
        let mut wrong = Learning::default();
        assert!(wrong
            .stage_metadata("different snapshot", &payload)
            .is_err());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    fn prime_learning(fixture: &ModelFixture) -> (Simulation, AiRuntime) {
        let mut world = Simulation::valley_demo().unwrap();
        let mut runtime = AiRuntime::new();
        runtime
            .set_profile(
                "fixture",
                &fixture.address,
                "model-v1",
                false,
                false,
                true,
                true,
            )
            .unwrap();
        runtime
            .configure(&world, 0, 1, "fixture", 60, 8, false)
            .unwrap();
        runtime.set_learning(&world, 1, true).unwrap();
        runtime.tick(&mut world, &[]);
        while world.tick() < 420 {
            let events = world.step();
            runtime.tick(&mut world, &events);
            thread::sleep(Duration::from_millis(3));
        }
        (world, runtime)
    }

    #[test]
    fn always_share_fails_real_blind_holdout_and_cannot_promote() {
        let fixture = ModelFixture::start(true, Duration::ZERO);
        let (mut world, mut runtime) = prime_learning(&fixture);
        let initial = world.snapshot();
        for _ in 0..1500 {
            runtime.tick(&mut world, &[]);
            let v: Value = serde_json::from_str(&runtime.status()).unwrap();
            if v["learning"]["spent"] == 5 && v["learning"]["active_worker"] == false {
                break;
            }
            thread::sleep(Duration::from_millis(2));
        }
        let result: Value = serde_json::from_str(&runtime.status()).unwrap();
        assert_eq!(result["learning"]["spent"], 5);
        assert_eq!(result["learning"]["agents"][0]["version"], 1);
        assert_eq!(result["learning"]["agents"][0]["state"], "retained");
        assert_eq!(
            result["learning"]["agents"][0]["reason"],
            "no_verified_improvement"
        );
        assert_eq!(initial, world.snapshot());
    }

    #[test]
    fn cancel_inflight_learning_keeps_physical_reservation_and_stops_next_call() {
        let fixture = ModelFixture::start(false, Duration::from_millis(250));
        let (mut world, mut runtime) = prime_learning(&fixture);
        for _ in 0..500 {
            if fixture
                .calls
                .lock()
                .unwrap()
                .iter()
                .any(|c| c.0 == "genesismap_valley_reflection")
            {
                break;
            }
            thread::sleep(Duration::from_millis(1));
        }
        runtime.set_learning_defaults(true, 24).unwrap();
        runtime.set_learning(&world, 1, false).unwrap();
        let status: Value = serde_json::from_str(&runtime.status()).unwrap();
        assert_eq!(status["learning"]["reserved"], 5);
        assert_eq!(status["learning"]["limit"], 24);
        assert_eq!(status["learning"]["agents"][0]["state"], "paused");
        let snapshot = world.snapshot();
        for _ in 0..1500 {
            runtime.tick(&mut world, &[]);
            let v: Value = serde_json::from_str(&runtime.status()).unwrap();
            if v["learning"]["active_worker"] == false {
                break;
            }
            thread::sleep(Duration::from_millis(2));
        }
        let result: Value = serde_json::from_str(&runtime.status()).unwrap();
        assert_eq!(result["learning"]["spent"], 1);
        assert_eq!(result["learning"]["reserved"], 0);
        assert_eq!(result["learning"]["agents"][0]["version"], 1);
        let calls = fixture.calls.lock().unwrap();
        let index = calls
            .iter()
            .position(|c| c.0 == "genesismap_valley_reflection")
            .unwrap();
        assert_eq!(calls.len() - index, 1);
        assert_eq!(world.snapshot(), snapshot);
        runtime.clear_world();
        let state: Value = serde_json::from_str(&runtime.status()).unwrap();
        assert_eq!(state["learning"]["spent"], 1);
        assert_eq!(state["learning"]["limit"], 24);
        assert_eq!(state["learning"]["default_enabled"], true);
    }

    fn adopted_archive(identity: &str, count: usize) -> Archive {
        let mut world = Simulation::valley_demo().unwrap();
        let first = serde_json::to_string(&world.snapshot()).unwrap();
        let pair = |snapshot: &str, round| {
            [
                learning::replay(
                    snapshot,
                    1,
                    round,
                    r#"{"action":"granary","choice":"keep"}"#,
                )
                .unwrap(),
                learning::replay(
                    snapshot,
                    1,
                    round,
                    r#"{"action":"granary","choice":"share"}"#,
                )
                .unwrap(),
            ]
        };
        let train = pair(&first, 1);
        world
            .queue(genesis_core::Command::ModelProposal {
                serial: 1,
                action: genesis_core::ModelAction::Granary {
                    tribe_id: 1,
                    choice: genesis_core::GranaryChoice::Keep,
                },
            })
            .unwrap();
        while world.tick() < 121 {
            world.step();
        }
        let holdout = pair(&serde_json::to_string(&world.snapshot()).unwrap(), 3);
        let proof = Comparison {
            train_round: 1,
            holdout_round: 3,
            train,
            holdout,
            promoted: true,
        };
        assert!(proof.valid_adoption(1));
        let mut versions = vec![Version {
            number: 1,
            lesson: None,
            parent: None,
            comparison: None,
        }];
        for i in 1..count {
            versions.push(Version {
                number: (i + 1) as u32,
                lesson: Some(Lesson {
                    strategy: Strategy::Cooperative,
                    mechanic: learning::Mechanic::Surplus,
                    evidence_round: 1,
                }),
                parent: Some(i - 1),
                comparison: Some(proof),
            });
        }
        Archive {
            tribe: 1,
            identity: identity.to_owned(),
            active: count - 1,
            versions,
        }
    }

    #[test]
    fn metadata_slot_alignment_retry_and_full_archive_gate() {
        let identity = profile_identity(&profile(
            "http://127.0.0.1:9876/v1/chat/completions",
            "fixture",
        ));
        let mut manager = Learning::default();
        manager
            .archives
            .insert((1, identity.clone()), adopted_archive(&identity, 2));
        let a = r#"{"world":"A"}"#;
        let b = r#"{"world":"B"}"#;
        let scratch =
            std::env::temp_dir().join(format!("genesis-learning-meta-{}", std::process::id()));
        std::fs::create_dir(&scratch).unwrap();
        let path = scratch.join("world.sqlite");
        // Previous learning mechanics remain untouched and v6 uses a fresh sidecar.
        let old_sidecar = path.with_file_name(format!(
            "{}.learning.sqlite",
            path.file_name().unwrap().to_string_lossy()
        ));
        assert_ne!(Learning::sidecar(path.to_str().unwrap()), old_sidecar);
        let sidecar = Learning::sidecar(path.to_str().unwrap());
        genesis_storage::save(&path, a).unwrap();
        let payload = manager.metadata(a).unwrap();
        let mut old_payload: Value = serde_json::from_str(&payload).unwrap();
        old_payload["mechanics"] = json!(1);
        genesis_storage::save(&old_sidecar, &old_payload.to_string()).unwrap();
        let old_bytes = std::fs::read(&old_sidecar).unwrap();
        let v2 = path.with_file_name(format!(
            "{}.learning-v2.sqlite",
            path.file_name().unwrap().to_string_lossy()
        ));
        assert_ne!(sidecar, v2);
        old_payload["mechanics"] = json!(2);
        genesis_storage::save(&v2, &old_payload.to_string()).unwrap();
        let v2_bytes = std::fs::read(&v2).unwrap();
        let v3 = path.with_file_name(format!(
            "{}.learning-v3.sqlite",
            path.file_name().unwrap().to_string_lossy()
        ));
        assert_ne!(sidecar, v3);
        old_payload["mechanics"] = json!(3);
        genesis_storage::save(&v3, &old_payload.to_string()).unwrap();
        let v3_bytes = std::fs::read(&v3).unwrap();
        // v5 learned under the old ecology/previous snapshot mechanics. Its
        // bytes remain recoverable with that version, but no archive can join
        // the new replay generation even with a matching world digest.
        let v5 = path.with_file_name(format!(
            "{}.learning-v5.sqlite",
            path.file_name().unwrap().to_string_lossy()
        ));
        assert_ne!(sidecar, v5);
        old_payload["mechanics"] = json!(5);
        genesis_storage::save(&v5, &old_payload.to_string()).unwrap();
        let v5_bytes = std::fs::read(&v5).unwrap();
        let mut old = Learning::default();
        assert!(old.stage_metadata(a, &old_payload.to_string()).is_err());
        assert!(old.archives.is_empty());
        old.read_metadata(path.to_str().unwrap(), a, false).unwrap();
        assert!(old.archives.is_empty());
        assert!(!sidecar.exists(), "loading must not mutate either sidecar");
        assert!(
            Learning::publish_new_sidecar(&sidecar, &payload, |_, _| Err(
                "simulated_first_write_failure"
            ))
            .is_err()
        );
        assert!(!sidecar.exists());
        manager.write_metadata(path.to_str().unwrap(), a).unwrap();
        // B native save succeeds, simulated crash before sidecar B: A must
        // match previous world via sidecar current, B must not inherit A.
        genesis_storage::save(&path, b).unwrap();
        let mut previous = Learning::default();
        previous
            .read_metadata(path.to_str().unwrap(), a, true)
            .unwrap();
        assert_eq!(previous.archives[&(1, identity.clone())].active, 1);
        let mut current = Learning::default();
        assert!(current
            .read_metadata(path.to_str().unwrap(), b, false)
            .is_err());
        assert!(current.archives.is_empty());
        manager.write_metadata(path.to_str().unwrap(), b).unwrap();
        current
            .read_metadata(path.to_str().unwrap(), b, false)
            .unwrap();
        current
            .enable(AgentId::Tribe(1), 1, identity.clone(), true, 0)
            .unwrap();
        current.rollback(AgentId::Tribe(1)).unwrap();
        assert_eq!(current.agents[&AgentId::Tribe(1)].current().number, 1);
        let mut wrong = Learning::default();
        let mismatch = profile_identity(&profile(
            "http://127.0.0.1:9876/v1/chat/completions",
            "other",
        ));
        wrong
            .read_metadata(path.to_str().unwrap(), b, false)
            .unwrap();
        wrong
            .enable(AgentId::Tribe(1), 1, mismatch, true, 0)
            .unwrap();
        assert!(wrong.lesson(AgentId::Tribe(1)).is_none());
        let mut full = Learning::default();
        full.archives.insert(
            (1, identity.clone()),
            adopted_archive(&identity, MAX_VERSIONS),
        );
        assert!(
            !full.agent_status(AgentId::Tribe(1), "fixture", "fixture", true, &identity)
                ["can_enable"]
                .as_bool()
                .unwrap()
        );
        assert!(full
            .enable(AgentId::Tribe(1), 1, identity, true, 0)
            .is_err());
        assert!(full.agents.is_empty() && full.job.is_none());
        // Same exact identity, newer profile revision, active history already
        // full while an older staged archive is smaller. Reject before mutation.
        let identity2 = profile_identity(&profile(
            "http://127.0.0.1:9876/v1/chat/completions",
            "fixture",
        ));
        let full_archive = adopted_archive(&identity2, MAX_VERSIONS);
        full.archives
            .insert((1, identity2.clone()), adopted_archive(&identity2, 2));
        let mut active = Agent::new(1, identity2.clone(), 0);
        active.versions = full_archive.versions;
        active.active = MAX_VERSIONS - 1;
        active.enabled = false;
        full.agents.insert(AgentId::Tribe(1), active);
        assert!(full
            .enable(AgentId::Tribe(1), 2, identity2, true, 0)
            .is_err());
        assert_eq!(full.agents[&AgentId::Tribe(1)].profile_revision, 1);
        assert_eq!(full.agents[&AgentId::Tribe(1)].versions.len(), MAX_VERSIONS);
        assert!(!full.agents[&AgentId::Tribe(1)].enabled);
        assert_eq!(
            genesis_storage::load(&path, genesis_storage::Slot::Current).unwrap(),
            b
        );
        // Pre-existing malformed sidecar is not overwritten or deleted.
        let bad = scratch.join("bad");
        let bad_sidecar = Learning::sidecar(bad.to_str().unwrap());
        let mut options = std::fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        options
            .open(&bad_sidecar)
            .unwrap()
            .write_all(b"not sqlite")
            .unwrap();
        assert!(manager.write_metadata(bad.to_str().unwrap(), a).is_err());
        assert_eq!(std::fs::read(&bad_sidecar).unwrap(), b"not sqlite");
        assert_eq!(std::fs::read(&old_sidecar).unwrap(), old_bytes);
        assert_eq!(std::fs::read(&v2).unwrap(), v2_bytes);
        assert_eq!(std::fs::read(&v3).unwrap(), v3_bytes);
        assert_eq!(std::fs::read(&v5).unwrap(), v5_bytes);
        #[cfg(unix)]
        {
            use std::os::unix::fs::{symlink, PermissionsExt};
            assert_eq!(
                std::fs::metadata(&sidecar).unwrap().permissions().mode() & 0o777,
                0o600
            );
            let link = scratch.join("link");
            symlink(&sidecar, Learning::sidecar(link.to_str().unwrap())).unwrap();
            assert!(manager.write_metadata(link.to_str().unwrap(), a).is_err());
        }
        std::fs::remove_dir_all(&scratch).unwrap();
    }

    #[test]
    fn retry_cannot_turn_old_snapshot_into_evidence_and_limits_are_authoritative() {
        let mut world = Simulation::valley_demo().unwrap();
        let actor = AgentId::Tribe(1);
        let mut scheduler = Scheduler::new();
        scheduler
            .configure(AgentConfig {
                id: actor,
                profile: "fixture".into(),
                period_ticks: 60,
                budget: 8,
                fallback: Fallback::LocalRules,
            })
            .unwrap();
        let mut learning = Learning::default();
        let identity = profile_identity(&profile(
            "http://127.0.0.1:9876/v1/chat/completions",
            "mock",
        ));
        learning
            .enable(actor, 1, identity.clone(), true, 0)
            .unwrap();
        let first = scheduler.poll(&world, 0).pop().unwrap();
        let observation = serde_json::to_string(&first.observation).unwrap();
        learning.capture(&world, first.ticket, first.attempt, &observation);
        // Simulate the same request's retry; no new snapshot may be captured.
        learning.capture(&world, first.ticket, 2, &observation);
        assert!(learning.agents[&actor].pending.is_none());
        scheduler
            .complete(
                &mut world,
                first.ticket,
                1,
                r#"{"action":"granary","choice":"keep"}"#,
            )
            .unwrap();
        let events = world.step();
        scheduler.notify_events(&world, &events);
        learning.observe(&world, &scheduler.public_reports());
        while world.tick() < 60 {
            world.step();
        }
        learning.observe(&world, &scheduler.public_reports());
        assert!(learning.agents[&actor].cases.is_empty());
        learning.spent = 10;
        assert!(learning.next_actor().is_none());
        assert_eq!(learning.agents[&actor].state, "budget_exhausted");
        assert!(
            !learning.agent_status(actor, "fixture", "mock", true, &identity)["can_enable"]
                .as_bool()
                .unwrap()
        );
        assert!(learning.set_limit(11).is_err());
        learning.set_limit(24).unwrap();
        assert!(
            learning.agent_status(actor, "fixture", "mock", true, &identity)["can_enable"]
                .as_bool()
                .unwrap()
        );
        assert!(!learning.agents[&actor].enabled);
        learning.enable(actor, 1, identity, true, 1).unwrap();
        assert!(learning.agents[&actor].enabled);
    }
}
