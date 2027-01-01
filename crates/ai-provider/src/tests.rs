use super::*;
use std::{
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    sync::mpsc,
    thread,
};

const SECRET: &str = "fake-test-only-key-935";
const REPLY: &str = r#"{"choices":[{"message":{"role":"assistant","content":"{\"type\":\"wait\"}"},"finish_reason":"stop"}],"usage":{"prompt_tokens":8,"completion_tokens":3,"total_tokens":11}}"#;

fn request(stream: &mut TcpStream) -> (String, serde_json::Value) {
    stream
        .set_read_timeout(Some(Duration::from_secs(2)))
        .unwrap();
    let mut data = Vec::new();
    let mut byte = [0_u8; 1];
    while !data.ends_with(b"\r\n\r\n") {
        stream.read_exact(&mut byte).unwrap();
        data.push(byte[0]);
        assert!(data.len() <= 16_384);
    }
    let heads = String::from_utf8(data).unwrap();
    let size = heads
        .lines()
        .find_map(|line| {
            let (k, v) = line.split_once(':')?;
            if k.eq_ignore_ascii_case("content-length") {
                v.trim().parse::<usize>().ok()
            } else {
                None
            }
        })
        .unwrap();
    assert!(size < 128_000);
    let mut json = vec![0; size];
    stream.read_exact(&mut json).unwrap();
    (heads, serde_json::from_slice(&json).unwrap())
}

fn respond(stream: &mut TcpStream, status: &str, body: &str) {
    write!(stream,"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len()).unwrap();
}

fn server(handler: impl FnOnce(TcpStream) + Send + 'static) -> (String, thread::JoinHandle<()>) {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    let url = format!(
        "http://{}/v1/chat/completions",
        listener.local_addr().unwrap()
    );
    let worker = thread::spawn(move || handler(listener.accept().unwrap().0));
    (url, worker)
}

#[test]
fn strict_profile_and_per_endpoint_key_namespace() {
    for url in [
        "http://example.com/v1/chat/completions",
        "http://192.168.1.2/v1/chat/completions",
        "http://localhost.evil/v1/chat/completions",
        "ftp://127.0.0.1/v1/chat/completions",
        "http://127.0.0.1/v1/embedding",
        "https://example.com/v1/chat/completions?token=not-a-credential-channel",
        "https://example.com/v1/chat/completions#anchor",
        "https://a@127.0.0.1/v1/chat/completions",
        "https://@127.0.0.1/v1/chat/completions",
        "http://127.0.0.1\\bad/v1/chat/completions",
    ] {
        assert!(matches!(
            Profile::new("trader", url, "fixture", true, 1_000),
            Err(ProviderError::InvalidProfile)
        ));
    }
    for url in [
        "http://localhost:11434/v1/chat/completions",
        "http://[::1]:11434/v1/chat/completions",
        "http://127.0.0.1:11434/v1/chat/completions",
    ] {
        assert!(Profile::new("trader", url, "fixture", false, 1_000).is_ok());
    }
    let a = Profile::new(
        "trader",
        "https://example.com/v1/chat/completions",
        "one",
        true,
        1_000,
    )
    .unwrap();
    let b = Profile::new(
        "trader",
        "https://example.net/v1/chat/completions",
        "one",
        true,
        1_000,
    )
    .unwrap();
    let c = Profile::new(
        "trader",
        "https://example.com/v1/chat/completions",
        "two",
        true,
        1_000,
    )
    .unwrap();
    assert_ne!(a.key_slot(), b.key_slot());
    assert_eq!(a.key_slot(), c.key_slot());
    assert!(!valid_key("bad key"));
    assert!(!valid_key("bad\r\nInjected: no"));
    assert!(valid_key(SECRET));
}

#[test]
fn sends_expected_http_json_without_placing_key_in_messages() {
    let (tx, rx) = mpsc::channel();
    let (url, worker) = server(move |mut stream| {
        tx.send(request(&mut stream)).unwrap();
        respond(&mut stream, "200 OK", REPLY);
    });
    let profile = Profile::new("trader", &url, "fixture", true, 2_000).unwrap();
    let completed = complete_inner(
        &profile,
        "Supply a valid intent.",
        r#"{"food":1}"#,
        32,
        Some(SECRET),
        None,
        attempt_deadline(&profile, None),
    )
    .unwrap();
    worker.join().unwrap();
    let (heads, json) = rx.recv().unwrap();
    assert!(heads.starts_with("POST /v1/chat/completions HTTP/1.1\r\n"));
    assert!(heads.contains(&format!("authorization: Bearer {SECRET}")));
    assert!(!json.to_string().contains(SECRET));
    assert_eq!(json["messages"][0]["role"], "system");
    assert_eq!(json["messages"][1]["content"], r#"{"food":1}"#);
    assert_eq!(json["stream"], false);
    assert_eq!(json["max_tokens"], 32);
    assert_eq!(completed.content, r#"{"type":"wait"}"#);
    assert_eq!(
        (
            completed.prompt_tokens,
            completed.completion_tokens,
            completed.total_tokens
        ),
        (Some(8), Some(3), Some(11))
    );
}

#[test]
fn remote_redirect_does_not_forward_authentication() {
    let destination = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    destination.set_nonblocking(true).unwrap();
    let remote = destination.local_addr().unwrap();
    let (url, worker) = server(move |mut stream| {
        request(&mut stream);
        write!(stream,"HTTP/1.1 307 Temporary Redirect\r\nLocation: http://{remote}/never\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").unwrap();
    });
    let profile = Profile::new("trader", &url, "fixture", true, 2_000).unwrap();
    assert!(matches!(
        complete_inner(
            &profile,
            "Choose action",
            "{}",
            32,
            Some(SECRET),
            None,
            attempt_deadline(&profile, None)
        ),
        Err(ProviderError::Redirect)
    ));
    worker.join().unwrap();
    assert_eq!(
        destination.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

#[test]
fn status_echo_tools_oversize_and_timeout_fail_closed() {
    let display = ProviderError::HttpStatus(401).to_string();
    assert!(!display.contains(SECRET));
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        respond(&mut stream, "401 Unauthorized", SECRET);
    });
    let profile = Profile::new("trader", &url, "fixture", true, 2_000).unwrap();
    assert!(matches!(
        complete_inner(
            &profile,
            "Choose action",
            "{}",
            32,
            Some(SECRET),
            None,
            attempt_deadline(&profile, None)
        ),
        Err(ProviderError::HttpStatus(401))
    ));
    worker.join().unwrap();

    for (response, rejected) in [
        (
            format!(r#"{{"choices":[{{"message":{{"content":"{SECRET}"}}}}]}}"#),
            ProviderError::InvalidResponse,
        ),
        (
            r#"{"choices":[{"message":{"content":"yes","tool_calls":[{"name":"ignored"}]}}]}"#
                .to_string(),
            ProviderError::InvalidResponse,
        ),
        (
            r#"{"choices":[{"message":{"content":"unfinished"},"finish_reason":"length"}]}"#
                .to_string(),
            ProviderError::ResponseTruncated,
        ),
    ] {
        let (url, worker) = server(move |mut stream| {
            request(&mut stream);
            respond(&mut stream, "200 OK", &response);
        });
        let profile = Profile::new("trader", &url, "fixture", true, 2_000).unwrap();
        assert!(matches!(
            complete_inner(&profile, "Choose action", "{}", 32, Some(SECRET), None, attempt_deadline(&profile, None)),
            Err(error) if error == rejected
        ));
        worker.join().unwrap();
    }
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        write!(
            stream,
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n",
            MAX_HTTP_RESPONSE + 1
        )
        .unwrap();
    });
    let profile = Profile::new("trader", &url, "fixture", false, 2_000).unwrap();
    assert!(matches!(
        complete(&profile, "Choose action", "{}", 32),
        Err(ProviderError::ResponseTooLarge)
    ));
    worker.join().unwrap();
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        thread::sleep(Duration::from_millis(350));
    });
    let profile = Profile::new("trader", &url, "fixture", false, 100).unwrap();
    assert!(matches!(
        complete(&profile, "Choose action", "{}", 32),
        Err(ProviderError::Timeout)
    ));
    worker.join().unwrap();
}

#[test]
fn a_slow_body_is_bounded() {
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        write!(stream, "HTTP/1.1 200 OK\r\nContent-Length: 131\r\n\r\n{{").unwrap();
        stream.flush().unwrap();
        thread::sleep(Duration::from_millis(350));
    });
    let profile = Profile::new("trader", &url, "fixture", false, 100).unwrap();
    assert!(matches!(
        complete(&profile, "Choose action", "{}", 32),
        Err(ProviderError::Timeout)
    ));
    worker.join().unwrap();
}

#[test]
fn standard_body_is_unchanged_even_when_the_scheduler_provides_a_scope() {
    use serde_json::json;
    let (url, worker) = server(|mut stream| {
        let (_head, outbound) = request(&mut stream);
        assert_eq!(
            outbound,
            json!({
                "model":"fixture",
                "messages":[{"role":"system","content":"Choose a game action"},
                    {"role":"user","content":"{}"}],
                "max_tokens":128, "n":1, "stream":false,
            })
        );
        respond(&mut stream, "200 OK", REPLY);
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000).unwrap();
    assert_eq!(profile.compatibility(), ProviderCompatibility::Standard);
    assert!(complete_for_scope(
        &profile,
        ProposalScope::Tribe,
        "Choose a game action",
        "{}",
        128
    )
    .is_ok());
    worker.join().unwrap();
}

#[test]
fn llama_uses_closed_full_scope_schemas_and_allows_non_wait_results() {
    use serde_json::json;
    fn branch(action: &str, other: serde_json::Value, required: &[&str]) -> serde_json::Value {
        let mut fields = other.as_object().unwrap().clone();
        fields.insert("action".into(), json!({"type":"string","enum":[action]}));
        json!({
            "type":"object", "properties":fields, "required":required, "additionalProperties":false,
        })
    }
    for (scope, name, schema, success) in [
        (
            ProposalScope::Resident,
            "genesismap_resident_action",
            json!({"anyOf":[branch("wait", json!({}), &["action"]), branch("rest", json!({}), &["action"])]}),
            r#"{"action":"rest"}"#,
        ),
        (
            ProposalScope::Tribe,
            "genesismap_tribe_action",
            json!({"anyOf":[
                branch("wait", json!({}), &["action"]),
                branch("build", json!({"building":{"type":"string","enum":["settlement","warehouse","workshop"]}}), &["action","building"]),
                branch("craft", json!({"batches":{"type":"integer","minimum":1,"maximum":4}}), &["action","batches"]),
                branch("set_policy", json!({"policy":{"type":"string","enum":["subsistence","craft","territorial"]}}), &["action","policy"]),
            ]}),
            r#"{"action":"craft","batches":3}"#,
        ),
        (
            ProposalScope::ValleyCouncil,
            "genesismap_valley_council",
            json!({"anyOf":[
                branch("wait", json!({}), &["action"]),
                branch("granary",json!({"choice":{"type":"string","enum":["keep","share","reciprocate"]}}), &["action","choice"]),
            ]}),
            r#"{"action":"granary","choice":"reciprocate"}"#,
        ),
        (
            ProposalScope::ValleyCrisis,
            "genesismap_valley_crisis",
            json!({"anyOf":[
                branch("wait", json!({}), &["action"]),
                branch("crisis",json!({"choice":{"type":"string","enum":["abstain","raid"]}}), &["action","choice"]),
            ]}),
            r#"{"action":"crisis","choice":"raid"}"#,
        ),
    ] {
        let (url, worker) = server(move |mut stream| {
            let (head, outbound) = request(&mut stream);
            assert!(head.starts_with("POST /v1/chat/completions HTTP/1.1\r\n"));
            assert!(!head.to_ascii_lowercase().contains("authorization:"));
            assert_eq!(
                outbound,
                json!({
                    "model":"fixture",
                    "messages":[{"role":"system","content":"Choose a game action"},
                        {"role":"user","content":"{}"}],
                    "max_tokens":128, "n":1, "stream":false, "temperature":0,
                    "chat_template_kwargs":{"enable_thinking":false},
                    "response_format":{"type":"json_schema","json_schema":{
                        "name":name, "strict":true, "schema":schema
                    }},
                })
            );
            respond(&mut stream, "200 OK", &json!({
                "choices":[{"message":{"role":"assistant","content":success},"finish_reason":"stop"}]
            }).to_string());
        });
        let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
            .unwrap()
            .with_compatibility(ProviderCompatibility::LlamaCpp);
        assert_eq!(profile.compatibility(), ProviderCompatibility::LlamaCpp);
        let completion =
            complete_for_scope(&profile, scope, "Choose a game action", "{}", 128).unwrap();
        assert_eq!(completion.content, success);
        worker.join().unwrap();
    }
}

#[test]
fn llama_scope_and_expired_deadline_fail_without_opening_any_socket() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    listener.set_nonblocking(true).unwrap();
    let url = format!(
        "http://{}/v1/chat/completions",
        listener.local_addr().unwrap()
    );
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp);
    assert!(matches!(
        complete(&profile, "Choose a game action", "{}", 128),
        Err(ProviderError::InvalidRequest)
    ));
    assert!(matches!(
        complete_for_scope_before(
            &profile,
            ProposalScope::Tribe,
            "Choose a game action",
            "{}",
            128,
            Instant::now()
        ),
        Err(ProviderError::Timeout)
    ));
    assert_eq!(
        listener.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

#[test]
fn llama_truncation_tools_and_schema_refusal_never_become_a_completion() {
    use serde_json::json;
    let responses = [
        (
            "200 OK",
            json!({"choices":[{"message":{"content":"","reasoning_content":"synthetic-test-only"}, "finish_reason":"length"}]}),
            ProviderError::ResponseTruncated,
        ),
        (
            "200 OK",
            json!({"choices":[{"message":{"role":"assistant","content":"ignored","tool_calls":[{"name":"ignored"}]}, "finish_reason":"stop"}]}),
            ProviderError::InvalidResponse,
        ),
        (
            "200 OK",
            json!({"choices":[{"message":{"content":"not accepted"}, "finish_reason":"content_filter"}]}),
            ProviderError::InvalidResponse,
        ),
        (
            "400 Bad Request",
            json!({"error":"synthetic-test-only"}),
            ProviderError::HttpStatus(400),
        ),
    ];
    for (status, body, rejected) in responses {
        let (url, worker) = server(move |mut stream| {
            request(&mut stream);
            respond(&mut stream, status, &body.to_string());
        });
        let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
            .unwrap()
            .with_compatibility(ProviderCompatibility::LlamaCpp);
        let result = complete_for_scope(
            &profile,
            ProposalScope::Resident,
            "Choose a game action",
            "{}",
            128,
        );
        assert!(
            matches!(result, Err(error) if error == rejected && !error.to_string().contains("synthetic-test-only"))
        );
        worker.join().unwrap();
    }
    assert_eq!(
        ProviderError::ResponseTruncated.kind(),
        "response_truncated"
    );
}

#[test]
fn scheduler_deadline_also_bounds_a_started_response_body() {
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        write!(stream, "HTTP/1.1 200 OK\r\nContent-Length: 131\r\n\r\n{{").unwrap();
        stream.flush().unwrap();
        thread::sleep(Duration::from_millis(700));
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp);
    let result = complete_for_scope_before(
        &profile,
        ProposalScope::Resident,
        "Choose a game action",
        "{}",
        128,
        Instant::now() + Duration::from_millis(350),
    );
    assert!(matches!(result, Err(ProviderError::Timeout)));
    worker.join().unwrap();
}

#[test]
fn wizard_normalizes_address_without_trusting_or_scanning_other_destinations() {
    assert_eq!(
        wizard_chat_endpoint("http://127.0.0.1:8080").unwrap(),
        "http://127.0.0.1:8080/v1/chat/completions"
    );
    assert_eq!(
        wizard_chat_endpoint("https://example.net/openai/v1/").unwrap(),
        "https://example.net/openai/v1/chat/completions"
    );
    assert_eq!(
        wizard_chat_endpoint("http://127.0.0.1:8080/v1/chat/completions").unwrap(),
        "http://127.0.0.1:8080/v1/chat/completions"
    );
    assert_eq!(
        wizard_chat_endpoint("100.100.1.2:8080").unwrap(),
        "http://100.100.1.2:8080/v1/chat/completions"
    );
    for bad in [
        "127.0.0.1:8080",
        "100.63.0.1:8080",
        "100.100.001.2:8080",
        "100.100.1.2:08080",
        "100.100.1.2:8080/v1",
        "http://a@localhost",
        "http://localhost?a=b",
        "https://example.net/#frag",
        "ftp://localhost",
        "http://localhost/../v1",
        "http://localhost/other%2fpath",
        "http://localhost/v1/chat/completions/more",
    ] {
        assert_eq!(
            wizard_chat_endpoint(bad),
            Err(ProviderError::InvalidProfile),
            "{bad}"
        );
    }
    let remote = wizard_chat_endpoint("http://192.168.0.1:1234").unwrap();
    assert!(matches!(
        Profile::new("a", &remote, "model", true, 1000),
        Err(ProviderError::InvalidProfile)
    ));
}

#[test]
fn wizard_catalog_uses_only_get_and_returns_bounded_sanitized_models() {
    let (url, worker) = server(|mut stream| {
        stream
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut heads = Vec::new();
        let mut byte = [0];
        while !heads.ends_with(b"\r\n\r\n") {
            stream.read_exact(&mut byte).unwrap();
            heads.push(byte[0]);
        }
        let headers = String::from_utf8(heads).unwrap();
        assert!(headers.starts_with("GET /v1/models HTTP/1.1\r\n"));
        assert!(!headers.to_ascii_lowercase().contains("authorization:"));
        respond(
            &mut stream,
            "200 OK",
            r#"{"data":[{"id":"model-z"},{"id":"model-a"},{"id":"model-z"}]}"#,
        );
    });
    let profile = Profile::new("fixture", &url, "manual", false, 3000).unwrap();
    assert_eq!(
        discover_models(&profile, None).unwrap(),
        vec!["model-z".to_string(), "model-a".to_string()]
    );
    worker.join().unwrap();
    assert_eq!(
        decode_model_catalog(
            br#"{"data":[{"id":"very-secret"}]}"#.to_vec(),
            Some("secret")
        ),
        Err(ProviderError::InvalidResponse)
    );
    assert_eq!(
        decode_model_catalog(br#"{"data":[{"id":"invalid\nname"}]}"#.to_vec(), None),
        Err(ProviderError::InvalidResponse)
    );
    assert_eq!(
        decode_model_catalog(br#"{"data":[]}"#.to_vec(), None),
        Err(ProviderError::InvalidResponse)
    );
}

#[test]
fn unlimited_only_explicit_keyless_local_llama_transport() {
    for (endpoint, key, compatibility, allowed) in [
        (
            "http://localhost:8080/v1/chat/completions",
            false,
            ProviderCompatibility::LlamaCpp,
            true,
        ),
        (
            "http://127.0.0.1:8080/v1/chat/completions",
            false,
            ProviderCompatibility::LlamaCpp,
            true,
        ),
        (
            "http://[::1]:8080/v1/chat/completions",
            false,
            ProviderCompatibility::LlamaCpp,
            true,
        ),
        (
            "http://127.0.0.1:8080/v1/chat/completions",
            true,
            ProviderCompatibility::LlamaCpp,
            false,
        ),
        (
            "http://127.0.0.1:8080/v1/chat/completions",
            false,
            ProviderCompatibility::Standard,
            false,
        ),
        (
            "https://example.com/v1/chat/completions",
            true,
            ProviderCompatibility::LlamaCpp,
            false,
        ),
    ] {
        let profile = Profile::new("fixture", endpoint, "fixture", key, 12000)
            .unwrap()
            .with_compatibility(compatibility);
        assert_eq!(
            profile.verify_unlimited_local_llama().is_ok(),
            allowed,
            "{endpoint}"
        );
    }
}

#[test]
fn transcript_source_keeps_only_public_content_not_private_provider_fields() {
    let body = serde_json::json!({"choices":[{"message":{"role":"assistant","content":"{\"action\":\"wait\"}","reasoning_content":SECRET,"reasoning":"HIDDEN_PRIVATE_CANARY"},"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":3}});
    let output = decode_response(serde_json::to_vec(&body).unwrap(), Some(SECRET)).unwrap();
    assert_eq!(output.content, r#"{"action":"wait"}"#);
    assert_eq!(output.prompt_tokens, Some(12));
    assert_eq!(output.completion_tokens, Some(3));
    let injected =
        serde_json::json!({"choices":[{"message":{"content":SECRET},"finish_reason":"stop"}]});
    assert!(matches!(
        decode_response(serde_json::to_vec(&injected).unwrap(), Some(SECRET)),
        Err(ProviderError::InvalidResponse)
    ));
}

#[test]
fn observed_preflight_never_emits_secret_labels_or_rejected_prompt_and_does_not_contact_server() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    listener.set_nonblocking(true).unwrap();
    let endpoint = format!(
        "http://{}/v1/chat/completions",
        listener.local_addr().unwrap()
    );
    for (model, system, observation) in [
        (SECRET, "Choose action", "{}"),
        ("fixture", SECRET, "{}"),
        (
            "fixture",
            "Choose action",
            r#"{"key":"fake-test-only-key-935"}"#,
        ),
    ] {
        let p = Profile::new(SECRET, &endpoint, model, true, 2000).unwrap();
        let mut observed = false;
        let result = complete_inner_observed(
            &p,
            system,
            observation,
            32,
            Some(SECRET),
            None,
            attempt_deadline(&p, None),
            |_| observed = true,
        );
        assert_eq!(result.err(), Some(ProviderError::InvalidRequest));
        assert!(!observed, "preflight rejection emitted a monitor event");
        assert_eq!(
            listener.accept().unwrap_err().kind(),
            std::io::ErrorKind::WouldBlock
        );
    }

    let (endpoint, worker) = server(|mut stream| {
        let (headers, body) = request(&mut stream);
        assert!(headers.contains(SECRET));
        assert!(!body.to_string().contains(SECRET));
        assert_eq!(body["model"], "fixture");
        assert_eq!(body["messages"][0]["content"], "Choose action");
        assert_eq!(body["messages"][1]["content"], "{}");
        respond(&mut stream, "200 OK", REPLY);
    });
    let profile = Profile::new(SECRET, &endpoint, "fixture", true, 2000).unwrap();
    let mut metadata = Vec::new();
    let outcome = complete_inner_observed(
        &profile,
        "Choose action",
        "{}",
        32,
        Some(SECRET),
        None,
        attempt_deadline(&profile, None),
        |ready| {
            assert!(ready.profile.is_none());
            metadata.extend([
                ready.model.to_owned(),
                ready.system.to_owned(),
                ready.observation.to_owned(),
            ]);
        },
    );
    assert!(
        outcome.is_ok(),
        "an alias alone must not change existing transport semantics"
    );
    assert_eq!(metadata, ["fixture", "Choose action", "{}"]);
    assert!(!metadata.join(" ").contains(SECRET));
    worker.join().unwrap();
}

#[test]
fn capacity_backend_key_is_opaque_and_conservatively_groups_origins() {
    let profile = |alias: &str, url: &str, model: &str, keyed: bool| {
        Profile::new(alias, url, model, keyed, 1000).unwrap()
    };
    let a = profile(
        "one",
        "http://localhost:8001/v1/chat/completions",
        "first",
        false,
    );
    let b = profile(
        "two",
        "http://127.0.0.1:8001/alternate/v1/chat/completions",
        "second",
        true,
    );
    let c = profile(
        "three",
        "http://[::1]:8001/v1/chat/completions",
        "third",
        false,
    );
    let key = a.backend_key();
    assert_eq!(key, b.backend_key());
    assert_eq!(key, c.backend_key());
    assert!(!key.contains("localhost"));
    assert_eq!(key.len(), "backend:".len() + 16);
    assert!(!key.contains("chat/completions"));
    assert_ne!(
        profile("x", "https://loopback:8001/v1/chat/completions", "x", true).backend_key(),
        profile(
            "x",
            "https://localhost:8001/v1/chat/completions",
            "x",
            false
        )
        .backend_key()
    );
    assert_ne!(
        key,
        profile(
            "one",
            "http://localhost:8002/v1/chat/completions",
            "first",
            false
        )
        .backend_key()
    );
    assert_ne!(
        key,
        profile(
            "one",
            "https://localhost:8001/v1/chat/completions",
            "first",
            false
        )
        .backend_key()
    );
    assert_eq!(
        profile(
            "x",
            "https://EXAMPLE.COM:443/v1/chat/completions",
            "a",
            true
        )
        .backend_key(),
        profile("y", "https://example.com/v1/chat/completions", "b", true).backend_key()
    );
    assert_ne!(
        profile("x", "https://example.com/v1/chat/completions", "a", true).backend_key(),
        profile("x", "https://example.org/v1/chat/completions", "a", true).backend_key()
    );
}

fn read_get_headers(stream: &mut TcpStream) -> String {
    stream
        .set_read_timeout(Some(Duration::from_secs(2)))
        .unwrap();
    let mut head = Vec::new();
    let mut byte = [0u8];
    while !head.ends_with(b"\r\n\r\n") {
        stream.read_exact(&mut byte).unwrap();
        head.push(byte[0]);
        assert!(head.len() <= 16_384);
    }
    String::from_utf8(head).unwrap()
}

fn probe_profile(url: &str) -> Profile {
    Profile::new("capacity", url, "fixture", false, 1000)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp)
}

#[test]
fn capacity_probe_reads_only_get_slots_and_returns_clamped_typed_count() {
    let (url, worker) = server(|mut stream| {
        let headers = read_get_headers(&mut stream);
        assert!(headers.starts_with("GET /slots HTTP/1.1\r\n"));
        assert!(!headers.to_ascii_lowercase().contains("authorization:"));
        let slots = (0..6)
            .map(|id| {
                serde_json::json!({
                    "id": id, "is_processing": id % 2 == 0,
                    "n_ctx": 16384, "prompt": "private-ish slot text must not escape"
                })
            })
            .collect::<Vec<_>>();
        respond(
            &mut stream,
            "200 OK",
            &serde_json::to_string(&slots).unwrap(),
        );
    });
    assert_eq!(probe_slots(&probe_profile(&url)), Ok(4));
    worker.join().unwrap();

    let (url, worker) = server(|mut stream| {
        assert!(read_get_headers(&mut stream).starts_with("GET /slots "));
        respond(&mut stream, "200 OK", r#"[{"id":0,"is_processing":true}]"#);
    });
    assert_eq!(probe_slots(&probe_profile(&url)), Ok(1));
    worker.join().unwrap();
}

#[test]
fn capacity_probe_invalid_oversized_and_unsupported_fail_closed() {
    for (body, expected) in [
        ("[]".to_owned(), ProviderError::InvalidResponse),
        (r#"{"slots":1}"#.to_owned(), ProviderError::InvalidResponse),
        (
            r#"[{"id":"0","is_processing":false}]"#.to_owned(),
            ProviderError::InvalidResponse,
        ),
        (r#"[{"id":0}]"#.to_owned(), ProviderError::InvalidResponse),
        (
            r#"[{"id":0,"is_processing":"false"}]"#.to_owned(),
            ProviderError::InvalidResponse,
        ),
        (
            r#"[{"id":0,"is_processing":false},{"id":0,"is_processing":true}]"#.to_owned(),
            ProviderError::InvalidResponse,
        ),
        (
            serde_json::to_string(
                &(0..65)
                    .map(|id| serde_json::json!({"id":id,"is_processing":false}))
                    .collect::<Vec<_>>(),
            )
            .unwrap(),
            ProviderError::InvalidResponse,
        ),
        (
            "x".repeat(MAX_HTTP_RESPONSE + 1),
            ProviderError::ResponseTooLarge,
        ),
    ] {
        let (url, worker) = server(move |mut stream| {
            assert!(read_get_headers(&mut stream).starts_with("GET /slots "));
            // A client may terminate as soon as it reads an excessive length.
            let _ = write!(
                stream,
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                body.len()
            );
        });
        assert_eq!(probe_slots(&probe_profile(&url)), Err(expected));
        worker.join().unwrap();
    }
    let (url, worker) = server(|mut stream| {
        assert!(read_get_headers(&mut stream).starts_with("GET /slots "));
        respond(&mut stream, "404 Not Found", "{}");
    });
    assert_eq!(
        probe_slots(&probe_profile(&url)),
        Err(ProviderError::HttpStatus(404))
    );
    worker.join().unwrap();
}

#[test]
fn capacity_probe_does_not_forward_redirect_or_touch_untrusted_profiles() {
    let destination = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    destination.set_nonblocking(true).unwrap();
    let remote = destination.local_addr().unwrap();
    let (url, worker) = server(move |mut stream| {
        assert!(read_get_headers(&mut stream).starts_with("GET /slots "));
        write!(stream,"HTTP/1.1 307 Temporary Redirect\r\nLocation: http://{remote}/never\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").unwrap();
    });
    assert_eq!(
        probe_slots(&probe_profile(&url)),
        Err(ProviderError::Redirect)
    );
    worker.join().unwrap();
    assert_eq!(
        destination.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );

    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    listener.set_nonblocking(true).unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    for (url, keyed, compatibility) in [
        (
            format!("{base}/v1/chat/completions"),
            false,
            ProviderCompatibility::Standard,
        ),
        (
            format!("{base}/v1/chat/completions"),
            true,
            ProviderCompatibility::LlamaCpp,
        ),
        (
            format!("{base}/alternate/v1/chat/completions"),
            false,
            ProviderCompatibility::LlamaCpp,
        ),
        (
            "https://example.com/v1/chat/completions".to_owned(),
            true,
            ProviderCompatibility::LlamaCpp,
        ),
    ] {
        let p = Profile::new("x", &url, "fixture", keyed, 1000)
            .unwrap()
            .with_compatibility(compatibility);
        assert_eq!(probe_slots(&p), Err(ProviderError::InvalidProfile));
    }
    assert_eq!(
        listener.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

#[test]
fn capacity_probe_timeout_is_bounded_by_profile() {
    let (url, worker) = server(|mut stream| {
        assert!(read_get_headers(&mut stream).starts_with("GET /slots "));
        thread::sleep(Duration::from_millis(350));
    });
    let p = Profile::new("x", &url, "fixture", false, 100)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp);
    assert_eq!(probe_slots(&p), Err(ProviderError::Timeout));
    worker.join().unwrap();
}

#[test]
fn capacity_probe_tailnet_refuses_unverified_transport() {
    let p = Profile::new_with_tailscale_http(
        "x",
        "http://100.64.0.1:8001/v1/chat/completions",
        "fixture",
        false,
        100,
        true,
    )
    .unwrap()
    .with_compatibility(ProviderCompatibility::LlamaCpp);
    // On builds unable to establish the approved route, the probe cannot
    // make HTTP requests. Do not attempt network activity against a real IP in
    // this test: only assert the unsupported platform's fixed error.
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    assert_eq!(probe_slots(&p), Err(ProviderError::TailnetUnsupported));
    #[cfg(any(target_os = "macos", target_os = "windows"))]
    assert!(p.uses_tailscale_http());
}

#[test]
fn tuned_scopes_intersect_exact_actions_and_discard_reasoning() {
    use serde_json::json;
    let (url, worker) = server(|mut stream| {
        let (_, body) = request(&mut stream);
        assert_eq!(body["temperature"], json!(0.1));
        assert_eq!(body["max_tokens"], 512);
        assert_eq!(body["chat_template_kwargs"]["enable_thinking"], true);
        assert_eq!(body["reasoning_budget_tokens"], 256);
        let branches = body["response_format"]["json_schema"]["schema"]["anyOf"]
            .as_array()
            .unwrap();
        assert_eq!(branches.len(), 3);
        assert!(branches.iter().all(|b| {
            let required = b["required"].as_array().unwrap();
            required.contains(&json!("speech")) && required.contains(&json!("speech_intent"))
        })); // wait + rest + guard; each with required speech.
        assert!(branches.iter().all(|b| b["additionalProperties"] == false));
        let social: Vec<_> = branches
            .iter()
            .filter(|b| b["properties"]["action"]["enum"] == json!(["social"]))
            .collect();
        assert_eq!(social.len(), 1);
        assert!(social
            .iter()
            .all(|b| b["properties"]["choice"]["enum"] == json!(["guard"])));
        assert!(!body["response_format"].to_string().contains("care"));
        respond(&mut stream, "200 OK", &json!({"choices":[{"message":{"content":"{\"action\":\"social\",\"choice\":\"guard\"}", "reasoning_content":"PRIVATE_CANARY"},"finish_reason":"stop"}]}).to_string());
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp);
    let tuning = RequestTuning {
        temperature: 0.1,
        enable_thinking: true,
        reasoning_budget: Some(256),
        available_proposals: Some(vec![
            json!({"action":"rest"}),
            json!({"kind":"social","choice":"guard"}),
            json!({"action":"civilization","choice":"trade"}),
            json!({"action":"social","choice":"care","extra":true}),
        ]),
    };
    let result = complete_for_scope_before_observed_tuned(
        &profile,
        ProposalScope::DialogueChronicleResident,
        "choose",
        "{}",
        512,
        Instant::now() + Duration::from_secs(2),
        &tuning,
        |_| {},
    )
    .unwrap();
    assert_eq!(result.content, r#"{"action":"social","choice":"guard"}"#);
    assert!(result.reasoning_present);
    worker.join().unwrap();
}

#[test]
fn tuned_standard_has_no_unverified_reasoning_fields_and_truncation_is_not_success() {
    use serde_json::json;
    let (url, worker) = server(|mut stream| {
        let (_, body) = request(&mut stream);
        assert_eq!(body["temperature"], json!(0.7));
        assert_eq!(body["max_tokens"], 512);
        for forbidden in [
            "chat_template_kwargs",
            "reasoning_budget_tokens",
            "response_format",
        ] {
            assert!(body.get(forbidden).is_none());
        }
        respond(&mut stream,"200 OK",&json!({"choices":[{"message":{"content":"{\"action\":\"wait\"}","reasoning_content":"PRIVATE_CANARY"},"finish_reason":"length"}]}).to_string());
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000).unwrap();
    let tuning = RequestTuning {
        temperature: 0.7,
        enable_thinking: true,
        reasoning_budget: Some(256),
        available_proposals: Some(vec![]),
    };
    assert!(matches!(
        complete_for_scope_before_observed_tuned(
            &profile,
            ProposalScope::ChronicleTribe,
            "choose",
            "{}",
            512,
            Instant::now() + Duration::from_secs(2),
            &tuning,
            |_| {}
        ),
        Err(ProviderError::ResponseTruncated)
    ));
    worker.join().unwrap();
}

#[test]
fn tuned_invalid_options_or_expired_deadline_never_open_socket() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    listener.set_nonblocking(true).unwrap();
    let profile = Profile::new(
        "fixture",
        &format!(
            "http://{}/v1/chat/completions",
            listener.local_addr().unwrap()
        ),
        "fixture",
        false,
        2_000,
    )
    .unwrap()
    .with_compatibility(ProviderCompatibility::LlamaCpp);
    for (temp, thinking, budget, tokens) in [
        (0.8, false, None, 128),
        (f64::NAN, false, None, 128),
        (0.1, false, Some(1), 512),
        (0.1, true, Some(385), 512),
        (0.1, true, Some(0), 512),
        (0.1, false, None, 513),
    ] {
        let tuning = RequestTuning {
            temperature: temp,
            enable_thinking: thinking,
            reasoning_budget: budget,
            available_proposals: None,
        };
        assert!(matches!(
            complete_for_scope_before_observed_tuned(
                &profile,
                ProposalScope::Tribe,
                "choose",
                "{}",
                tokens,
                Instant::now() + Duration::from_secs(1),
                &tuning,
                |_| panic!("invalid preflight")
            ),
            Err(ProviderError::InvalidRequest)
        ));
    }
    let tuning = RequestTuning {
        temperature: 0.0,
        enable_thinking: false,
        reasoning_budget: None,
        available_proposals: None,
    };
    assert!(matches!(
        complete_for_scope_before_observed_tuned(
            &profile,
            ProposalScope::Tribe,
            "choose",
            "{}",
            128,
            Instant::now(),
            &tuning,
            |_| panic!("expired preflight")
        ),
        Err(ProviderError::Timeout)
    ));
    assert!(matches!(listener.accept(),Err(err) if err.kind()==std::io::ErrorKind::WouldBlock));
}

#[test]
fn tuned_deadline_is_host_bound_not_legacy_profile_timeout() {
    let (url, worker) = server(|mut stream| {
        request(&mut stream);
        thread::sleep(Duration::from_millis(250));
        let _ = stream.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", REPLY.len(), REPLY).as_bytes());
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 100).unwrap();
    let tuning = RequestTuning {
        temperature: 0.0,
        enable_thinking: false,
        reasoning_budget: None,
        available_proposals: None,
    };
    let result = complete_for_scope_before_observed_tuned(
        &profile,
        ProposalScope::Tribe,
        "choose",
        "{}",
        128,
        Instant::now() + Duration::from_secs(2),
        &tuning,
        |_| {},
    );
    worker.join().unwrap();
    assert!(
        result.is_ok(),
        "a tuned host-authorized deadline must not silently inherit the old 100ms timeout"
    );
}

#[test]
fn tuned_reported_completion_over_budget_cannot_become_proposal() {
    use serde_json::json;
    let (url, worker) = server(|mut stream| {
        let (_, body) = request(&mut stream);
        assert_eq!(body["max_tokens"], 512);
        respond(&mut stream,"200 OK",&json!({"choices":[{"message":{"content":"{\"action\":\"wait\"}","reasoning_content":"PRIVATE"},"finish_reason":"stop"}],"usage":{"prompt_tokens":20,"completion_tokens":513,"total_tokens":533}}).to_string());
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000).unwrap();
    let tuning = RequestTuning {
        temperature: 0.0,
        enable_thinking: false,
        reasoning_budget: None,
        available_proposals: None,
    };
    let result = complete_for_scope_before_observed_tuned(
        &profile,
        ProposalScope::Tribe,
        "choose",
        "{}",
        512,
        Instant::now() + Duration::from_secs(2),
        &tuning,
        |_| {},
    );
    worker.join().unwrap();
    assert_eq!(
        result.err(),
        Some(ProviderError::OutputBudgetExceeded {
            prompt_tokens: Some(20),
            completion_tokens: 513,
            total_tokens: Some(533)
        })
    );
}

#[test]
fn meeting_tuned_trade_only_mask_is_serialized_without_static_agreements() {
    use serde_json::json;
    let response = json!({
        "action":"wait",
        "meeting_intent":"propose",
        "proposal":"trade:wood:10:food:5",
        "speech":"Exchange timber for food."
    })
    .to_string();
    let expected = response.clone();
    let (url, worker) = server(move |mut stream| {
        let (_, body) = request(&mut stream);
        let branches = body["response_format"]["json_schema"]["schema"]["anyOf"]
            .as_array()
            .unwrap();
        assert_eq!(branches.len(), 1);
        let branch = &branches[0];
        assert_eq!(branch["additionalProperties"], false);
        assert_eq!(
            branch["required"],
            json!(["action", "meeting_intent", "proposal", "speech"])
        );
        assert_eq!(branch["properties"]["action"]["enum"], json!(["wait"]));
        assert_eq!(
            branch["properties"]["meeting_intent"]["enum"],
            json!(["propose"])
        );
        assert_eq!(
            branch["properties"]["proposal"]["enum"],
            json!(["trade:wood:10:food:5"])
        );
        respond(
            &mut stream,
            "200 OK",
            &json!({"choices":[{"message":{"content":response},"finish_reason":"stop"}]})
                .to_string(),
        );
    });
    let profile = Profile::new("fixture", &url, "fixture", false, 2_000)
        .unwrap()
        .with_compatibility(ProviderCompatibility::LlamaCpp);
    let tuning = RequestTuning {
        temperature: 0.0,
        enable_thinking: false,
        reasoning_budget: None,
        available_proposals: Some(vec![
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:wood:10:food:5"}),
            json!({"action":"wait","meeting_intent":"propose","proposal":"trade:wood:7:food:5"}),
        ]),
    };
    let result = complete_for_scope_before_observed_tuned(
        &profile,
        ProposalScope::Meeting,
        "choose",
        "{}",
        128,
        Instant::now() + Duration::from_secs(2),
        &tuning,
        |_| {},
    )
    .unwrap();
    assert_eq!(result.content, expected);
    worker.join().unwrap();
}

#[test]
fn meeting_tuned_empty_or_malformed_mask_refuses_transport() {
    use serde_json::json;
    // Listener never accepts: a rejected preflight must not touch the wire.
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    listener.set_nonblocking(true).unwrap();
    for compatibility in [
        ProviderCompatibility::LlamaCpp,
        ProviderCompatibility::Standard,
    ] {
        let profile = Profile::new(
            "fixture",
            &format!(
                "http://{}/v1/chat/completions",
                listener.local_addr().unwrap()
            ),
            "fixture",
            false,
            100,
        )
        .unwrap()
        .with_compatibility(compatibility);
        for mask in [
            vec![],
            vec![
                json!({"action":"wait"}),
                json!({"action":"wait","meeting_intent":"propose"}),
            ],
            vec![
                json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:99:wood:2"}),
                json!({"action":"wait","meeting_intent":"propose","proposal":"trade:food:2:food:5"}),
            ],
        ] {
            let tuning = RequestTuning {
                temperature: 0.0,
                enable_thinking: false,
                reasoning_budget: None,
                available_proposals: Some(mask),
            };
            assert_eq!(
                complete_for_scope_before_observed_tuned(
                    &profile,
                    ProposalScope::Meeting,
                    "choose",
                    "{}",
                    128,
                    Instant::now() + Duration::from_millis(100),
                    &tuning,
                    |_| {}
                )
                .err(),
                Some(ProviderError::InvalidRequest)
            );
            assert!(matches!(listener.accept(),Err(e) if e.kind()==std::io::ErrorKind::WouldBlock));
        }
    }
}
