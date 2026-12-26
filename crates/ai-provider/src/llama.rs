//! Request-only compatibility for explicitly configured llama.cpp profiles.
//! The server grammar constrains output, but grants no authority. The native
//! scheduler still validates every proposal against the current game state.
use serde::Serialize;
use serde_json::{json, Value};

/// Transport-independent, per-profile request format. Standard sends no
/// llama.cpp-specific parameters, and neither mode changes endpoint trust.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum ProviderCompatibility {
    #[default]
    Standard,
    LlamaCpp,
}

/// Set by the game from the scheduled agent kind, never parsed from its text,
/// provider output, or a free-form UI value.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ProposalScope {
    Tribe,
    Resident,
}

#[derive(Serialize)]
pub(crate) struct ChatTemplateKwargs {
    enable_thinking: bool,
}

impl ChatTemplateKwargs {
    pub(crate) const WITHOUT_THINKING: Self = Self {
        enable_thinking: false,
    };
}

#[derive(Serialize)]
pub(crate) struct ResponseFormat {
    #[serde(rename = "type")]
    format: &'static str,
    json_schema: Schema,
}

#[derive(Serialize)]
struct Schema {
    name: &'static str,
    strict: bool,
    schema: Value,
}

impl ProposalScope {
    pub(crate) fn response_format(self) -> ResponseFormat {
        // Use the conservative grammar converter subset: a top-level anyOf
        // of disjoint closed objects, with explicit required fields. Keep in
        // sync with genesis-ai's Proposal allowlist, not all ModelAction types.
        let mut actions = vec![action("wait", None)];
        let name = match self {
            Self::Resident => {
                actions.push(action("rest", None));
                "genesismap_resident_action"
            }
            Self::Tribe => {
                actions.extend([
                    action(
                        "granary",
                        Some((
                            "choice",
                            json!({"type":"string","enum":["keep","share","reciprocate"]}),
                        )),
                    ),
                    action(
                        "build",
                        Some((
                            "building",
                            json!({"type":"string","enum":["settlement","warehouse","workshop"]}),
                        )),
                    ),
                    action(
                        "craft",
                        Some(("batches", json!({"type":"integer","minimum":1,"maximum":4}))),
                    ),
                    action(
                        "set_policy",
                        Some((
                            "policy",
                            json!({"type":"string","enum":["subsistence","craft","territorial"]}),
                        )),
                    ),
                ]);
                "genesismap_tribe_action"
            }
        };
        ResponseFormat {
            format: "json_schema",
            json_schema: Schema {
                name,
                strict: true,
                schema: json!({ "anyOf": actions }),
            },
        }
    }
}

fn action(name: &'static str, arg: Option<(&'static str, Value)>) -> Value {
    let mut required = vec!["action"];
    let mut properties = serde_json::Map::new();
    properties.insert("action".into(), json!({"type":"string","enum":[name]}));
    if let Some((name, spec)) = arg {
        required.push(name);
        properties.insert(name.into(), spec);
    }
    json!({
        "type": "object",
        "properties": properties,
        "required": required,
        "additionalProperties": false,
    })
}
