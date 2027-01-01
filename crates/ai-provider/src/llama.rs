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
    pub(crate) fn new(enable_thinking: bool) -> Self {
        Self { enable_thinking }
    }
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

impl ResponseFormat {
    /// A narrowed meeting with no legal intent cannot be dispatched.
    pub(crate) fn has_meeting_choice(&self) -> bool {
        self.json_schema.schema["anyOf"]
            .as_array()
            .is_some_and(|branches| !branches.is_empty())
    }
}

/// Canonical host meeting proposal IDs, not general-purpose model arguments.
fn valid_meeting_proposal(value: &Value) -> bool {
    let Some(id) = value.as_str() else {
        return false;
    };
    if matches!(id, "pact" | "peace") {
        return true;
    }
    let mut fields = id.split(':');
    let (Some("trade"), Some(offer), Some(offer_count), Some(request), Some(request_count), None) = (
        fields.next(),
        fields.next(),
        fields.next(),
        fields.next(),
        fields.next(),
        fields.next(),
    ) else {
        return false;
    };
    let commodity = |name: &str| matches!(name, "food" | "wood" | "stone" | "planks");
    let count = |value: &str| matches!(value, "2" | "5" | "10");
    commodity(offer)
        && commodity(request)
        && offer != request
        && count(offer_count)
        && count(request_count)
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

    /// Narrow the closed scope with exact action/argument pairs from a trusted
    /// dispatch snapshot. Meeting trade IDs require an explicit canonical mask
    /// entry; invalid/mismatched entries cannot widen the grammar.
    pub(crate) fn response_format_narrowed(self, available: Option<&[Value]>) -> ResponseFormat {
        let mut format = self.response_format();
        let Some(available) = available else {
            return format;
        };
        if self == Self::ValleyReflection {
            return format;
        }
        let branches = format.json_schema.schema["anyOf"]
            .as_array_mut()
            .expect("static scope");
        if self == Self::Meeting {
            branches.retain_mut(|branch| {
                let properties = branch["properties"]
                    .as_object_mut()
                    .expect("closed meeting");
                let Some(intent) = properties.get("meeting_intent") else {
                    return false;
                };
                let choices = intent["enum"].as_array().expect("static meeting intents");
                let matches = |candidate: &Value| {
                    let Some(object) = candidate.as_object() else {
                        return false;
                    };
                    object.get("action") == Some(&json!("wait"))
                        && object
                            .get("meeting_intent")
                            .is_some_and(|value| choices.contains(value))
                        && if properties.contains_key("proposal") {
                            object.len() == 3
                                && object.get("proposal").is_some_and(valid_meeting_proposal)
                        } else {
                            object.len() == 2
                        }
                };
                // Static Meeting grammar separates `propose` from all other
                // intents, so independent enum intersections cannot form an
                // unapproved cross-product of intents and agreements.
                let intents: Vec<_> = choices
                    .iter()
                    .filter(|intent| {
                        available.iter().any(|candidate| {
                            matches(candidate) && candidate["meeting_intent"] == **intent
                        })
                    })
                    .cloned()
                    .collect();
                if intents.is_empty() {
                    return false;
                }
                let proposals = properties.get("proposal").map(|_| {
                    // Trade IDs are only introduced by an exact validated host
                    // candidate. The static (unmasked) grammar remains pact/peace.
                    let mut proposals = available
                        .iter()
                        .filter(|candidate| matches(candidate))
                        .map(|candidate| candidate["proposal"].clone())
                        .collect::<Vec<_>>();
                    proposals.sort_by(|a, b| a.as_str().cmp(&b.as_str()));
                    proposals.dedup();
                    proposals
                });
                properties.insert(
                    "meeting_intent".into(),
                    json!({"type":"string","enum":intents}),
                );
                if let Some(proposals) = proposals {
                    if proposals.is_empty() {
                        return false;
                    }
                    properties.insert("proposal".into(), json!({"type":"string","enum":proposals}));
                }
                true
            });
            return format;
        }
        branches.retain_mut(|branch| {
            let properties = branch["properties"]
                .as_object_mut()
                .expect("closed static scope");
            let name = properties["action"]["enum"][0]
                .as_str()
                .expect("static name")
                .to_owned();
            if name == "wait" {
                return true;
            }
            let argument = properties
                .keys()
                .find(|key| !matches!(key.as_str(), "action" | "speech" | "speech_intent"))
                .cloned();
            let matching = available.iter().filter_map(|entry| {
                let entry = entry.as_object()?;
                let kind = entry
                    .get("action")
                    .or_else(|| entry.get("kind"))?
                    .as_str()?;
                if kind != name || entry.len() != 1 + usize::from(argument.is_some()) {
                    return None;
                }
                if let Some(arg) = &argument {
                    entry.get(arg).cloned()
                } else {
                    Some(Value::Null)
                }
            });
            let Some(arg) = argument.as_ref() else {
                return matching.count() > 0;
            };
            let old = &properties[arg];
            let allowed: Vec<Value> = matching
                .filter(|value| {
                    if let Some(values) = old["enum"].as_array() {
                        values.contains(value)
                    } else {
                        value.as_u64().is_some_and(|n| {
                            Some(n) >= old["minimum"].as_u64() && Some(n) <= old["maximum"].as_u64()
                        })
                    }
                })
                .collect();
            // Preserve original order and remove duplicates. Integer choices
            // become an exact enum, not a wider interval containing holes.
            let choices: Vec<Value> = if let Some(original) = old["enum"].as_array() {
                original
                    .iter()
                    .filter(|v| allowed.contains(v))
                    .cloned()
                    .collect()
            } else {
                (old["minimum"].as_u64().expect("static min")
                    ..=old["maximum"].as_u64().expect("static max"))
                    .map(Value::from)
                    .filter(|v| allowed.contains(v))
                    .collect()
            };
            if choices.is_empty() {
                return false;
            }
            properties.insert(arg.clone(), json!({"type":old["type"],"enum":choices}));
            true
        });
        format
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
            // A meeting response always declares an explicit intent, never
            // a native diplomacy command or implicit bare wait. Each intent
            // requires bounded public speech; the native parser validates
            // actual nonblank content and accepts no fabricated fallback.
            let mut branches = Vec::new();
            for mut branch in [
                action(
                    "wait",
                    Some((
                        "meeting_intent",
                        json!({
                            "type":"string",
                            "enum":["invite","accept","decline","defer","end","warn","respond","confirm_escalation"]
                        }),
                    )),
                ),
                action(
                    "wait",
                    Some((
                        "meeting_intent",
                        json!({"type":"string","enum":["discuss"]}),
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
                        "ask_aid","offer_trade","accept","decline","reassure","caution","discuss","argue",
                        "request_help","greet","share_news","rest"
                    ]});
                    action["properties"]["speech"] =
                        json!({"type":"string","minLength":1,"maxLength":80});
                    let required = action["required"].as_array_mut().expect("closed action");
                    required.extend([json!("speech_intent"), json!("speech")]);
                    action
                })
                .collect();
            if matches!(
                self,
                Self::DialogueResident | Self::DialogueChronicleResident
            ) {
                // These variants are selected only after an exact resident
                // dialogue claim. The action-only response remains accepted
                // by the host as noncompliant speech, never a fake utterance.
                actions = spoken;
            } else {
                actions.extend(spoken);
            }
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
    fn exact_resident_dialogue_requires_spoken_action_in_every_narrowed_branch() {
        for scope in [ProposalScope::Resident, ProposalScope::ChronicleResident] {
            let mask = vec![
                json!({"action":"rest"}),
                json!({"action":"social","choice":"guard"}),
            ];
            let bare = serde_json::to_value(scope.response_format_narrowed(Some(&mask))).unwrap();
            let rich = serde_json::to_value(scope.dialogue().response_format_narrowed(Some(&mask)))
                .unwrap();
            let actions = bare["json_schema"]["schema"]["anyOf"].as_array().unwrap();
            let spoken = rich["json_schema"]["schema"]["anyOf"].as_array().unwrap();
            assert_eq!(spoken.len(), actions.len());
            for branch in spoken {
                assert_eq!(branch["additionalProperties"], false);
                let required = branch["required"].as_array().unwrap();
                assert!(
                    required.contains(&json!("speech"))
                        && required.contains(&json!("speech_intent"))
                );
                let mut action = branch.clone();
                action["properties"]
                    .as_object_mut()
                    .unwrap()
                    .remove("speech");
                action["properties"]
                    .as_object_mut()
                    .unwrap()
                    .remove("speech_intent");
                action["required"]
                    .as_array_mut()
                    .unwrap()
                    .retain(|key| key != "speech" && key != "speech_intent");
                assert!(actions.contains(&action));
            }
        }
    }

    #[test]
    fn dialogue_scope_has_exact_bare_and_closed_spoken_variants() {
        for scope in [
            ProposalScope::Tribe,
            ProposalScope::ValleyCouncil,
            ProposalScope::ValleyCrisis,
            ProposalScope::ChronicleTribe,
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
                    talk["properties"]["speech_intent"]["enum"],
                    json!([
                        "ask_aid",
                        "offer_trade",
                        "accept",
                        "decline",
                        "reassure",
                        "caution",
                        "discuss",
                        "argue",
                        "request_help",
                        "greet",
                        "share_news",
                        "rest"
                    ])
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
        assert_eq!(branches.len(), 3);
        assert!(branches.iter().all(|b| b["required"]
            .as_array()
            .unwrap()
            .contains(&json!("meeting_intent"))));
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
                } else if intent["enum"] == json!(["discuss"]) {
                    assert!(required.contains(&json!("speech")));
                } else {
                    assert_eq!(
                        intent["enum"],
                        json!([
                            "invite",
                            "accept",
                            "decline",
                            "defer",
                            "end",
                            "warn",
                            "respond",
                            "confirm_escalation"
                        ])
                    );
                }
                assert!(required.contains(&json!("speech")));
                let speech = props
                    .get("speech")
                    .expect("every meeting intent requires public speech");
                assert_eq!(speech["minLength"], 1);
                assert_eq!(speech["maxLength"], 80);
            } else {
                panic!("meeting intent must be explicit");
            }
        }
    }
}

#[cfg(test)]
mod narrowed_schema_tests {
    use super::*;

    #[test]
    fn exact_tribe_choices_preserve_holes_and_cannot_introduce_other_actions() {
        let mask = vec![
            json!({"action":"craft","batches":1}),
            json!({"kind":"craft","batches":3}),
            json!({"action":"craft","batches":5}),
            json!({"action":"civilization","choice":"pact"}),
            json!({"action":"civilization","choice":"trade", "extra":true}),
            json!({"action":"social","choice":"care"}),
            json!({"action":"set_policy","policy":"subsistence"}),
        ];
        let narrowed = serde_json::to_value(
            ProposalScope::ChronicleTribe.response_format_narrowed(Some(&mask)),
        )
        .unwrap();
        let branches = narrowed["json_schema"]["schema"]["anyOf"]
            .as_array()
            .unwrap();
        assert_eq!(branches.len(), 4);
        let craft = branches
            .iter()
            .find(|b| b["properties"]["action"]["enum"] == json!(["craft"]))
            .unwrap();
        assert_eq!(craft["properties"]["batches"]["enum"], json!([1, 3]));
        let civic = branches
            .iter()
            .find(|b| b["properties"]["action"]["enum"] == json!(["civilization"]))
            .unwrap();
        assert_eq!(civic["properties"]["choice"]["enum"], json!(["pact"]));
        let trade = [json!({"action":"civilization","choice":"trade"})];
        let trade = serde_json::to_value(
            ProposalScope::ChronicleTribe.response_format_narrowed(Some(&trade)),
        )
        .unwrap();
        assert_eq!(
            trade["json_schema"]["schema"]["anyOf"][1]["properties"]["choice"]["enum"],
            json!(["trade"])
        );
        let wait =
            serde_json::to_value(ProposalScope::ChronicleTribe.response_format_narrowed(Some(&[])))
                .unwrap();
        assert_eq!(
            wait["json_schema"]["schema"]["anyOf"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
    }

    #[test]
    fn reflection_and_legacy_meetings_keep_special_closed_static_grammar() {
        let scope = ProposalScope::ValleyReflection;
        assert_eq!(
            serde_json::to_value(scope.response_format_narrowed(Some(&[]))).unwrap(),
            serde_json::to_value(scope.response_format()).unwrap()
        );
    }
}

#[cfg(test)]
mod narrowed_meeting_tests {
    use super::*;
    fn grammar(mask: &[Value]) -> Vec<Value> {
        serde_json::to_value(ProposalScope::Meeting.response_format_narrowed(Some(mask))).unwrap()
            ["json_schema"]["schema"]["anyOf"]
            .as_array()
            .unwrap()
            .clone()
    }
    #[test]
    fn escalation_turns_have_exact_closed_host_masks() {
        for intent in ["warn", "respond", "confirm_escalation"] {
            let branches = grammar(&[
                json!({"action":"wait","meeting_intent":intent}),
                json!({"action":"wait","meeting_intent":intent,"target":42}),
            ]);
            assert_eq!(branches.len(), 1, "host must be able to request {intent}");
            assert_eq!(
                branches[0]["properties"]["meeting_intent"]["enum"],
                json!([intent])
            );
            assert_eq!(branches[0]["additionalProperties"], false);
            assert_eq!(
                branches[0]["required"],
                json!(["action", "meeting_intent", "speech"])
            );
        }
    }
    #[test]
    fn inviting_meeting_limits_exact_intents_and_speech() {
        let choices = [
            json!({"action":"wait"}),
            json!({"action":"wait","meeting_intent":"invite"}),
            json!({"action":"wait","meeting_intent":"defer"}),
            json!({"action":"wait","meeting_intent":"end"}),
            json!({"action":"wait","meeting_intent":"accept","unexpected":true}),
            json!({"action":"build","meeting_intent":"accept"}),
            json!({"action":"wait","meeting_intent":"discuss","proposal":"pact"}),
        ];
        let branches = grammar(&choices);
        assert_eq!(branches.len(), 1);
        for b in &branches {
            assert!(b["required"].as_array().unwrap().contains(&json!("speech")));
            assert_eq!(
                b["properties"]["meeting_intent"]["enum"],
                json!(["invite", "defer", "end"])
            );
            assert!(b["properties"].get("proposal").is_none());
            assert_eq!(b["additionalProperties"], false);
        }
        assert_eq!(branches[0]["properties"]["speech"]["maxLength"], 80);
        assert!(grammar(&[]).is_empty());
        assert!(grammar(&[
            json!({"action":"wait"}),
            json!({"action":"wait","meeting_intent":"propose"})
        ])
        .is_empty());
    }
    #[test]
    fn discuss_only_requires_bounded_public_speech() {
        let branches = grammar(&[json!({"action":"wait","meeting_intent":"discuss"})]);
        assert_eq!(branches.len(), 1);
        let branch = &branches[0];
        assert_eq!(
            branch["required"],
            json!(["action", "meeting_intent", "speech"])
        );
        assert_eq!(branch["additionalProperties"], false);
        assert_eq!(
            branch["properties"]["meeting_intent"]["enum"],
            json!(["discuss"])
        );
        assert_eq!(
            branch["properties"]["speech"],
            json!({"type":"string","minLength":1,"maxLength":80})
        );
    }
    #[test]
    fn mixed_discuss_and_accept_require_speech_for_both() {
        let branches = grammar(&[
            json!({"action":"wait","meeting_intent":"discuss"}),
            json!({"action":"wait","meeting_intent":"accept"}),
            json!({"action":"wait","meeting_intent":"discuss","unknown":true}),
        ]);
        assert_eq!(branches.len(), 2);
        let mut discuss = 0;
        let mut accept = 0;
        for branch in &branches {
            assert_eq!(branch["additionalProperties"], false);
            assert!(branch["required"]
                .as_array()
                .unwrap()
                .contains(&json!("speech")));
            let intents = &branch["properties"]["meeting_intent"]["enum"];
            if intents == &json!(["discuss"]) {
                assert!(branch["required"]
                    .as_array()
                    .unwrap()
                    .contains(&json!("speech")));
                discuss += 1;
            } else {
                assert_eq!(intents, &json!(["accept"]));
                accept += 1;
            }
        }
        assert_eq!((discuss, accept), (1, 1));
        assert!(grammar(&[
            json!({"action":"wait","meeting_intent":"discuss","speech":"not a mask field"})
        ])
        .is_empty());
    }
    #[test]
    fn trade_meeting_only_offers_exact_host_supplied_contracts() {
        let choices = [
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:wood:10:food:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:2:stone:10"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:wood:10:food:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"pact"}),
            json!({"action":"wait","meeting_intent":"accept"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:6:wood:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:02:wood:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:stone:2:stone:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:gold:5:food:10"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:wood:5:stone:2:extra"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:planks:2:food:5","extra":true}),
            json!({"action":"wait","meeting_intent":"accept","proposal":"trade:planks:5:food:2"}),
            json!({"action":"build","meeting_intent":"propose","proposal":"trade:planks:2:food:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":5}),
        ];
        let branches = grammar(&choices);
        assert_eq!(branches.len(), 2);
        let proposal = branches
            .iter()
            .find(|b| b["properties"]["meeting_intent"]["enum"] == json!(["propose"]))
            .expect("exact proposal branch");
        assert_eq!(
            proposal["required"],
            json!(["action", "meeting_intent", "proposal", "speech"])
        );
        assert_eq!(proposal["additionalProperties"], false);
        assert_eq!(proposal["properties"]["action"]["enum"], json!(["wait"]));
        let mut actual = proposal["properties"]["proposal"]["enum"]
            .as_array()
            .unwrap()
            .clone();
        actual.sort_by(|a, b| a.as_str().cmp(&b.as_str()));
        assert_eq!(
            actual,
            vec![
                json!("pact"),
                json!("trade:food:2:stone:10"),
                json!("trade:wood:10:food:5")
            ]
        );

        // A trade-only narrow mask must not fall back to static pact or peace.
        let trade_only = grammar(&[
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:planks:5:food:2"}),
        ]);
        assert_eq!(trade_only.len(), 1);
        assert_eq!(
            trade_only[0]["properties"]["proposal"]["enum"],
            json!(["trade:planks:5:food:2"])
        );
        assert!(grammar(&[
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:0:wood:2"})
        ])
        .is_empty());
        let static_grammar =
            serde_json::to_value(ProposalScope::Meeting.response_format_narrowed(None)).unwrap();
        let static_proposal = static_grammar["json_schema"]["schema"]["anyOf"]
            .as_array()
            .unwrap()
            .iter()
            .find(|branch| branch["properties"]["meeting_intent"]["enum"] == json!(["propose"]))
            .unwrap();
        assert_eq!(
            static_proposal["properties"]["proposal"]["enum"],
            json!(["pact", "peace"])
        );
    }

    #[test]
    fn proposed_meeting_only_offers_exact_agreements() {
        let choices = [
            json!({"action":"wait","meeting_intent":"propose","proposal":"pact"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"peace","extra":true}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"war"}),
            json!({"action":"wait","meeting_intent":"accept"}),
        ];
        let branches = grammar(&choices);
        assert_eq!(branches.len(), 2);
        for b in &branches {
            assert!(b["required"].as_array().unwrap().contains(&json!("speech")));
            let p = &b["properties"];
            if p["meeting_intent"]["enum"] == json!(["propose"]) {
                assert_eq!(p["proposal"]["enum"], json!(["pact"]));
                assert!(b["required"]
                    .as_array()
                    .unwrap()
                    .contains(&json!("proposal")));
            } else {
                assert_eq!(p["meeting_intent"]["enum"], json!(["accept"]));
                assert!(p.get("proposal").is_none());
            }
        }
        let legacy =
            serde_json::to_value(ProposalScope::Meeting.response_format_narrowed(None)).unwrap();
        assert_eq!(
            legacy,
            serde_json::to_value(ProposalScope::Meeting.response_format()).unwrap()
        );
    }
}
