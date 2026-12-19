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
        complete_inner(&profile, "Choose action", "{}", 32, Some(SECRET)),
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
        complete_inner(&profile, "Choose action", "{}", 32, Some(SECRET)),
        Err(ProviderError::HttpStatus(401))
    ));
    worker.join().unwrap();

    for response in [
        format!(r#"{{"choices":[{{"message":{{"content":"{SECRET}"}}}}]}}"#),
        r#"{"choices":[{"message":{"content":"yes","tool_calls":[{"name":"ignored"}]}}]}"#
            .to_string(),
        r#"{"choices":[{"message":{"content":"unfinished"},"finish_reason":"length"}]}"#
            .to_string(),
    ] {
        let (url, worker) = server(move |mut stream| {
            request(&mut stream);
            respond(&mut stream, "200 OK", &response);
        });
        let profile = Profile::new("trader", &url, "fixture", true, 2_000).unwrap();
        assert!(matches!(
            complete_inner(&profile, "Choose action", "{}", 32, Some(SECRET)),
            Err(ProviderError::InvalidResponse)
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
