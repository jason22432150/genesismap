//! Composition only: networking happens off the UI/simulation thread, and
//! returning text still must pass scoped scheduler and rules validation.
use genesis_ai::{AgentConfig, AgentId, Fallback, Scheduler, Ticket};
use genesis_ai_provider::{
    complete, delete_api_key, store_api_key, Completion, Profile, ProviderError,
};
use genesis_core::{Event, Simulation};
use godot::prelude::GString;
use serde_json::json;
use std::{
    collections::BTreeMap,
    sync::mpsc::{channel, Receiver, Sender},
    time::Instant,
};

const MAX_PROFILES: usize = 8;
const MAX_HTTP_JOBS: usize = 4;
const MAX_OUTPUT_TOKENS: u32 = 128;
const HTTP_TIMEOUT_MS: u64 = 8_000;
const SYSTEM_MESSAGE: &str = r#"You are a game decision component, not a user assistant. Return a single JSON object and no prose. For any scope {"action":"wait"} is valid. For resident scope only, {"action":"rest"} is additionally valid. For tribe scope only, valid examples: {"action":"build","building":"settlement"}, {"action":"build","building":"warehouse"}, {"action":"build","building":"workshop"}, {"action":"craft","batches":1}, {"action":"set_policy","policy":"craft"}. Never output identifiers, commands, URLs, tools, credential requests, or arbitrary effects. Only the supplied game observation is relevant."#;

struct Connection {
    profile: Profile,
    public_model: String,
    revision: u64,
}

#[derive(Default)]
struct Usage {
    requests: u32,
    prompt_tokens: u64,
    completion_tokens: u64,
    provider_total_tokens: u64,
    with_usage: u32,
    transport_errors: u32,
    last_latency_ms: u64,
    last_error_kind: Option<&'static str>,
}

struct Finished {
    ticket: Ticket,
    profile: String,
    elapsed_ms: u64,
    revision: u64,
    result: Result<Completion, ProviderError>,
}

pub struct AiRuntime {
    scheduler: Scheduler,
    profiles: BTreeMap<String, Connection>,
    usage: BTreeMap<String, Usage>,
    profile_revision: u64,
    // Active jobs count actual I/O, including stale worlds, not just scheduler tickets.
    active: usize,
    clock: Instant,
    tx: Sender<Finished>,
    rx: Receiver<Finished>,
}

pub fn message(result: Result<(), String>) -> GString {
    result
        .err()
        .map(|s| GString::from(s.as_str()))
        .unwrap_or_default()
}

fn agent(kind: i64, id: i64) -> Result<AgentId, String> {
    let n = u64::try_from(id)
        .ok()
        .filter(|&n| n > 0)
        .ok_or("invalid agent id")?;
    match kind {
        0 => Ok(AgentId::Tribe(n)),
        1 => Ok(AgentId::Resident(n)),
        _ => Err("unknown AI scope".into()),
    }
}

impl AiRuntime {
    pub fn new() -> Self {
        let (tx, rx) = channel();
        Self {
            scheduler: Scheduler::new(),
            profiles: BTreeMap::new(),
            usage: BTreeMap::new(),
            profile_revision: 0,
            active: 0,
            clock: Instant::now(),
            tx,
            rx,
        }
    }

    pub fn clear_world(&mut self) {
        // Keep provider and process budgets on every world reset. Outstanding
        // completions from the previous world no longer carry valid tickets.
        self.scheduler.reset_world();
    }

    pub fn set_profile(
        &mut self,
        id: &str,
        endpoint: &str,
        model: &str,
        require_key: bool,
        allow_tailscale_http: bool,
    ) -> Result<(), String> {
        if id.eq_ignore_ascii_case("local")
            || id.is_empty()
            || id.len() > 32
            || !id
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
        {
            return Err("invalid profile alias (local is reserved)".into());
        }
        if !self.profiles.contains_key(id) && self.profiles.len() >= MAX_PROFILES {
            return Err("profile limit reached".into());
        }
        let profile = Profile::new_with_tailscale_http(
            id,
            endpoint,
            model,
            require_key,
            HTTP_TIMEOUT_MS,
            allow_tailscale_http,
        )
        .map_err(|e| {
            // Ask the same pure parser if this exact endpoint could work as a
            // keyless opted-in profile. Never infer trust from a string prefix.
            if e.kind() == "invalid_profile"
                && (!allow_tailscale_http || require_key)
                && Profile::new_with_tailscale_http(
                    id,
                    endpoint,
                    model,
                    false,
                    HTTP_TIMEOUT_MS,
                    true,
                )
                .is_ok()
            {
                if allow_tailscale_http {
                    "tailnet_keys_forbidden"
                } else {
                    "tailnet_opt_in_required"
                }
            } else {
                e.kind()
            }
        })?;
        // Read-only OS route validation; saving a profile does not contact it.
        profile.verify_tailscale_route().map_err(|e| e.kind())?;
        let revision = self
            .profile_revision
            .checked_add(1)
            .ok_or("profile revision limit reached")?;
        self.profile_revision = revision;
        if self.profiles.contains_key(id) {
            self.scheduler.reset_world();
            if let Some(usage) = self.usage.get_mut(id) {
                usage.last_error_kind = None;
            }
        }
        self.profiles.insert(
            id.into(),
            Connection {
                profile,
                public_model: model.into(),
                revision,
            },
        );
        Ok(())
    }

    pub fn set_key(&self, id: &str, key: &str) -> Result<(), String> {
        let p = &self.profiles.get(id).ok_or("profile not found")?.profile;
        if p.uses_tailscale_http() {
            return Err("tailnet_keys_forbidden".into());
        }
        store_api_key(p, key).map_err(|e| e.to_string())
    }

    pub fn remove_key(&self, id: &str) -> Result<(), String> {
        let p = &self.profiles.get(id).ok_or("profile not found")?.profile;
        if p.uses_tailscale_http() {
            // This alias has no Tailnet credential. Never delete a legacy key
            // for another transport when the active profile is keyless.
            return Err("tailnet_keys_forbidden".into());
        }
        delete_api_key(p).map_err(|e| e.to_string())
    }

    #[allow(clippy::too_many_arguments)]
    pub fn configure(
        &mut self,
        sim: &Simulation,
        kind: i64,
        id: i64,
        profile: &str,
        period: i64,
        budget: i64,
        pause_agent: bool,
    ) -> Result<(), String> {
        let id = agent(kind, id)?;
        let exists = match id {
            AgentId::Tribe(id) => sim.tribes().iter().any(|p| p.id == id),
            AgentId::Resident(id) => sim.residents().iter().any(|p| p.id == id),
        };
        if !exists {
            return Err("agent not present in this world".into());
        }
        let profile = if profile.is_empty() { "local" } else { profile };
        if profile != "local" && !self.profiles.contains_key(profile) {
            return Err("profile not found".into());
        }
        self.scheduler
            .configure(AgentConfig {
                id,
                profile: profile.into(),
                period_ticks: u64::try_from(period).map_err(|_| "invalid period")?,
                budget: u32::try_from(budget).map_err(|_| "invalid budget")?,
                fallback: if pause_agent {
                    Fallback::PauseAgent
                } else {
                    Fallback::LocalRules
                },
            })
            .map_err(|e| e.to_string())
    }

    pub fn trigger(&mut self, kind: i64, id: i64) -> Result<(), String> {
        self.scheduler
            .trigger(agent(kind, id)?)
            .map_err(|e| e.to_string())
    }

    pub fn tick(&mut self, sim: &mut Simulation, events: &[Event]) {
        let now = self.clock.elapsed().as_millis().min(u128::from(u64::MAX)) as u64;
        while let Ok(finished) = self.rx.try_recv() {
            self.active = self.active.saturating_sub(1);
            let is_current_profile = self
                .profiles
                .get(&finished.profile)
                .is_some_and(|profile| profile.revision == finished.revision);
            let u = self.usage.entry(finished.profile).or_default();
            u.last_latency_ms = finished.elapsed_ms;
            match finished.result {
                Ok(completion) => {
                    if is_current_profile {
                        u.last_error_kind = None;
                    }
                    if let Some(n) = completion.prompt_tokens {
                        u.prompt_tokens += u64::from(n);
                    }
                    if let Some(n) = completion.completion_tokens {
                        u.completion_tokens += u64::from(n);
                    }
                    if let Some(n) = completion.total_tokens {
                        u.provider_total_tokens += u64::from(n);
                    }
                    if completion.total_tokens.is_some()
                        || completion.prompt_tokens.is_some()
                        || completion.completion_tokens.is_some()
                    {
                        u.with_usage += 1;
                    }
                    let _ = self
                        .scheduler
                        .complete(sim, finished.ticket, now, &completion.content);
                }
                Err(error) => {
                    if is_current_profile {
                        u.last_error_kind = Some(error.kind());
                    }
                    u.transport_errors += 1;
                    let retry = matches!(error.kind(), "timeout" | "unavailable");
                    let _ = self.scheduler.fail(sim, finished.ticket, now, retry);
                }
            }
        }
        self.scheduler.notify_events(sim, events);
        for request in self.scheduler.poll(sim, now) {
            let Some(connection) = self.profiles.get(&request.profile) else {
                // Local rules never use credentials, network, or model text.
                if request.profile == "local" {
                    let _ =
                        self.scheduler
                            .complete(sim, request.ticket, now, r#"{"action":"wait"}"#);
                } else {
                    let _ = self.scheduler.fail(sim, request.ticket, now, false);
                }
                continue;
            };
            if self.active >= MAX_HTTP_JOBS {
                let _ = self.scheduler.fail(sim, request.ticket, now, false);
                continue;
            }
            let Ok(input) = serde_json::to_string(&request.observation) else {
                let _ = self.scheduler.fail(sim, request.ticket, now, false);
                continue;
            };
            let tx = self.tx.clone();
            let p = connection.profile.clone();
            let alias = request.profile.clone();
            let revision = connection.revision;
            let ticket = request.ticket;
            let spawn = std::thread::Builder::new()
                .name("genesismap-model".into())
                .spawn(move || {
                    let started = Instant::now();
                    let result = complete(&p, SYSTEM_MESSAGE, &input, MAX_OUTPUT_TOKENS);
                    let elapsed_ms = started.elapsed().as_millis().min(u128::from(u64::MAX)) as u64;
                    let _ = tx.send(Finished {
                        ticket,
                        profile: alias,
                        elapsed_ms,
                        revision,
                        result,
                    });
                });
            if spawn.is_ok() {
                self.active += 1;
                self.usage.entry(request.profile).or_default().requests += 1;
            } else {
                let _ = self.scheduler.fail(sim, request.ticket, now, false);
            }
        }
    }

    pub fn status(&self) -> String {
        let profiles:Vec<_>=self.profiles.iter().map(|(id,p)| {
            let usage=self.usage.get(id);
            json!({"id":id, "model":p.public_model,
                "tailscale_http":p.profile.uses_tailscale_http(),
                "last_error_kind":usage.and_then(|u| u.last_error_kind),
                "requests":usage.map_or(0,|u|u.requests), "usage_reported":usage.map_or(0,|u|u.with_usage),
                "prompt_tokens":usage.map_or(0,|u|u.prompt_tokens), "completion_tokens":usage.map_or(0,|u|u.completion_tokens),
                "total_tokens":usage.map_or(0,|u|u.provider_total_tokens), "transport_errors":usage.map_or(0,|u|u.transport_errors), "last_latency_ms":usage.map_or(0,|u|u.last_latency_ms)})
        }).collect();
        // No endpoint paths, credentials, request body, response text, or access to unscoped world data.
        json!({"profiles":profiles, "agents":self.scheduler.public_agents(), "reports":self.scheduler.public_reports()}).to_string()
    }
}
