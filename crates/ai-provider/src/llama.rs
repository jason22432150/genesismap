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
    ValleyCouncil,
    ValleyCrisis,
    ValleyReflection,
    Resident,
    ChronicleTribe,
    ChronicleResident,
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
        if self == Self::ValleyReflection {
            return ResponseFormat {
                format: "json_schema",
                json_schema: Schema {
                    name: "genesismap_valley_reflection",
                    strict: true,
                    schema: json!({"type":"object","additionalProperties":false,
                        "properties":{
                            "strategy":{"type":"string","enum":["balanced","cautious","cooperative","reciprocal"]},
                            "mechanic":{"type":"string","enum":["surplus","spoilage","reciprocity","timing"]},
                            "evidence_round":{"type":"integer","minimum":1}
                        }, "required":["strategy","mechanic","evidence_round"]}),
                },
            };
        }
        let mut actions = vec![action("wait", None)];
        let name = match self {
            Self::Resident | Self::ChronicleResident => {
                actions.push(action("rest", None));
                if self == Self::ChronicleResident {
                    actions.push(action(
                        "social",
                        Some((
                            "choice",
                            json!({"type":"string","enum":["befriend","betray","court","care","guard","flee"]}),
                        )),
                    ));
                }
                "genesismap_resident_action"
            }
            Self::ValleyReflection => unreachable!(),
            Self::ValleyCrisis => {
                actions.push(action(
                    "crisis",
                    Some(("choice", json!({"type":"string","enum":["abstain","raid"]}))),
                ));
                "genesismap_valley_crisis"
            }
            Self::ValleyCouncil => {
                actions.push(action(
                    "granary",
                    Some((
                        "choice",
                        json!({"type":"string","enum":["keep","share","reciprocate"]}),
                    )),
                ));
                "genesismap_valley_council"
            }
            Self::Tribe | Self::ChronicleTribe => {
                actions.extend([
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
                if self == Self::ChronicleTribe {
                    actions.push(action("civilization", Some(("choice",json!({"type":"string","enum":["trade","pact","betray","peace","faith","found_nation","declare_war","defend","withdraw","food_dispute"]})))));
                }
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

#[cfg(test)]
mod chronicles_tests {
    use super::*;

    #[test]
    fn chronicles_schemas_are_closed_and_role_specific() {
        for (scope, key, expected, forbidden) in [
            (
                ProposalScope::ChronicleResident,
                "social",
                vec!["befriend", "betray", "court", "care", "guard", "flee"],
                vec!["civilization", "granary"],
            ),
            (
                ProposalScope::ChronicleTribe,
                "civilization",
                vec![
                    "trade",
                    "pact",
                    "betray",
                    "peace",
                    "faith",
                    "found_nation",
                    "declare_war",
                    "defend",
                    "withdraw",
                    "food_dispute",
                ],
                vec!["social", "granary"],
            ),
        ] {
            let format = serde_json::to_value(scope.response_format()).unwrap();
            let array = format["json_schema"]["schema"]["anyOf"].as_array().unwrap();
            let action = array
                .iter()
                .find(|b| b["properties"]["action"]["enum"][0] == key)
                .unwrap();
            assert_eq!(action["additionalProperties"], false);
            assert_eq!(action["required"], json!(["action", "choice"]));
            assert_eq!(action["properties"]["choice"]["enum"], json!(expected));
            assert!(array.iter().all(|b| forbidden
                .iter()
                .all(|f| b["properties"]["action"]["enum"][0] != *f)));
        }
    }
}
