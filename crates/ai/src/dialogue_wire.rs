//! Strict optional public in-world speech; it confers no action authority.
use crate::{Proposal, ScheduleError, MAX_RESPONSE_BYTES};
use serde::de::{self, MapAccess, Visitor};
use serde::{Deserialize, Deserializer};
use serde_json::{Map, Value};

pub const SPEECH_INTENTS: &[&str] = &[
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
    "rest",
];

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct DialogueTurn {
    pub proposal_json: String,
    pub speech: Option<PublicSpeech>,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PublicSpeech {
    pub intent: String,
    pub text: String,
}

// Deserializing directly to Value would silently collapse duplicate keys.
// Proposal's existing strict parser rejects all structured action arguments,
// so no nested objects can survive the subsequent action validation.
struct UniqueObject(Map<String, Value>);
impl<'de> Deserialize<'de> for UniqueObject {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ObjectVisitor;
        impl<'de> Visitor<'de> for ObjectVisitor {
            type Value = UniqueObject;
            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an object with unique keys")
            }
            fn visit_map<A: MapAccess<'de>>(self, mut access: A) -> Result<Self::Value, A::Error> {
                let mut object = Map::new();
                while let Some((key, value)) = access.next_entry::<String, Value>()? {
                    if object.insert(key, value).is_some() {
                        return Err(de::Error::custom("duplicate field"));
                    }
                }
                Ok(UniqueObject(object))
            }
        }
        deserializer.deserialize_map(ObjectVisitor)
    }
}

pub fn parse_turn(raw: &str) -> Result<DialogueTurn, ScheduleError> {
    let invalid = ScheduleError::InvalidProposal;
    if raw.len() > MAX_RESPONSE_BYTES {
        return Err(invalid);
    }
    let UniqueObject(mut object) =
        serde_json::from_str::<UniqueObject>(raw).map_err(|_| invalid)?;
    let speech = match (object.remove("speech_intent"), object.remove("speech")) {
        (None, None) => {
            Proposal::parse(raw)?;
            None
        }
        (Some(Value::String(intent)), Some(Value::String(text)))
            if SPEECH_INTENTS.contains(&intent.as_str()) && valid_speech(&text) =>
        {
            Some(PublicSpeech { intent, text })
        }
        _ => return Err(invalid),
    };
    let proposal_json = serde_json::to_string(&object).map_err(|_| invalid)?;
    Proposal::parse(&proposal_json)?;
    Ok(DialogueTurn {
        proposal_json,
        speech,
    })
}

fn valid_speech(text: &str) -> bool {
    if text.trim().is_empty() || text.len() > 240 || text.chars().count() > 80 {
        return false;
    }
    if text.chars().any(|c| c.is_control()
        || matches!(c, '\u{00ad}' | '\u{061c}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}' | '\u{feff}')
        || "<>[]{}*`#|\\~".contains(c))
    {
        return false;
    }
    // Normalize full-width ASCII to catch equivalent visible delimiters;
    // do not modify the original speech presented in the UI.
    let lower: String = text
        .chars()
        .map(|c| match c {
            '\u{ff01}'..='\u{ff5e}' => char::from_u32(c as u32 - 0xfee0).unwrap(),
            _ => c,
        })
        .flat_map(char::to_lowercase)
        .collect();
    let trimmed = lower.trim_start();
    let starts_list = trimmed.starts_with("- ")
        || trimmed.starts_with("+ ")
        || trimmed
            .split_once(". ")
            .is_some_and(|(head, _)| !head.is_empty() && head.chars().all(|c| c.is_ascii_digit()));
    if starts_list
        || lower.contains('@')
        || lower.contains('_') && lower.starts_with('_') && lower.ends_with('_')
        || lower.chars().any(|c| "<>[]{}*`#|\\~".contains(c))
    {
        return false;
    }
    // Reject bare hostnames and dotted network addresses, not just a fixed
    // list of common TLDs. Normal sentence punctuation followed by whitespace
    // is harmless.
    if lower
        .as_bytes()
        .windows(3)
        .any(|w| w[1] == b'.' && w[0].is_ascii_alphanumeric() && w[2].is_ascii_alphanumeric())
    {
        return false;
    }
    let compact: String = lower.chars().filter(|c| !c.is_whitespace()).collect();
    let banned = [
        "://",
        "www.",
        "mailto:",
        "data:",
        "javascript:",
        ".com",
        ".net",
        ".org",
        ".io",
        ".dev",
        ".tw",
        ".cn",
        ".html",
        "localhost",
        "127.0.0.1",
        "api_key",
        "api key",
        "apikey",
        "access token",
        "access-token",
        "refresh-token",
        "akia",
        "refresh token",
        "access_token",
        "refresh_token",
        "password",
        "passwd",
        "credential",
        "secret",
        "private key",
        "private_key",
        "bearer ",
        "authorization:",
        "sk-",
        "ghp_",
        "github_pat_",
        "eyj",
        "密碼",
        "憑證",
        "私鑰",
        "金鑰",
        "權杖",
        "令牌",
        "密码",
        "凭证",
        "私钥",
        "密钥",
        "system:",
        "assistant:",
        "developer:",
        "user:",
        "tool:",
        "role:",
        "analysis:",
        "reasoning:",
    ];
    !banned
        .iter()
        .any(|part| lower.contains(part) || (!part.contains(' ') && compact.contains(part)))
        && !lower.contains("__")
        && !lower.contains("~~")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bare_and_dialogue_keep_the_same_strict_native_action() {
        let bare = parse_turn(r#"{"action":"wait"}"#).unwrap();
        let rich = parse_turn(
            r#"{"action":"wait","speech_intent":"greet","speech":"你好，今天風很大。"}"#,
        )
        .unwrap();
        assert_eq!(bare.proposal_json, rich.proposal_json);
        assert!(bare.speech.is_none());
        let speech = rich.speech.unwrap();
        assert_eq!(speech.intent, "greet");
        assert_eq!(speech.text, "你好，今天風很大。");
        assert_eq!(
            parse_turn(r#"{"action":"craft","batches":4}"#)
                .unwrap()
                .proposal_json,
            r#"{"action":"craft","batches":4}"#
        );
    }

    #[test]
    fn argue_is_optional_public_speech_not_an_action() {
        let raw = r#"{"action":"wait","speech_intent":"argue","speech":"我們不接受你們的條件。"}"#;
        let turn = parse_turn(raw).unwrap();
        assert_eq!(turn.proposal_json, r#"{"action":"wait"}"#);
        assert_eq!(turn.speech.unwrap().intent, "argue");
        for invalid in [
            r#"{"action":"argue"}"#,
            r#"{"action":"wait","speech_intent":"argue"}"#,
            r#"{"action":"wait","speech_intent":"argue","speech":"   "}"#,
            r#"{"action":"craft","batches":9,"speech_intent":"argue","speech":"不同意。"}"#,
            r#"{"action":"wait","speech_intent":"argue","speech":"https://example.com"}"#,
        ] {
            assert!(parse_turn(invalid).is_err());
        }
    }
    #[test]
    fn speech_rejects_delimiter_and_secret_variants() {
        for speech in [
            "visit example.xyz",
            "user : hello",
            "analysis: private notes",
            "API KEY = abcd",
            "access-token: abc",
            "AKIA0123456789ABCDEF",
            "- a list",
            "1. a list",
            "_italic_",
            "contact a@host.example",
            "https：／／example",
        ] {
            let raw = serde_json::json!({"action":"wait","speech_intent":"greet","speech":speech});
            assert!(parse_turn(&raw.to_string()).is_err(), "{speech}");
        }
    }

    #[test]
    fn malformed_and_sensitive_speech_rejected_without_action() {
        for raw in [
            r#"{"speech":"hello","speech_intent":"greet"}"#,
            r#"{"action":"wait","speech":"hello"}"#,
            r#"{"action":"wait","speech_intent":"greet"}"#,
            r#"{"action":"wait","speech_intent":"unknown","speech":"hello"}"#,
            r#"{"action":"craft","batches":9,"speech_intent":"greet","speech":"hi"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"hello","unknown":3}"#,
            r#"{"action":"wait","action":"rest"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"hello","speech":"hi"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"hello\nthere"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"https://example.com"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"api_key: secret"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"<system>hello"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"**hi**"}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"   "}"#,
            r#"{"action":"wait","speech_intent":"greet","speech":"assistant: hello"}"#,
        ] {
            assert!(parse_turn(raw).is_err(), "{raw}");
        }
        for speech in ["a".repeat(81), "🐝".repeat(61)] {
            let raw = serde_json::json!({"action":"wait","speech_intent":"greet","speech":speech});
            assert!(parse_turn(&raw.to_string()).is_err());
        }
    }
}
