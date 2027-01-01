//! Validated non-secret thinking preferences. The scheduler remains authoritative.
use genesis_ai::{AgentId, ThinkingMode, ThinkingPreset, ThinkingStrength};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Presets {
    pub fast: ThinkingPreset,
    pub balanced: ThinkingPreset,
    pub deep: ThinkingPreset,
}
impl Default for Presets {
    fn default() -> Self {
        Self {
            fast: ThinkingStrength::Fast.preset(),
            balanced: ThinkingStrength::Balanced.preset(),
            deep: ThinkingStrength::Deep.preset(),
        }
    }
}
impl Presets {
    pub fn entries(&self) -> [(ThinkingStrength, ThinkingPreset); 3] {
        [
            (ThinkingStrength::Fast, self.fast),
            (ThinkingStrength::Balanced, self.balanced),
            (ThinkingStrength::Deep, self.deep),
        ]
    }
}
#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum ActorKind {
    Tribe,
    Resident,
}
#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct AgentOverride {
    kind: ActorKind,
    id: u64,
    pub mode: ThinkingMode,
}
impl AgentOverride {
    pub fn actor(self) -> AgentId {
        match self.kind {
            ActorKind::Tribe => AgentId::Tribe(self.id),
            ActorKind::Resident => AgentId::Resident(self.id),
        }
    }
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct ThinkingSettings {
    pub mode: ThinkingMode,
    pub presets: Presets,
    pub profile_overrides: BTreeMap<String, ThinkingMode>,
    pub agent_overrides: Vec<AgentOverride>,
}
impl Default for ThinkingSettings {
    fn default() -> Self {
        Self {
            mode: ThinkingMode::Auto,
            presets: Presets::default(),
            profile_overrides: BTreeMap::new(),
            agent_overrides: Vec::new(),
        }
    }
}
impl ThinkingSettings {
    pub fn parse(
        raw: &str,
        profile_exists: impl Fn(&str) -> bool,
        actor_exists: impl Fn(AgentId) -> bool,
    ) -> Result<Self, String> {
        if raw.len() > 16 * 1024 {
            return Err("thinking_settings_too_large".into());
        }
        let value: Self = serde_json::from_str(raw).map_err(|_| "thinking_settings_invalid")?;
        if !value.presets.entries().iter().all(|(_, p)| p.validate()) {
            return Err("thinking_preset_invalid".into());
        }
        if value.profile_overrides.len() > 8
            || value.profile_overrides.keys().any(|a| !profile_exists(a))
        {
            return Err("thinking_profile_invalid".into());
        }
        let mut seen = BTreeSet::new();
        if value.agent_overrides.len() > 32
            || value.agent_overrides.iter().any(|a| {
                a.actor().subject() == 0 || !seen.insert(a.actor()) || !actor_exists(a.actor())
            })
        {
            return Err("thinking_agent_invalid".into());
        }
        Ok(value)
    }
    pub fn effective(&self, alias: &str, actor: Option<AgentId>) -> ThinkingMode {
        actor
            .and_then(|id| {
                self.agent_overrides
                    .iter()
                    .find(|a| a.actor() == id)
                    .map(|a| a.mode)
            })
            .or_else(|| self.profile_overrides.get(alias).copied())
            .unwrap_or(self.mode)
    }
    pub fn remove_actor(&mut self, actor: AgentId) {
        self.agent_overrides.retain(|a| a.actor() != actor);
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};
    #[test]
    fn invalid_overrides_or_presets_cannot_be_saved() {
        let defaults = serde_json::to_value(ThinkingSettings::default()).unwrap();
        let parse = |v: &Value| {
            ThinkingSettings::parse(
                &v.to_string(),
                |p| p == "fixture",
                |a| a == AgentId::Tribe(1),
            )
        };
        assert!(parse(&defaults).is_ok());
        let mut bad = defaults.clone();
        bad["presets"]["deep"]["max_tokens"] = json!(513);
        assert!(parse(&bad).is_err());
        bad = defaults.clone();
        bad["profile_overrides"]["unconfigured"] = json!("deep");
        assert!(parse(&bad).is_err());
        bad = defaults.clone();
        bad["agent_overrides"] =
            json!([{"kind":"tribe","id":1,"mode":"fast"},{"kind":"tribe","id":1,"mode":"deep"}]);
        assert!(parse(&bad).is_err());
        bad = defaults;
        bad["new_permission"] = json!(true);
        assert!(parse(&bad).is_err());
    }
}
