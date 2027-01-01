//! One bounded Chat Completions request to an explicitly configured profile.
//! Explicit catalog or capacity reads only; no scans, redirects, proxies, tools, raw logs, or plaintext key fallback.
use reqwest::{blocking::Client, header, redirect, Url};
use serde::{Deserialize, Serialize};
use std::{
    fmt,
    hash::BuildHasher,
    io::Read,
    net::SocketAddr,
    sync::LazyLock,
    time::{Duration, Instant},
};
use zeroize::Zeroizing;

mod llama;
mod tailnet;

pub use llama::{ProposalScope, ProviderCompatibility};

const SERVICE: &str = "com.genesismap.providers";
const MAX_ENDPOINT: usize = 384;
const MAX_KEY: usize = 1_024;
const MAX_SYSTEM: usize = 4_096;
const MAX_OBSERVATION: usize = 64 * 1_024;
const MAX_HTTP_RESPONSE: usize = 128 * 1_024;
const MAX_CONTENT: usize = 8 * 1_024;
const MAX_TOKENS: u32 = 512;
// Probe metadata is deliberately bounded separately from model inference.
const MAX_SLOT_ENTRIES: usize = 64;
const MAX_BACKEND_CAPACITY: usize = 4;
const MAX_PROBE_TIME: Duration = Duration::from_secs(5);
static BACKEND_HASHER: LazyLock<std::collections::hash_map::RandomState> =
    LazyLock::new(std::collections::hash_map::RandomState::new);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProviderError {
    InvalidProfile,
    InvalidKey,
    CredentialMissing,
    CredentialUnavailable,
    TailnetUnsupported,
    TailnetRouteUnverified,
    InvalidRequest,
    Timeout,
    Unavailable,
    Redirect,
    HttpStatus(u16),
    InvalidResponse,
    ResponseTruncated,
    OutputBudgetExceeded {
        prompt_tokens: Option<u32>,
        completion_tokens: u32,
        total_tokens: Option<u32>,
    },
    ResponseTooLarge,
}

impl ProviderError {
    /// Stable, intentionally non-sensitive scheduler/logging classification.
    pub const fn kind(self) -> &'static str {
        match self {
            Self::InvalidProfile => "invalid_profile",
            Self::InvalidKey => "invalid_key",
            Self::CredentialMissing => "credential_missing",
            Self::CredentialUnavailable => "credential_unavailable",
            Self::TailnetUnsupported => "tailnet_unsupported",
            Self::TailnetRouteUnverified => "tailnet_route_unverified",
            Self::InvalidRequest => "invalid_request",
            Self::Timeout => "timeout",
            Self::Unavailable => "unavailable",
            Self::Redirect => "redirect",
            Self::HttpStatus(_) => "http_status",
            Self::InvalidResponse => "invalid_response",
            Self::ResponseTruncated => "response_truncated",
            Self::OutputBudgetExceeded { .. } => "output_budget_exceeded",
            Self::ResponseTooLarge => "response_too_large",
        }
    }
}

impl fmt::Display for ProviderError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidProfile => f.write_str("Invalid provider configuration"),
            Self::InvalidKey => f.write_str("Invalid provider key"),
            Self::CredentialMissing => f.write_str("Provider key not found in system credentials"),
            Self::CredentialUnavailable => f.write_str("System credentials unavailable or locked"),
            Self::TailnetUnsupported => {
                f.write_str("Verified Tailnet HTTP is unavailable on this platform")
            }
            Self::TailnetRouteUnverified => f.write_str("No verified active Tailscale route"),
            Self::InvalidRequest => f.write_str("Request exceeds limits or is invalid"),
            Self::Timeout => f.write_str("Provider request timed out"),
            Self::Unavailable => f.write_str("Provider unavailable"),
            Self::Redirect => f.write_str("Provider redirects are not allowed"),
            Self::HttpStatus(code) => write!(f, "Provider returned HTTP {code}"),
            Self::InvalidResponse => f.write_str("Invalid provider response"),
            Self::ResponseTruncated => f.write_str("Provider response ended at the token limit"),
            Self::OutputBudgetExceeded { .. } => {
                f.write_str("Provider reported exceeding the requested output budget")
            }
            Self::ResponseTooLarge => f.write_str("Provider response exceeds limits"),
        }
    }
}
impl std::error::Error for ProviderError {}

/// Validated connection metadata. Deliberately contains no key and does not
/// implement Debug to avoid exposing endpoint details on mistakes.
#[derive(Clone)]
pub struct Profile {
    alias: String,
    endpoint: Url,
    model: String,
    use_api_key: bool,
    timeout_ms: u64,
    tailnet: Option<tailnet::Target>,
    compatibility: ProviderCompatibility,
}

impl Profile {
    pub fn new(
        alias: &str,
        endpoint: &str,
        model: &str,
        use_api_key: bool,
        timeout_ms: u64,
    ) -> Result<Self, ProviderError> {
        Self::new_with_tailscale_http(alias, endpoint, model, use_api_key, timeout_ms, false)
    }

    /// Explicitly authorize a keyless HTTP connection to the single canonical
    /// Tailnet endpoint. Parsing is pure; check the OS route separately.
    pub fn new_with_tailscale_http(
        alias: &str,
        endpoint: &str,
        model: &str,
        use_api_key: bool,
        timeout_ms: u64,
        allow_tailscale_http: bool,
    ) -> Result<Self, ProviderError> {
        use ProviderError::InvalidProfile;
        if alias.is_empty()
            || alias.len() > 48
            || !alias
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
            || endpoint.is_empty()
            || endpoint.len() > MAX_ENDPOINT
            || endpoint
                .bytes()
                .any(|b| b.is_ascii_control() || b.is_ascii_whitespace() || b == b'\\')
            || model.trim().is_empty()
            || model.len() > 160
            || model.chars().any(char::is_control)
            || !(100..=60_000).contains(&timeout_ms)
        {
            return Err(InvalidProfile);
        }
        // Parse once and reuse this exact canonical Url in the HTTP request.
        let raw_endpoint = endpoint;
        let endpoint = Url::parse(raw_endpoint).map_err(|_| InvalidProfile)?;
        let authority = raw_endpoint
            .split_once("://")
            .map(|(_, rest)| rest.split('/').next().unwrap_or_default())
            .ok_or(InvalidProfile)?;
        if authority.contains('@')
            || !endpoint.username().is_empty()
            || endpoint.password().is_some()
            || endpoint.host_str().is_none()
            || endpoint.query().is_some()
            || endpoint.fragment().is_some()
            || !endpoint.path().ends_with("/chat/completions")
        {
            return Err(InvalidProfile);
        }
        let host = endpoint.host_str().ok_or(InvalidProfile)?;
        let loopback = host == "localhost"
            || host
                .trim_matches(['[', ']'])
                .parse::<std::net::IpAddr>()
                .is_ok_and(|addr| addr.is_loopback());
        let tailnet = if allow_tailscale_http {
            if use_api_key {
                return Err(InvalidProfile);
            }
            Some(tailnet::Target::parse(raw_endpoint, &endpoint).ok_or(InvalidProfile)?)
        } else {
            match endpoint.scheme() {
                "https" if use_api_key || loopback => {}
                "http" if loopback => {}
                _ => return Err(InvalidProfile),
            }
            None
        };
        Ok(Self {
            alias: alias.to_string(),
            endpoint,
            model: model.to_string(),
            use_api_key,
            timeout_ms,
            tailnet,
            compatibility: ProviderCompatibility::Standard,
        })
    }

    pub fn alias(&self) -> &str {
        &self.alias
    }
    pub fn endpoint(&self) -> &str {
        self.endpoint.as_str()
    }
    pub fn model(&self) -> &str {
        &self.model
    }
    pub fn uses_api_key(&self) -> bool {
        self.use_api_key
    }
    /// Authorize a per-request format, without changing the endpoint or transport.
    pub fn with_compatibility(mut self, compatibility: ProviderCompatibility) -> Self {
        self.compatibility = compatibility;
        self
    }

    pub fn compatibility(&self) -> ProviderCompatibility {
        self.compatibility
    }

    pub fn uses_tailscale_http(&self) -> bool {
        self.tailnet.is_some()
    }

    /// Validate the current route without a connect, DNS, or access to a key.
    /// A later request repeats this check; a successful observation is not a lease.
    pub fn verify_tailscale_route(&self) -> Result<(), ProviderError> {
        self.tailnet.map_or(Ok(()), tailnet::verify)
    }

    /// Unlimited means the user explicitly asserts ownership of a keyless
    /// self-hosted llama.cpp endpoint. Never infer that assertion from its URL
    /// or protocol alone. This only checks eligibility, not server ownership.
    pub fn verify_unlimited_local_llama(&self) -> Result<(), ProviderError> {
        if self.compatibility != ProviderCompatibility::LlamaCpp || self.use_api_key {
            return Err(ProviderError::InvalidProfile);
        }
        if self.uses_tailscale_http() {
            return self.verify_tailscale_route();
        }
        let host = self
            .endpoint
            .host_str()
            .ok_or(ProviderError::InvalidProfile)?;
        if host == "localhost"
            || host
                .trim_matches(['[', ']'])
                .parse::<std::net::IpAddr>()
                .is_ok_and(|ip| ip.is_loopback())
        {
            Ok(())
        } else {
            Err(ProviderError::InvalidProfile)
        }
    }

    /// Process-private capacity key, unrelated to the credential slot. Profiles
    /// on the same normalized origin share a conservative worker reservation.
    /// The key is only for in-process comparison, never persistence or display.
    pub fn backend_key(&self) -> String {
        let host = self.endpoint.host_str().expect("validated profile host");
        let loopback = host == "localhost"
            || host
                .trim_matches(['[', ']'])
                .parse::<std::net::IpAddr>()
                .is_ok_and(|ip| ip.is_loopback());
        let canonical = if loopback { "loopback" } else { host };
        let digest = BACKEND_HASHER.hash_one((
            self.endpoint.scheme(),
            loopback,
            canonical,
            self.endpoint.port_or_known_default(),
        ));
        format!("backend:{digest:016x}")
    }

    pub fn timeout_ms(&self) -> u64 {
        self.timeout_ms
    }

    fn key_slot(&self) -> String {
        // Changing targets with the same readable alias cannot reuse a secret.
        format!("{}:{}", self.alias, self.endpoint)
    }
}

/// No raw response envelope or headers are exposed. Content is an untrusted
/// proposal, not a system command, and must be validated by the scheduler.
pub struct Completion {
    pub content: String,
    pub prompt_tokens: Option<u32>,
    pub completion_tokens: Option<u32>,
    pub total_tokens: Option<u32>,
    /// Non-empty, separately returned provider reasoning was detected; never retained.
    pub reasoning_present: bool,
}

fn valid_key(key: &str) -> bool {
    !key.is_empty() && key.len() <= MAX_KEY && key.bytes().all(|b| b.is_ascii_graphic())
}

#[cfg(any(target_os = "linux", target_os = "macos", target_os = "windows"))]
mod credentials {
    use super::*;

    fn entry(profile: &Profile) -> Result<keyring::Entry, ProviderError> {
        if !profile.uses_api_key() {
            return Err(ProviderError::InvalidProfile);
        }
        keyring::Entry::new(SERVICE, &profile.key_slot())
            .map_err(|_| ProviderError::CredentialUnavailable)
    }

    pub fn put(profile: &Profile, key: &str) -> Result<(), ProviderError> {
        if !valid_key(key) {
            return Err(ProviderError::InvalidKey);
        }
        entry(profile)?
            .set_password(key)
            .map_err(|_| ProviderError::CredentialUnavailable)
    }

    pub fn get(profile: &Profile) -> Result<Zeroizing<String>, ProviderError> {
        let secret = entry(profile)?.get_password().map_err(|err| match err {
            keyring::Error::NoEntry => ProviderError::CredentialMissing,
            _ => ProviderError::CredentialUnavailable,
        })?;
        let secret = Zeroizing::new(secret);
        if !valid_key(&secret) {
            return Err(ProviderError::InvalidKey);
        }
        Ok(secret)
    }

    pub fn remove(profile: &Profile) -> Result<(), ProviderError> {
        match entry(profile)?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(_) => Err(ProviderError::CredentialUnavailable),
        }
    }
}

#[cfg(not(any(target_os = "linux", target_os = "macos", target_os = "windows")))]
mod credentials {
    use super::*;
    pub fn put(_: &Profile, _: &str) -> Result<(), ProviderError> {
        Err(ProviderError::CredentialUnavailable)
    }
    pub fn get(_: &Profile) -> Result<Zeroizing<String>, ProviderError> {
        Err(ProviderError::CredentialUnavailable)
    }
    pub fn remove(_: &Profile) -> Result<(), ProviderError> {
        Err(ProviderError::CredentialUnavailable)
    }
}

pub fn store_api_key(profile: &Profile, key: &str) -> Result<(), ProviderError> {
    credentials::put(profile, key)
}

pub fn has_api_key(profile: &Profile) -> Result<bool, ProviderError> {
    match credentials::get(profile) {
        Ok(_) => Ok(true),
        Err(ProviderError::CredentialMissing) => Ok(false),
        Err(err) => Err(err),
    }
}

pub fn delete_api_key(profile: &Profile) -> Result<(), ProviderError> {
    credentials::remove(profile)
}

/// Run on a provider worker, not the simulation/desktop UI thread. Read the
/// native credential only when a request actually runs. Never expose it.
pub fn complete(
    profile: &Profile,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope(
        profile,
        None,
        system_prompt,
        observation_json,
        max_output_tokens,
        None,
    )
}

/// A request made by a native scheduler for an authoritative agent scope.
/// Standard profiles still send exactly the legacy Chat Completions body.
pub fn complete_for_scope(
    profile: &Profile,
    scope: ProposalScope,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope(
        profile,
        Some(scope),
        system_prompt,
        observation_json,
        max_output_tokens,
        None,
    )
}

/// Use this for scheduler work; time spent waiting for the worker or the
/// native credential/route lookup cannot extend the network attempt.
pub fn complete_for_scope_before(
    profile: &Profile,
    scope: ProposalScope,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    deadline: Instant,
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope(
        profile,
        Some(scope),
        system_prompt,
        observation_json,
        max_output_tokens,
        Some(deadline),
    )
}

/// Only credential-validated public request material. This callback is
/// invoked before attempting transport, not proof that a server received it.
/// A label containing the exact credential is withheld, without changing
/// the request or exposing the secret to the observer.
pub struct PreparedRequest<'a> {
    pub profile: Option<&'a str>,
    pub model: &'a str,
    pub system: &'a str,
    pub observation: &'a str,
}

pub fn complete_for_scope_before_observed(
    profile: &Profile,
    scope: ProposalScope,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    deadline: Instant,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope_observed(
        profile,
        Some(scope),
        system_prompt,
        observation_json,
        max_output_tokens,
        Some(deadline),
        observe,
    )
}

/// Native dispatch options; caller must explicitly verify thinking capability
/// before requesting it. A missing mask retains the static scope grammar.
#[derive(Clone, Debug)]
pub struct RequestTuning {
    pub temperature: f64,
    pub enable_thinking: bool,
    pub reasoning_budget: Option<u32>,
    pub available_proposals: Option<Vec<serde_json::Value>>,
}

impl RequestTuning {
    fn validate(&self, max_tokens: u32) -> Result<(), ProviderError> {
        if !(0.0..=0.7).contains(&self.temperature)
            || !(64..=MAX_TOKENS).contains(&max_tokens)
            || self.reasoning_budget.is_some_and(|budget| {
                !self.enable_thinking || budget == 0 || budget > max_tokens.saturating_sub(128)
            })
            || self
                .available_proposals
                .as_ref()
                .is_some_and(|mask| mask.len() > 64)
        {
            return Err(ProviderError::InvalidRequest);
        }
        Ok(())
    }
}

#[allow(clippy::too_many_arguments)]
pub fn complete_for_scope_before_observed_tuned(
    profile: &Profile,
    scope: ProposalScope,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    deadline: Instant,
    tuning: &RequestTuning,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope_observed_tuned(
        profile,
        Some(scope),
        system_prompt,
        observation_json,
        max_output_tokens,
        Some(deadline),
        Some(tuning),
        observe,
    )
}

fn attempt_deadline(profile: &Profile, requested: Option<Instant>) -> Instant {
    let limit = Instant::now() + Duration::from_millis(profile.timeout_ms);
    requested.map_or(limit, |deadline| deadline.min(limit))
}

fn remaining(deadline: Instant) -> Result<Duration, ProviderError> {
    let time_left = deadline.saturating_duration_since(Instant::now());
    if time_left.is_zero() {
        Err(ProviderError::Timeout)
    } else {
        Ok(time_left)
    }
}

fn complete_with_optional_scope(
    profile: &Profile,
    scope: Option<ProposalScope>,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    requested: Option<Instant>,
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope_observed(
        profile,
        scope,
        system_prompt,
        observation_json,
        max_output_tokens,
        requested,
        |_| {},
    )
}

fn complete_with_optional_scope_observed(
    profile: &Profile,
    scope: Option<ProposalScope>,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    requested: Option<Instant>,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    complete_with_optional_scope_observed_tuned(
        profile,
        scope,
        system_prompt,
        observation_json,
        max_output_tokens,
        requested,
        None,
        observe,
    )
}

#[allow(clippy::too_many_arguments)]
fn complete_with_optional_scope_observed_tuned(
    profile: &Profile,
    scope: Option<ProposalScope>,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    requested: Option<Instant>,
    tuning: Option<&RequestTuning>,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    let deadline = if tuning.is_some() {
        // The host scheduler validates and publishes its own absolute deadline.
        // Preserve it, capped at the approved 45s maximum, rather than secretly
        // shortening Deep/Balanced through the legacy profile timeout.
        let cap = Instant::now() + Duration::from_secs(45);
        requested.map_or(cap, |deadline| deadline.min(cap))
    } else {
        attempt_deadline(profile, requested)
    };
    remaining(deadline)?;
    if let Some(tuning) = tuning {
        tuning.validate(max_output_tokens)?;
        if scope == Some(ProposalScope::Meeting)
            && !ProposalScope::Meeting
                .response_format_narrowed(tuning.available_proposals.as_deref())
                .has_meeting_choice()
        {
            return Err(ProviderError::InvalidRequest);
        }
    }
    if profile.compatibility() == ProviderCompatibility::LlamaCpp && scope.is_none() {
        return Err(ProviderError::InvalidRequest);
    }
    let key = if profile.uses_api_key() {
        Some(credentials::get(profile)?)
    } else {
        None
    };
    complete_inner_observed_tuned(
        profile,
        system_prompt,
        observation_json,
        max_output_tokens,
        key.as_ref().map(|k| k.as_str()),
        scope,
        deadline,
        tuning,
        observe,
    )
}

#[derive(Serialize)]
struct ChatRequest<'a> {
    model: &'a str,
    messages: [Message<'a>; 2],
    max_tokens: u32,
    stream: bool,
    n: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    chat_template_kwargs: Option<llama::ChatTemplateKwargs>,
    #[serde(skip_serializing_if = "Option::is_none")]
    response_format: Option<llama::ResponseFormat>,
    #[serde(skip_serializing_if = "Option::is_none")]
    temperature: Option<serde_json::Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    reasoning_budget_tokens: Option<u32>,
}
#[derive(Serialize)]
struct Message<'a> {
    role: &'static str,
    content: &'a str,
}
#[derive(Deserialize)]
struct ChatResponse {
    choices: Vec<Choice>,
    usage: Option<Usage>,
}
#[derive(Deserialize)]
struct Choice {
    message: Content,
    finish_reason: Option<String>,
}
#[derive(Deserialize)]
struct Content {
    role: Option<String>,
    content: Option<String>,
    tool_calls: Option<serde_json::Value>,
    function_call: Option<serde_json::Value>,
    #[serde(default, deserialize_with = "reasoning_presence")]
    reasoning_content: bool,
    #[serde(default, deserialize_with = "reasoning_presence")]
    reasoning: bool,
}
/// Consume separate reasoning as a borrowed/string visitor, never retaining
/// its contents. Unknown non-string variants remain backward compatible.
fn reasoning_presence<'de, D: serde::Deserializer<'de>>(d: D) -> Result<bool, D::Error> {
    struct Presence;
    impl<'de> serde::de::Visitor<'de> for Presence {
        type Value = bool;
        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("a reasoning field")
        }
        fn visit_str<E: serde::de::Error>(self, value: &str) -> Result<bool, E> {
            Ok(!value.trim().is_empty())
        }
        fn visit_unit<E: serde::de::Error>(self) -> Result<bool, E> {
            Ok(false)
        }
        fn visit_bool<E: serde::de::Error>(self, _: bool) -> Result<bool, E> {
            Ok(false)
        }
        fn visit_i64<E: serde::de::Error>(self, _: i64) -> Result<bool, E> {
            Ok(false)
        }
        fn visit_u64<E: serde::de::Error>(self, _: u64) -> Result<bool, E> {
            Ok(false)
        }
        fn visit_f64<E: serde::de::Error>(self, _: f64) -> Result<bool, E> {
            Ok(false)
        }
        fn visit_seq<A: serde::de::SeqAccess<'de>>(self, mut seq: A) -> Result<bool, A::Error> {
            while seq.next_element::<serde::de::IgnoredAny>()?.is_some() {}
            Ok(false)
        }
        fn visit_map<A: serde::de::MapAccess<'de>>(self, mut map: A) -> Result<bool, A::Error> {
            while map
                .next_entry::<serde::de::IgnoredAny, serde::de::IgnoredAny>()?
                .is_some()
            {}
            Ok(false)
        }
    }
    d.deserialize_any(Presence)
}
#[derive(Deserialize)]
struct Usage {
    prompt_tokens: Option<u32>,
    completion_tokens: Option<u32>,
    total_tokens: Option<u32>,
}

#[cfg(test)]
fn complete_inner(
    profile: &Profile,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    secret: Option<&str>,
    scope: Option<ProposalScope>,
    deadline: Instant,
) -> Result<Completion, ProviderError> {
    complete_inner_observed(
        profile,
        system_prompt,
        observation_json,
        max_output_tokens,
        secret,
        scope,
        deadline,
        |_| {},
    )
}

#[cfg(test)]
#[allow(clippy::too_many_arguments)]
fn complete_inner_observed(
    profile: &Profile,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    secret: Option<&str>,
    scope: Option<ProposalScope>,
    deadline: Instant,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    complete_inner_observed_tuned(
        profile,
        system_prompt,
        observation_json,
        max_output_tokens,
        secret,
        scope,
        deadline,
        None,
        observe,
    )
}

#[allow(clippy::too_many_arguments)]
fn complete_inner_observed_tuned(
    profile: &Profile,
    system_prompt: &str,
    observation_json: &str,
    max_output_tokens: u32,
    secret: Option<&str>,
    scope: Option<ProposalScope>,
    deadline: Instant,
    tuning: Option<&RequestTuning>,
    observe: impl FnOnce(PreparedRequest<'_>),
) -> Result<Completion, ProviderError> {
    use ProviderError as E;
    remaining(deadline)?;
    if system_prompt.trim().is_empty()
        || system_prompt.len() > MAX_SYSTEM
        || observation_json.len() > MAX_OBSERVATION
        || !observation_json.trim_start().starts_with('{')
        || !(1..=MAX_TOKENS).contains(&max_output_tokens)
        || serde_json::from_str::<serde::de::IgnoredAny>(observation_json).is_err()
    {
        return Err(E::InvalidRequest);
    }
    if secret.is_some_and(|key| {
        system_prompt.contains(key)
            || observation_json.contains(key)
            || profile.model().contains(key)
            || profile.endpoint().contains(key)
    }) {
        return Err(E::InvalidRequest);
    }
    if profile.uses_tailscale_http() && secret.is_some() {
        return Err(E::InvalidProfile);
    }
    let llama_scope = match profile.compatibility() {
        ProviderCompatibility::Standard => None,
        ProviderCompatibility::LlamaCpp => Some(scope.ok_or(E::InvalidRequest)?),
    };
    let chat = ChatRequest {
        model: &profile.model,
        messages: [
            Message {
                role: "system",
                content: system_prompt,
            },
            Message {
                role: "user",
                content: observation_json,
            },
        ],
        max_tokens: max_output_tokens,
        stream: false,
        n: 1,
        chat_template_kwargs: llama_scope
            .map(|_| llama::ChatTemplateKwargs::new(tuning.is_some_and(|t| t.enable_thinking))),
        response_format: llama_scope.map(|scope| {
            scope.response_format_narrowed(tuning.and_then(|t| t.available_proposals.as_deref()))
        }),
        temperature: tuning
            .map(|t| serde_json::json!(t.temperature))
            .or_else(|| llama_scope.map(|_| serde_json::json!(0))),
        reasoning_budget_tokens: llama_scope.and_then(|_| tuning.and_then(|t| t.reasoning_budget)),
    };
    observe(PreparedRequest {
        profile: (!secret.is_some_and(|key| profile.alias().contains(key)))
            .then_some(profile.alias()),
        model: profile.model(),
        system: system_prompt,
        observation: observation_json,
    });
    let body = if let Some(target) = profile.tailnet {
        let payload = serde_json::to_vec(&chat).map_err(|_| E::InvalidRequest)?;
        remaining(deadline)?;
        tailnet::request(target, payload, deadline)?
    } else {
        standard_request(profile, &chat, secret, deadline)?
    };
    let completed = decode_response(body, secret)?;
    remaining(deadline)?;
    if tuning.is_some() {
        if let Some(completion_tokens) = completed
            .completion_tokens
            .filter(|count| *count > max_output_tokens)
        {
            return Err(E::OutputBudgetExceeded {
                prompt_tokens: completed.prompt_tokens,
                completion_tokens,
                total_tokens: completed.total_tokens,
            });
        }
    }
    Ok(completed)
}

/// Expand a user-entered service base without choosing a host or transport.
/// Profile validation still decides whether any request is allowed.
pub fn wizard_chat_endpoint(base: &str) -> Result<String, ProviderError> {
    use ProviderError::InvalidProfile;
    let base = base.trim();
    if base.len() > MAX_ENDPOINT
        || base.bytes().any(|b| {
            b.is_ascii_whitespace()
                || b.is_ascii_control()
                || matches!(b, b'\\' | b'%' | b'?' | b'#' | b'@')
        })
    {
        return Err(InvalidProfile);
    }
    if !base.contains("://") && base.contains(':') && !base.contains('/') {
        let result = format!("http://{base}/v1/chat/completions");
        let parsed = Url::parse(&result).map_err(|_| InvalidProfile)?;
        return tailnet::Target::parse(&result, &parsed)
            .map(|_| result)
            .ok_or(InvalidProfile);
    }
    let (scheme, rest) = base.split_once("://").ok_or(InvalidProfile)?;
    if !matches!(scheme, "http" | "https") || rest.is_empty() {
        return Err(InvalidProfile);
    }
    let parsed = Url::parse(base).map_err(|_| InvalidProfile)?;
    if parsed.host_str().is_none() || rest.split('/').any(|p| matches!(p, "." | "..")) {
        return Err(InvalidProfile);
    }
    let base = base.trim_end_matches('/');
    let result = if base.ends_with("/chat/completions") {
        base.to_string()
    } else if base.contains("/chat/completions/") {
        return Err(InvalidProfile);
    } else if base.ends_with("/v1") {
        format!("{base}/chat/completions")
    } else {
        format!("{base}/v1/chat/completions")
    };
    if result.len() > MAX_ENDPOINT {
        return Err(InvalidProfile);
    }
    Ok(result)
}

/// Single explicit GET of the known profile's OpenAI model catalog.
/// A successful result does not prove inference works. No observations sent.
pub fn discover_models(
    profile: &Profile,
    entered_key: Option<&str>,
) -> Result<Vec<String>, ProviderError> {
    use ProviderError as E;
    let deadline = attempt_deadline(profile, None);
    if entered_key.is_some_and(|key| !profile.uses_api_key() || !valid_key(key)) {
        return Err(E::InvalidKey);
    }
    let stored = if profile.uses_api_key() && entered_key.is_none() {
        Some(credentials::get(profile)?)
    } else {
        None
    };
    let key = entered_key.or(stored.as_deref().map(String::as_str));
    if key.is_some_and(|k| profile.endpoint().contains(k)) {
        return Err(E::InvalidRequest);
    }
    let body = if let Some(target) = profile.tailnet {
        if key.is_some() {
            return Err(E::InvalidProfile);
        }
        tailnet::request_models(target, deadline)?
    } else {
        let mut url = profile.endpoint.clone();
        let prefix = url
            .path()
            .strip_suffix("/chat/completions")
            .ok_or(E::InvalidProfile)?;
        let path = format!("{prefix}/models");
        url.set_path(&path);
        standard_exchange(profile, url, None, key, deadline)?
    };
    remaining(deadline)?;
    decode_model_catalog(body, key)
}
/// Explicit, read-only capacity observation of the usual llama.cpp /slots
/// endpoint. Only compatible, keyless, validated local/Tailnet profiles with
/// the canonical chat route are eligible. A keyed remote endpoint does not
/// grant access to server administration paths. No credentials, observations,
/// inference, auto-probes, or slot payload contents escape this API.
/// Caller must already hold authorization and use a worker, not the UI.
pub fn probe_slots(profile: &Profile) -> Result<usize, ProviderError> {
    use ProviderError as E;
    if profile.compatibility() != ProviderCompatibility::LlamaCpp
        || profile.uses_api_key()
        || profile.endpoint.path() != "/v1/chat/completions"
    {
        return Err(E::InvalidProfile);
    }
    let deadline = Instant::now() + Duration::from_millis(profile.timeout_ms).min(MAX_PROBE_TIME);
    // The Tailnet transport re-verifies route and binds the exact socket for
    // this operation; unsupported platforms fail closed. For standard HTTP(S)
    // accept only literal loopbacks or the pinned localhost name.
    let body = if let Some(target) = profile.tailnet {
        tailnet::request_slots(target, deadline)?
    } else {
        let host = profile.endpoint.host_str().ok_or(E::InvalidProfile)?;
        if host != "localhost"
            && !host
                .trim_matches(['[', ']'])
                .parse::<std::net::IpAddr>()
                .is_ok_and(|ip| ip.is_loopback())
        {
            return Err(E::InvalidProfile);
        }
        let mut url = profile.endpoint.clone();
        url.set_path("/slots");
        standard_exchange(profile, url, None, None, deadline)?
    };
    remaining(deadline)?;
    let count = decode_slot_count(body)?;
    remaining(deadline)?;
    Ok(count)
}

fn decode_slot_count(body: Vec<u8>) -> Result<usize, ProviderError> {
    use ProviderError as E;
    #[derive(Deserialize)]
    struct Slot {
        id: u32,
        #[serde(rename = "is_processing")]
        _is_processing: bool,
    }
    let body = Zeroizing::new(body);
    if body.len() > MAX_HTTP_RESPONSE {
        return Err(E::ResponseTooLarge);
    }
    // An id must be unique and the busy flag must be typed. This is total
    // advertised capacity, not a claim about idle slots or other clients.
    let slots: Vec<Slot> = serde_json::from_slice(&body).map_err(|_| E::InvalidResponse)?;
    if slots.is_empty() || slots.len() > MAX_SLOT_ENTRIES {
        return Err(E::InvalidResponse);
    }
    let ids: std::collections::BTreeSet<_> = slots.iter().map(|slot| slot.id).collect();
    if ids.len() != slots.len() {
        return Err(E::InvalidResponse);
    }
    Ok(slots.len().min(MAX_BACKEND_CAPACITY))
}

fn decode_model_catalog(body: Vec<u8>, secret: Option<&str>) -> Result<Vec<String>, ProviderError> {
    use ProviderError as E;
    #[derive(Deserialize)]
    struct Catalog {
        data: Vec<Model>,
    }
    #[derive(Deserialize)]
    struct Model {
        id: String,
    }
    let body = Zeroizing::new(body);
    let catalog: Catalog = serde_json::from_slice(&body).map_err(|_| E::InvalidResponse)?;
    if catalog.data.is_empty() || catalog.data.len() > 128 {
        return Err(E::InvalidResponse);
    }
    let mut models = Vec::new();
    for p in catalog.data {
        if p.id.trim().is_empty()
            || p.id.len() > 160
            || p.id.chars().any(char::is_control)
            || secret.is_some_and(|k| p.id.contains(k))
        {
            return Err(E::InvalidResponse);
        }
        if !models.contains(&p.id) {
            models.push(p.id);
        }
    }
    Ok(models)
}

fn standard_request(
    profile: &Profile,
    chat: &ChatRequest<'_>,
    secret: Option<&str>,
    deadline: Instant,
) -> Result<Vec<u8>, ProviderError> {
    standard_exchange(
        profile,
        profile.endpoint.clone(),
        Some(chat),
        secret,
        deadline,
    )
}

fn standard_exchange(
    profile: &Profile,
    url: Url,
    chat: Option<&ChatRequest<'_>>,
    secret: Option<&str>,
    deadline: Instant,
) -> Result<Vec<u8>, ProviderError> {
    use ProviderError as E;
    let timeout = remaining(deadline)?;
    let mut builder = Client::builder()
        .use_rustls_tls()
        .timeout(timeout)
        .connect_timeout(timeout.min(Duration::from_secs(5)))
        .redirect(redirect::Policy::none())
        .retry(reqwest::retry::never())
        .no_proxy()
        .http1_only();
    if profile.endpoint.host_str() == Some("localhost") {
        // A modified system DNS/hosts file cannot send plaintext to a remote
        // server under the localhost name. Use the literal IPv6 address if needed.
        builder = builder.resolve("localhost", SocketAddr::from(([127, 0, 0, 1], 0)));
    }
    let client = builder.build().map_err(|_| E::Unavailable)?;
    let mut request = match chat {
        Some(chat) => client.post(url).json(chat),
        None => client.get(url).header(header::ACCEPT, "application/json"),
    };
    if let Some(secret) = secret {
        let bearer = Zeroizing::new(format!("Bearer {secret}"));
        let mut auth = header::HeaderValue::from_str(&bearer).map_err(|_| E::InvalidKey)?;
        auth.set_sensitive(true);
        request = request.header(header::AUTHORIZATION, auth);
    }
    let response = request
        .timeout(remaining(deadline)?)
        .send()
        .map_err(|err| {
            if err.is_timeout() {
                E::Timeout
            } else {
                E::Unavailable
            }
        })?;
    if response.status().is_redirection() {
        return Err(E::Redirect);
    }
    if !response.status().is_success() {
        return Err(E::HttpStatus(response.status().as_u16()));
    }
    if response
        .content_length()
        .is_some_and(|n| n > MAX_HTTP_RESPONSE as u64)
    {
        return Err(E::ResponseTooLarge);
    }
    let mut body = Vec::new();
    response
        .take((MAX_HTTP_RESPONSE + 1) as u64)
        .read_to_end(&mut body)
        .map_err(|err| {
            if matches!(
                err.kind(),
                std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
            ) || err
                .get_ref()
                .and_then(|e| e.downcast_ref::<reqwest::Error>())
                .is_some_and(|e| e.is_timeout())
            {
                E::Timeout
            } else {
                E::Unavailable
            }
        })?;
    if body.len() > MAX_HTTP_RESPONSE {
        return Err(E::ResponseTooLarge);
    }
    Ok(body)
}

fn decode_response(body: Vec<u8>, secret: Option<&str>) -> Result<Completion, ProviderError> {
    use ProviderError as E;
    let body = Zeroizing::new(body);
    let mut output: ChatResponse = serde_json::from_slice(&body).map_err(|_| E::InvalidResponse)?;
    if output.choices.len() != 1 {
        return Err(E::InvalidResponse);
    }
    let choice = output.choices.pop().ok_or(E::InvalidResponse)?;
    if choice.finish_reason.as_deref() == Some("length") {
        return Err(E::ResponseTruncated);
    }
    if choice
        .finish_reason
        .as_deref()
        .is_some_and(|reason| reason != "stop")
        || choice
            .message
            .role
            .as_deref()
            .is_some_and(|role| role != "assistant")
        || choice.message.tool_calls.is_some()
        || choice.message.function_call.is_some()
    {
        return Err(E::InvalidResponse);
    }
    let reasoning_present = choice.message.reasoning_content || choice.message.reasoning;
    let content = choice.message.content.ok_or(E::InvalidResponse)?;
    if content.trim().is_empty() || content.len() > MAX_CONTENT {
        return Err(E::InvalidResponse);
    }
    // An endpoint is not allowed to feed an echoed credential back into any
    // game-layer proposal. Check after JSON escape normalization, too.
    if secret.is_some_and(|key| content.contains(key)) {
        return Err(E::InvalidResponse);
    }
    let usage = output.usage.as_ref();
    Ok(Completion {
        content,
        prompt_tokens: usage.and_then(|u| u.prompt_tokens),
        completion_tokens: usage.and_then(|u| u.completion_tokens),
        total_tokens: usage.and_then(|u| u.total_tokens),
        reasoning_present,
    })
}

#[cfg(test)]
mod tests;
