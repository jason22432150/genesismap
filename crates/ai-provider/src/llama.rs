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
    DialogueTribe,
    DialogueValleyCouncil,
    DialogueValleyCrisis,
    DialogueResident,
    DialogueChronicleTribe,
    DialogueChronicleResident,
    Meeting,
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
    pub fn dialogue(self) -> Self {
        match self {
            Self::Tribe => Self::DialogueTribe,
            Self::ValleyCouncil => Self::DialogueValleyCouncil,
            Self::ValleyCrisis => Self::DialogueValleyCrisis,
            Self::Resident => Self::DialogueResident,
            Self::ChronicleTribe => Self::DialogueChronicleTribe,
            Self::ChronicleResident => Self::DialogueChronicleResident,
            other => other,
        }
    }

    fn bare(self) -> Self {
        match self {
            Self::DialogueTribe => Self::Tribe,
            Self::DialogueValleyCouncil => Self::ValleyCouncil,
            Self::DialogueValleyCrisis => Self::ValleyCrisis,
            Self::DialogueResident => Self::Resident,
            Self::DialogueChronicleTribe => Self::ChronicleTribe,
            Self::DialogueChronicleResident => Self::ChronicleResident,
            other => other,
        }
    }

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
        if self == Self::Meeting {
            // Disjoint closed objects: wait remains the only game action.
            // A meeting response is a proposal to the host, never a native
            // diplomacy command. Preserve optional speech without accepting
            // arbitrary keys or relying on optional-schema converter behavior.
            let mut branches = vec![action("wait", None)];
            for mut branch in [
                action(
                    "wait",
                    Some((
                        "meeting_intent",
                        json!({
                            "type":"string",
                            "enum":["invite","discuss","accept","decline","defer","end"]
                        }),
                    )),
                ),
                action(
                    "wait",
                    Some((
                        "meeting_intent",
                        json!({
                            "type":"string","enum":["propose"]
                        }),
                    )),
                ),
            ] {
                if branch["properties"]["meeting_intent"]["enum"] == json!(["propose"]) {
                    branch["properties"]["proposal"] =
                        json!({"type":"string","enum":["pact","peace"]});
                    branch["required"]
                        .as_array_mut()
                        .expect("closed action")
                        .push(json!("proposal"));
                }
                branches.push(branch.clone());
                branch["properties"]["speech"] =
                    json!({"type":"string","minLength":1,"maxLength":80});
                branch["required"]
                    .as_array_mut()
                    .expect("closed action")
                    .push(json!("speech"));
                branches.push(branch);
            }
            return ResponseFormat {
                format: "json_schema",
                json_schema: Schema {
                    name: "genesismap_meeting",
                    strict: true,
                    schema: json!({"anyOf":branches}),
                },
            };
        }
        let base = self.bare();
        let mut actions = vec![action("wait", None)];
        let name = match base {
            Self::Resident | Self::ChronicleResident => {
                actions.push(action("rest", None));
                if base == Self::ChronicleResident {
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
                if base == Self::ChronicleTribe {
                    actions.push(action("civilization", Some(("choice",json!({"type":"string","enum":["trade","pact","betray","peace","faith","found_nation","declare_war","defend","withdraw","food_dispute"]})))));
                }
                "genesismap_tribe_action"
            }
            _ => unreachable!("bare scope"),
        };
        if self != base {
            let spoken: Vec<_> = actions
                .iter()
                .cloned()
                .map(|mut action| {
                    action["properties"]["speech_intent"] = json!({"type":"string","enum":[
                        "ask_aid","offer_trade","accept","decline","reassure","caution","discuss",
                        "request_help","greet","share_news","rest"
                    ]});
                    action["properties"]["speech"] =
                        json!({"type":"string","minLength":1,"maxLength":80});
                    let required = action["required"].as_array_mut().expect("closed action");
                    required.extend([json!("speech_intent"), json!("speech")]);
                    action
                })
                .collect();
            actions.extend(spoken);
        }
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
            assert!(array.iter().all(|b| {
                forbidden
                    .iter()
                    .all(|f| b["properties"]["action"]["enum"][0] != *f)
            }));
        }
    }
}

#[cfg(test)]
mod dialogue_schema_tests {
    use super::*;
    #[test]
    fn dialogue_scope_has_exact_bare_and_closed_spoken_variants() {
        for scope in [
            ProposalScope::Tribe,
            ProposalScope::ValleyCouncil,
            ProposalScope::ValleyCrisis,
            ProposalScope::Resident,
            ProposalScope::ChronicleTribe,
            ProposalScope::ChronicleResident,
        ] {
            let bare = serde_json::to_value(scope.response_format()).unwrap();
            let rich = serde_json::to_value(scope.dialogue().response_format()).unwrap();
            let old = bare["json_schema"]["schema"]["anyOf"].as_array().unwrap();
            let all = rich["json_schema"]["schema"]["anyOf"].as_array().unwrap();
            assert_eq!(all.len(), old.len() * 2);
            for action in old {
                assert!(all.contains(action));
                let talk = all
                    .iter()
                    .find(|b| {
                        b["properties"]["action"] == action["properties"]["action"]
                            && b["properties"]["speech"].is_object()
                    })
                    .unwrap();
                assert_eq!(talk["additionalProperties"], false);
                assert_eq!(talk["properties"]["speech"]["maxLength"], 80);
                assert_eq!(
                    talk["properties"]["speech_intent"]["enum"]
                        .as_array()
                        .unwrap()
                        .len(),
                    11
                );
                let required = talk["required"].as_array().unwrap();
                for key in action["required"].as_array().unwrap() {
                    assert!(required.contains(key));
                }
                assert!(required.contains(&json!("speech_intent")));
                assert!(required.contains(&json!("speech")));
            }
        }
        assert_eq!(
            ProposalScope::ValleyReflection.dialogue(),
            ProposalScope::ValleyReflection
        );
    }
}

#[cfg(test)]
mod meeting_schema_tests {
    use super::*;

    #[test]
    fn meeting_scope_only_allows_closed_wait_action_and_typed_intent() {
        let scope = ProposalScope::Meeting;
        assert_eq!(scope.dialogue(), scope);
        let format = serde_json::to_value(scope.response_format()).unwrap();
        let branches = format["json_schema"]["schema"]["anyOf"].as_array().unwrap();
        assert_eq!(branches.len(), 5);
        let bare = branches
            .iter()
            .find(|b| b["required"] == json!(["action"]))
            .unwrap();
        assert_eq!(bare["properties"].as_object().unwrap().len(), 1);
        for branch in branches {
            assert_eq!(branch["additionalProperties"], false);
            assert_eq!(branch["properties"]["action"]["enum"], json!(["wait"]));
            let required = branch["required"].as_array().unwrap();
            let props = branch["properties"].as_object().unwrap();
            assert_eq!(props.len(), required.len());
            assert!(required
                .iter()
                .all(|name| props.contains_key(name.as_str().unwrap())));
            if let Some(intent) = props.get("meeting_intent") {
                if props.contains_key("proposal") {
                    assert_eq!(intent["enum"], json!(["propose"]));
                    assert_eq!(props["proposal"]["enum"], json!(["pact", "peace"]));
                } else {
                    assert_eq!(
                        intent["enum"],
                        json!(["invite", "discuss", "accept", "decline", "defer", "end"])
                    );
                }
                if let Some(speech) = props.get("speech") {
                    assert_eq!(speech["minLength"], 1);
                    assert_eq!(speech["maxLength"], 80);
                }
            } else {
                assert_eq!(props.len(), 1);
            }
        }
    }
}
