//! Human-only bounded in-memory observation of existing dispatch, not a scheduler.
use genesis_ai::{AgentId, Proposal, PublicOutcome, PublicReport, ScheduleError, Ticket};
use genesis_ai_provider::Completion;
use serde_json::{json, Value};
use std::collections::VecDeque;

const MAX_ROWS: usize = 32;
const MAX_OBSERVATION_BYTES: usize = 16_384;
const MAX_SERIALIZED_BYTES: usize = 512 * 1024;
const WITHHELD: &str = "[withheld: not a valid public game proposal]";

#[derive(Default)]
pub(crate) struct Transcript {
    rows: VecDeque<Value>,
    revision: u64,
    seen_reports: VecDeque<PublicReport>,
}

fn actor(id: AgentId) -> &'static str {
    match id {
        AgentId::Resident(_) => "resident",
        AgentId::Tribe(_) => "tribe",
    }
}
fn clip(s: &str, bytes: usize) -> (&str, bool) {
    if s.len() <= bytes {
        return (s, false);
    }
    let mut end = bytes;
    while !s.is_char_boundary(end) {
        end -= 1;
    }
    (&s[..end], true)
}
pub(crate) fn public_label(s: &str) -> &str {
    // Connection labels are public configuration, not authorization.
    // Refuse obvious secret/endpoint-shaped values even if entered as a label.
    let lower = s.to_ascii_lowercase();
    if lower.contains("://")
        || lower.contains("bearer")
        || lower.contains("api_key")
        || lower.contains("token=")
        || lower.starts_with("sk-")
        || lower.starts_with("ghp_")
        || lower.starts_with("eyj")
        || s.chars().any(char::is_control)
    {
        "[withheld]"
    } else {
        clip(s, 160).0
    }
}

impl Transcript {
    fn touch(&mut self) {
        self.revision = self.revision.saturating_add(1);
    }

    fn trim(&mut self) {
        while self.rows.len() > MAX_ROWS
            || self.rows.iter().map(|v| v.to_string().len()).sum::<usize>()
                > MAX_SERIALIZED_BYTES - 1024
        {
            let victim = self
                .rows
                .iter()
                .position(|row| row["status"] != "pending")
                .unwrap_or(0);
            self.rows.remove(victim);
        }
    }

    fn push(&mut self, row: Value) {
        self.rows.push_back(row);
        self.trim();
        self.touch();
    }

    pub(crate) fn clear(&mut self) {
        self.rows.clear();
        self.seen_reports.clear();
        self.touch();
    }

    // A spawned worker is only an attempt. No user-configured strings
    // enter this ledger until its credential-aware request preflight passes.
    pub(crate) fn dispatch(
        &mut self,
        ticket: Ticket,
        revision: u64,
        tick: u64,
        attempt: u8,
        deadline: u64,
    ) {
        self.push(json!({
            "id":ticket.serial.to_string(), "ticket_revision":ticket.revision.to_string(),
            "connection_revision":revision.to_string(), "actor_kind":actor(ticket.agent),
            "actor_id":ticket.agent.subject(), "profile":"", "model":"",
            "tick":tick, "attempt":attempt, "status":"pending",
            "observation":"", "observation_truncated":false, "system":"",
            "request_prepared":false,
            "response":"", "latency_ms":null,"prompt_tokens":null,"completion_tokens":null,
            "total_tokens":null,"error_kind":null,"source":"model","dialogue_outcome":null,
            "deadline_ms":deadline
        }));
    }

    /// Immutable metadata from the single dispatch (not current editable settings).
    pub(crate) fn dispatch_tuning(&mut self, ticket: Ticket, revision: u64, evidence: &Value) {
        if let Some(row) = self.current(ticket, revision) {
            for field in [
                "thinking_strength",
                "max_output_tokens",
                "timeout_ms",
                "temperature_milli",
                "history_limit",
                "thinking_enabled",
                "reasoning_support",
                "reasoning_budget_applied",
                "learning_fixed",
                "available_action_count",
            ] {
                row[field] = evidence[field].clone();
            }
            self.touch();
        }
    }

    pub(crate) fn prepared(
        &mut self,
        ticket: Ticket,
        revision: u64,
        profile: Option<&str>,
        model: &str,
        system: &str,
        observation: &str,
    ) {
        if let Some(row) = self.current(ticket, revision) {
            // The exact resident peer sentence is authorized for a single
            // provider prompt, not for the diagnostic/raw transcript. Redact
            // before clipping so an incomplete JSON fragment cannot leak it.
            let redacted;
            let observation = if observation.contains("\"latest_peer_speech\"") {
                redacted = serde_json::from_str::<Value>(observation)
                    .ok()
                    .and_then(|mut value| {
                        let context = value.get_mut("dialogue_context")?.as_object_mut()?;
                        context.remove("latest_peer_speech")?;
                        serde_json::to_string(&value).ok()
                    })
                    .unwrap_or_else(|| "[withheld: resident dialogue context]".to_owned());
                redacted.as_str()
            } else {
                observation
            };
            let (observation, truncated) = clip(observation, MAX_OBSERVATION_BYTES);
            row["profile"] = json!(profile.map_or("[withheld]", public_label));
            row["model"] = json!(public_label(model));
            row["system"] = json!(system);
            row["observation"] = json!(observation);
            row["observation_truncated"] = json!(truncated);
            row["request_prepared"] = json!(true);
            self.trim();
            self.touch();
        }
    }

    pub(crate) fn reset_assignments(&mut self) {
        self.cancel(None);
        let mut changed = false;
        for row in &mut self.rows {
            if row["status"] == "queued" {
                row["status"] = json!("outcome_untracked");
                row["error_kind"] = json!("assignment_tracking_reset");
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    pub(crate) fn cancel(&mut self, agent: Option<AgentId>) {
        let mut changed = false;
        for row in &mut self.rows {
            if row["status"] == "pending"
                && agent
                    .is_none_or(|a| row["actor_kind"] == actor(a) && row["actor_id"] == a.subject())
            {
                row["status"] = json!("cancelled");
                row["error_kind"] = json!("assignment_revoked");
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    /// Cancel only the physical tickets and native receipts owned by the
    /// removed alias, not every past row for a reused actor.
    pub(crate) fn cancel_profile_work(&mut self, tickets: &[Ticket], serials: &[u64]) {
        let mut changed = false;
        for row in &mut self.rows {
            let pending = row["status"] == "pending"
                && tickets.iter().any(|ticket| {
                    row["id"].as_str().and_then(|id| id.parse::<u64>().ok()) == Some(ticket.serial)
                        && row["ticket_revision"]
                            .as_str()
                            .and_then(|id| id.parse::<u64>().ok())
                            == Some(ticket.revision)
                        && row["actor_kind"] == actor(ticket.agent)
                        && row["actor_id"] == ticket.agent.subject()
                });
            let queued = row["status"] == "queued"
                && serials.iter().any(|serial| {
                    row["id"].as_str().and_then(|id| id.parse::<u64>().ok()) == Some(*serial)
                });
            if pending || queued {
                row["status"] = json!("cancelled");
                row["error_kind"] = json!("profile_revoked");
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    fn current(&mut self, ticket: Ticket, revision: u64) -> Option<&mut Value> {
        let serial = ticket.serial.to_string();
        let ticket_revision = ticket.revision.to_string();
        let connection_revision = revision.to_string();
        self.rows.iter_mut().find(|r| {
            r["id"].as_str() == Some(serial.as_str())
                && r["ticket_revision"].as_str() == Some(ticket_revision.as_str())
                && r["connection_revision"].as_str() == Some(connection_revision.as_str())
                && r["status"] == "pending"
        })
    }

    /// Only the exact pending provider ticket can attach observation freshness
    /// evidence. This says whether an actual response arrived, not whether
    /// it was a valid decision or an applied action.
    pub(crate) fn response_evidence(
        &mut self,
        ticket: Ticket,
        revision: u64,
        tick: u64,
        received: bool,
    ) {
        if let Some(row) = self.current(ticket, revision) {
            row["evaluated_tick"] = json!(tick);
            row["observation_age_ticks"] =
                json!(row["tick"].as_u64().map(|sent| tick.saturating_sub(sent)));
            row["response_received"] = json!(received);
            self.touch();
        }
    }

    /// Independent speech compliance receipt for the exact pending resident
    /// response. Later native action receipts do not overwrite it.
    pub(crate) fn resident_dialogue_outcome(
        &mut self,
        ticket: Ticket,
        revision: u64,
        outcome: genesis_ai::dialogue_wire::ResidentSpeechStatus,
    ) {
        if matches!(ticket.agent, AgentId::Resident(_)) {
            if let Some(row) = self.current(ticket, revision) {
                row["dialogue_outcome"] = json!(outcome.label());
                self.touch();
            }
        }
    }

    pub(crate) fn complete(
        &mut self,
        ticket: Ticket,
        revision: u64,
        elapsed: u64,
        completion: &Completion,
        status: &str,
        error: Option<&'static str>,
    ) {
        if let Some(row) = self.current(ticket, revision) {
            row["status"] = json!(status);
            row["error_kind"] = json!(error);
            row["latency_ms"] = json!(elapsed);
            row["response"] = json!(if Proposal::parse(&completion.content).is_ok() {
                // Closed whitelist excludes arbitrary strings, URLs, credentials
                // and reasoning markup. Preserve exact valid public content.
                completion.content.as_str()
            } else {
                WITHHELD
            });
            row["prompt_tokens"] = json!(completion.prompt_tokens);
            row["completion_tokens"] = json!(completion.completion_tokens);
            row["total_tokens"] = json!(completion.total_tokens);
            row["reasoning_present"] = json!(completion.reasoning_present);
            self.trim();
            self.touch();
        }
    }

    pub(crate) fn usage_only(
        &mut self,
        ticket: Ticket,
        revision: u64,
        prompt: Option<u32>,
        completion: Option<u32>,
        total: Option<u32>,
    ) {
        if let Some(row) = self.current(ticket, revision) {
            row["prompt_tokens"] = json!(prompt);
            row["completion_tokens"] = json!(completion);
            row["total_tokens"] = json!(total);
            self.touch();
        }
    }

    pub(crate) fn fail(
        &mut self,
        ticket: Ticket,
        revision: u64,
        elapsed: Option<u64>,
        status: &str,
        kind: &'static str,
    ) {
        if let Some(row) = self.current(ticket, revision) {
            row["status"] = json!(status);
            row["error_kind"] = json!(kind);
            row["latency_ms"] = json!(elapsed);
            self.touch();
        }
    }

    pub(crate) fn expire(&mut self, now: u64) {
        let mut changed = false;
        for row in &mut self.rows {
            if row["status"] == "pending" && row["deadline_ms"].as_u64().is_some_and(|v| v <= now) {
                row["status"] = json!("failure");
                row["error_kind"] = json!("timeout");
                changed = true;
            }
        }
        if changed {
            self.touch();
        }
    }

    pub(crate) fn reports(&mut self, reports: Vec<PublicReport>) {
        for report in reports {
            if self.seen_reports.contains(&report) {
                continue;
            }
            self.seen_reports.push_back(report);
            while self.seen_reports.len() > 64 {
                self.seen_reports.pop_front();
            }
            if let Some(id) = report.decision_id {
                let id = json!(id);
                let status = match report.outcome {
                    PublicOutcome::Wait => "accepted",
                    PublicOutcome::Executed => "applied",
                    PublicOutcome::PledgeRecorded => "pledge_recorded",
                    PublicOutcome::CrisisRecorded => "crisis_recorded",
                    PublicOutcome::DisputeRecorded => "dispute_recorded",
                    PublicOutcome::DiplomacyProposed => "diplomacy_proposed",
                    PublicOutcome::Rejected => "rejected",
                    PublicOutcome::Queued => "queued",
                    _ => continue,
                };
                if let Some(row) = self.rows.iter_mut().find(|r| {
                    r["id"] == id && matches!(r["status"].as_str(), Some("queued" | "accepted"))
                }) {
                    if row["status"] != status {
                        row["status"] = json!(status);
                        if report.outcome == PublicOutcome::Rejected {
                            row["error_kind"] = json!("native_rejected");
                        }
                        self.touch();
                    }
                }
                continue;
            }
            let status = match report.outcome {
                PublicOutcome::LocalRules => "local_rules",
                PublicOutcome::Fallback => "fallback",
                PublicOutcome::Paused => "paused",
                _ => continue,
            };
            self.push(json!({
                "id":format!("rules-{}-{}-{}-{}", actor(report.agent),report.agent.subject(),report.tick,self.revision),
                "actor_kind":actor(report.agent),"actor_id":report.agent.subject(),
                "profile":"","model":"","tick":report.tick,"status":status,
                "observation":"","system":"","response":"","latency_ms":null,
                "prompt_tokens":null,"completion_tokens":null,"total_tokens":null,
                "error_kind":report.reason.map(error_kind),"source":"local_rules","dialogue_outcome":null
            }));
        }
    }

    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }

    pub(crate) fn view(&self) -> String {
        // Internal deadline is never part of public transcript; no absolute
        // wall clock, transport, headers, secret, URLs or raw response body.
        let mut rows = self.rows.clone();
        for row in &mut rows {
            row.as_object_mut().unwrap().remove("deadline_ms");
        }
        json!({"revision":self.revision,"rows":rows}).to_string()
    }
}

pub(crate) fn error_kind(error: ScheduleError) -> &'static str {
    match error {
        ScheduleError::InvalidConfig => "invalid_config",
        ScheduleError::UnknownAgent => "unknown_agent",
        ScheduleError::QueueFull => "queue_full",
        ScheduleError::Paused => "paused",
        ScheduleError::UnknownTicket => "unknown_ticket",
        ScheduleError::Stale => "stale",
        ScheduleError::Timeout => "timeout",
        ScheduleError::Budget => "budget",
        ScheduleError::InvalidProposal => "invalid_proposal",
        ScheduleError::ActionUnavailable => "action_unavailable",
        ScheduleError::NoAvailableAction => "no_available_actions",
        ScheduleError::Unauthorized => "unauthorized",
        ScheduleError::WorldQueueFull => "world_queue_full",
        ScheduleError::ProviderFailure => "provider_failure",
        ScheduleError::Exhausted => "exhausted",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ticket(serial: u64) -> Ticket {
        Ticket {
            serial,
            revision: 7,
            agent: AgentId::Resident(serial),
        }
    }

    #[test]
    fn pending_preflight_must_not_capture_configured_label_or_prompt() {
        let mut ledger = Transcript::default();
        let key = "SYNTHETICSECRET";
        ledger.dispatch(ticket(1), 1, 1, 1, 100);
        let raw = ledger.view();
        assert!(!raw.contains(key));
        let view: Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(view["rows"][0]["request_prepared"], false);
    }

    #[test]
    fn profile_reset_ends_tracking_already_queued_action_without_claiming_cancellation() {
        let mut ledger = Transcript::default();
        let t = ticket(2);
        let before = ledger.revision();
        ledger.dispatch(t, 1, 1, 1, 100);
        assert!(ledger.revision() > before);
        ledger.prepared(t, 1, None, "m", "system", "{}");
        ledger.complete(
            t,
            1,
            1,
            &Completion {
                content: r#"{"action":"rest"}"#.into(),
                prompt_tokens: None,
                completion_tokens: None,
                total_tokens: None,
                reasoning_present: false,
            },
            "queued",
            None,
        );
        let revision = ledger.revision();
        ledger.cancel(Some(t.agent));
        assert_eq!(ledger.revision(), revision);
        assert!(ledger.view().contains("queued"));
        ledger.reset_assignments();
        let json: Value = serde_json::from_str(&ledger.view()).unwrap();
        assert_eq!(json["rows"][0]["status"], "outcome_untracked");
        assert_eq!(json["rows"][0]["error_kind"], "assignment_tracking_reset");
        assert_eq!(json["rows"][0]["profile"], "[withheld]");
        assert_eq!(json["revision"], ledger.revision());
        assert!(ledger.revision() > revision);
    }

    #[test]
    fn retention_preserves_exact_pending_ticket_and_enforces_encoded_bound() {
        let mut ledger = Transcript::default();
        let observation = "界".repeat(10_000);
        ledger.dispatch(ticket(1), 1, 1, 1, 100);
        ledger.prepared(ticket(1), 1, Some("p"), "m", "game", &observation);
        for serial in 2..80 {
            let t = ticket(serial);
            ledger.dispatch(t, 1, 1, 1, 100);
            ledger.prepared(t, 1, Some("p"), "m", "game", &observation);
            ledger.complete(
                t,
                1,
                1,
                &Completion {
                    content: r#"{"action":"rest"}"#.into(),
                    prompt_tokens: None,
                    completion_tokens: None,
                    total_tokens: None,
                    reasoning_present: false,
                },
                "queued",
                None,
            );
        }
        let json = ledger.view();
        let rows: Value = serde_json::from_str(&json).unwrap();
        assert!(json.len() <= MAX_SERIALIZED_BYTES);
        assert!(rows["rows"].as_array().unwrap().len() <= MAX_ROWS);
        assert!(rows["rows"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["id"] == "1" && r["status"] == "pending"));
        for row in rows["rows"].as_array().unwrap() {
            assert_eq!(row["observation_truncated"], true);
            assert!(row["observation"].as_str().unwrap().len() <= MAX_OBSERVATION_BYTES);
        }
    }

    #[test]
    fn stale_ticket_and_invalid_public_text_cannot_disclose_canaries() {
        let mut ledger = Transcript::default();
        let t = ticket(11);
        ledger.dispatch(t, 4, 1, 1, 100);
        ledger.prepared(t, 4, Some("p"), "https://PRIVATE_ENDPOINT", "system", "{}");
        ledger.complete(
            t,
            3,
            1,
            &Completion {
                content: r#"{"action":"wait"}"#.into(),
                prompt_tokens: Some(42),
                completion_tokens: None,
                total_tokens: None,
                reasoning_present: false,
            },
            "accepted",
            None,
        );
        assert!(ledger.view().contains("pending"));
        ledger.complete(
            t,
            4,
            1,
            &Completion {
                content: "<think>HIDDEN_THINK_CANARY</think> PRIVATE_KEY_CANARY".into(),
                prompt_tokens: None,
                completion_tokens: None,
                total_tokens: None,
                reasoning_present: false,
            },
            "rejected",
            Some("invalid_proposal"),
        );
        let json = ledger.view();
        assert!(json.contains("withheld"));
        assert!(json.contains("invalid_proposal"));
        for canary in [
            "PRIVATE_ENDPOINT",
            "PRIVATE_KEY_CANARY",
            "HIDDEN_THINK_CANARY",
        ] {
            assert!(!json.contains(canary));
        }
        ledger.clear();
        ledger.complete(
            t,
            4,
            1,
            &Completion {
                content: r#"{"action":"wait"}"#.into(),
                prompt_tokens: Some(42),
                completion_tokens: None,
                total_tokens: None,
                reasoning_present: false,
            },
            "accepted",
            None,
        );
        assert_eq!(
            serde_json::from_str::<Value>(&ledger.view()).unwrap()["rows"],
            json!([])
        );
    }
}

#[cfg(test)]
mod resident_dialogue_tests {
    use super::*;
    #[test]
    fn raw_monitor_never_exposes_exact_peer_speech() {
        let mut transcript = Transcript::default();
        let ticket = Ticket {
            agent: AgentId::Resident(1),
            serial: 11,
            revision: 1,
        };
        transcript.dispatch(ticket, 1, 4, 1, 100);
        let observation = json!({"id":1,"dialogue_context":{"actor":{"id":1},"peer":{"id":2},"latest_peer_speech":{"speaker_kind":"resident","speaker_id":2,"tick":3,"intent":"greet","speech":"PUBLIC_PEER_SENTENCE_CANARY"}}}).to_string();
        transcript.prepared(
            ticket,
            1,
            Some("fixture"),
            "fixture",
            "public prompt",
            &observation,
        );
        let raw = transcript.view();
        assert!(!raw.contains("PUBLIC_PEER_SENTENCE_CANARY"));
        let rows: Value = serde_json::from_str(&raw).unwrap();
        let stored: Value =
            serde_json::from_str(rows["rows"][0]["observation"].as_str().unwrap()).unwrap();
        assert_eq!(stored["dialogue_context"]["peer"]["id"], 2);
        assert!(stored["dialogue_context"]
            .get("latest_peer_speech")
            .is_none());
        assert!(rows["rows"][0]
            .get("dialogue_outcome")
            .is_some_and(Value::is_null));
    }
}
