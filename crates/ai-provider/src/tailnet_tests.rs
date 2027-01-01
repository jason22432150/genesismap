use super::*;
use crate::{delete_api_key, has_api_key, store_api_key, Profile, MAX_HTTP_RESPONSE};
use std::{
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    thread,
    time::{Duration, Instant},
};

fn new_profile(endpoint: &str, key: bool, opt_in: bool) -> Result<Profile, ProviderError> {
    Profile::new_with_tailscale_http("private", endpoint, "fixture-only", key, 2_000, opt_in)
}

#[test]
fn only_explicit_canonical_keyless_tailnet_literal_origin_and_path() {
    const URL: &str = "http://100.64.0.1:11434/v1/chat/completions";
    let accepted = new_profile(URL, false, true).unwrap();
    assert!(accepted.uses_tailscale_http());
    assert!(!accepted.uses_api_key());
    assert_eq!(accepted.endpoint(), URL);
    assert!(matches!(
        new_profile(URL, false, false),
        Err(ProviderError::InvalidProfile)
    ));
    assert!(matches!(
        new_profile(URL, true, true),
        Err(ProviderError::InvalidProfile)
    ));
    for url in [
        "http://100.127.255.254/v1/chat/completions",
        "http://100.66.11.22:80/v1/chat/completions",
    ] {
        assert!(new_profile(url, false, true).is_ok());
    }
    for url in [
        "http://100.63.255.254:11434/v1/chat/completions",
        "http://100.128.0.1:11434/v1/chat/completions",
        "http://127.0.0.1:11434/v1/chat/completions",
        "http://10.2.3.4:11434/v1/chat/completions",
        "http://private.example:11434/v1/chat/completions",
        "http://[fd7a:115c:a1e0::1]:11434/v1/chat/completions",
        "http://100.64.1:11434/v1/chat/completions",
        "http://100.064.0.1:11434/v1/chat/completions",
        "http://0x64400001:11434/v1/chat/completions",
        "http://%31%30%30.64.0.1:11434/v1/chat/completions",
        "http://100.64.0.1:011434/v1/chat/completions",
        "http://100.64.0.1:0/v1/chat/completions",
        "http://100.64.0.1:/v1/chat/completions",
        "http://member:password@100.64.0.1:11434/v1/chat/completions",
        "http://100.64.0.1:11434/v1/chat/completions?token=fixture",
        "http://100.64.0.1:11434/v1/chat/completions#fixture",
        "http://100.64.0.1:11434/private/v1/chat/completions",
        "http://100.64.0.1:11434/../v1/chat/completions",
        "http://100.64.0.1:11434/v1/embeddings",
        "http://100.64.0.1:11434/v1/chat/completions/",
        "https://100.64.0.1:11434/v1/chat/completions",
    ] {
        assert!(
            matches!(
                new_profile(url, false, true),
                Err(ProviderError::InvalidProfile)
            ),
            "{url}"
        );
    }

    // Key-required public TLS and opt-in local HTTP semantics remain intact.
    let https = new_profile("https://provider.example/v1/chat/completions", true, false).unwrap();
    let loopback = new_profile("http://127.0.0.1:11434/v1/chat/completions", true, false).unwrap();
    for profile in [https, loopback] {
        assert!(profile.uses_api_key() && !profile.uses_tailscale_http());
        assert_eq!(profile.verify_tailscale_route(), Ok(()));
    }
}

#[test]
fn tailnet_metadata_never_enters_the_credential_vault() {
    let profile = new_profile("http://100.64.0.1:11434/v1/chat/completions", false, true).unwrap();
    assert_eq!(has_api_key(&profile), Err(ProviderError::InvalidProfile));
    assert_eq!(
        store_api_key(&profile, "synthetic-test-not-a-key"),
        Err(ProviderError::InvalidProfile)
    );
    assert_eq!(delete_api_key(&profile), Err(ProviderError::InvalidProfile));
    let reply = crate::complete_inner(
        &profile,
        "Choose a game action",
        "{}",
        16,
        Some("synthetic-test-not-a-key"),
        None,
        crate::attempt_deadline(&profile, None),
    );
    assert!(matches!(reply, Err(ProviderError::InvalidProfile)));
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
#[test]
fn unsupported_platform_never_reaches_network_or_falls_back() {
    let profile = new_profile("http://100.64.0.1:11434/v1/chat/completions", false, true).unwrap();
    let expected = ProviderError::TailnetUnsupported;
    assert_eq!(profile.verify_tailscale_route(), Err(expected));
    assert!(
        matches!(crate::complete(&profile, "Choose a game action", "{}", 16), Err(error) if error == expected)
    );
    assert_eq!(expected.kind(), "tailnet_unsupported");
    assert!(!expected.to_string().contains(profile.endpoint()));
}

#[test]
fn ordinary_and_default_routes_do_not_pass_tailnet_address_checks() {
    let destination = Ipv4Addr::new(100, 66, 0, 17);
    let source = Ipv4Addr::new(100, 101, 7, 42);
    let net = Ipv4Addr::new(100, 64, 0, 0);
    let none = Ipv4Addr::UNSPECIFIED;
    let quad100 = Ipv4Addr::new(100, 100, 100, 100);
    assert!(valid_route_address(
        destination,
        source,
        destination,
        32,
        none
    ));
    assert!(valid_route_address(destination, source, net, 10, quad100));
    assert!(valid_route_address(destination, source, net, 10, source));
    for (from, prefix, len, via) in [
        (source, none, 0, quad100),
        (source, net, 9, quad100),
        (source, net, 33, none),
        (source, Ipv4Addr::new(100, 98, 0, 18), 24, none),
        (source, Ipv4Addr::new(192, 168, 0, 0), 10, none),
        (source, net, 10, Ipv4Addr::new(192, 168, 0, 1)),
        (Ipv4Addr::LOCALHOST, net, 10, none),
        (destination, net, 10, none),
    ] {
        assert!(!valid_route_address(destination, from, prefix, len, via));
    }
}

#[test]
fn unverified_routes_never_invoke_the_connector_and_errors_hide_addresses() {
    let recorder = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    recorder.set_nonblocking(true).unwrap();
    let target = recorder.local_addr().unwrap();
    let denied = only_verified(
        || Err::<(), _>(ProviderError::TailnetRouteUnverified),
        |_| TcpStream::connect(target).map_err(|_| ProviderError::Unavailable),
    )
    .unwrap_err();
    assert_eq!(denied.kind(), "tailnet_route_unverified");
    assert!(!denied.to_string().contains(&target.to_string()));
    assert_eq!(
        recorder.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

fn mock(handler: impl FnOnce(TcpStream) + Send + 'static) -> (TcpStream, thread::JoinHandle<()>) {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let stream = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let join = thread::spawn(move || handler(listener.accept().unwrap().0));
    (stream, join)
}

fn read_request(stream: &mut TcpStream) -> (String, serde_json::Value) {
    stream
        .set_read_timeout(Some(Duration::from_secs(3)))
        .unwrap();
    let mut reader = BufReader::new(stream);
    let mut head = String::new();
    loop {
        let mut line = String::new();
        assert!(reader.read_line(&mut line).unwrap() > 0);
        head.push_str(&line);
        assert!(head.len() < 16_384);
        if line == "\r\n" {
            break;
        }
    }
    let declared = head
        .lines()
        .find_map(|line| {
            let (name, value) = line.split_once(':')?;
            name.eq_ignore_ascii_case("content-length")
                .then(|| value.trim().parse::<usize>().ok())
                .flatten()
        })
        .unwrap();
    assert!(declared < 8_192);
    let mut body = vec![0u8; declared];
    reader.read_exact(&mut body).unwrap();
    (head, serde_json::from_slice(&body).unwrap())
}

const RESPONSE: &str =
    r#"{"choices":[{"message":{"role":"assistant","content":"wait"},"finish_reason":"stop"}]}"#;
const PRIVATE_HOST: &str = "100.64.0.1:11434"; // Host header for a loopback mock, not a dial target.

fn over_established_mock(stream: TcpStream) -> Result<Vec<u8>, ProviderError> {
    exchange(
        stream,
        PRIVATE_HOST,
        br#"{"model":"fixture","stream":false,"messages":[{"role":"user","content":"local game observation"}]}"#.to_vec(),
        Instant::now() + Duration::from_secs(3),
    )
}

#[test]
fn existing_verified_stream_sends_exact_post_without_credentials() {
    // This exercises only HTTP framing over an already connected socket.
    // Production can only obtain that socket through its fixed platform guard.
    let (socket, worker) = mock(|mut incoming| {
        let (head, body) = read_request(&mut incoming);
        assert!(head.starts_with("POST /v1/chat/completions HTTP/1.1\r\n"));
        assert!(head
            .to_ascii_lowercase()
            .contains(&format!("host: {PRIVATE_HOST}")));
        assert!(!head.to_ascii_lowercase().contains("authorization"));
        assert!(!head.to_ascii_lowercase().contains("cookie"));
        assert!(!head.to_ascii_lowercase().contains("proxy-"));
        assert_eq!(body["stream"], false);
        assert_eq!(body["messages"][0]["content"], "local game observation");
        write!(
            incoming,
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{RESPONSE}",
            RESPONSE.len()
        )
        .unwrap();
    });
    let raw = over_established_mock(socket).unwrap();
    worker.join().unwrap();
    assert_eq!(crate::decode_response(raw, None).unwrap().content, "wait");
}

#[test]
fn verified_stream_redirect_tool_reply_and_oversize_remain_denied() {
    let redirect = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    redirect.set_nonblocking(true).unwrap();
    let elsewhere = redirect.local_addr().unwrap();
    let (socket, worker) = mock(move |mut incoming| {
        read_request(&mut incoming);
        write!(incoming, "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://{elsewhere}/never\r\nContent-Length: 0\r\n\r\n").unwrap();
    });
    assert_eq!(over_established_mock(socket), Err(ProviderError::Redirect));
    worker.join().unwrap();
    assert_eq!(
        redirect.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );

    let (socket, worker) = mock(|mut incoming| {
        read_request(&mut incoming);
        write!(
            incoming,
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n",
            MAX_HTTP_RESPONSE + 1
        )
        .unwrap();
    });
    assert_eq!(
        over_established_mock(socket),
        Err(ProviderError::ResponseTooLarge)
    );
    worker.join().unwrap();
    let (socket, worker) = mock(|mut incoming| {
        read_request(&mut incoming);
        incoming
            .write_all(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
            .unwrap();
        let data = vec![b'x'; 16 * 1024];
        for _ in 0..9 {
            if incoming
                .write_all(b"4000\r\n")
                .and_then(|_| incoming.write_all(&data))
                .and_then(|_| incoming.write_all(b"\r\n"))
                .is_err()
            {
                break;
            }
        }
        let _ = incoming.write_all(b"0\r\n\r\n");
    });
    assert_eq!(
        over_established_mock(socket),
        Err(ProviderError::ResponseTooLarge)
    );
    worker.join().unwrap();

    let (socket, worker) = mock(|mut incoming| {
        read_request(&mut incoming);
        let response =
            r#"{"choices":[{"message":{"role":"assistant","content":"wait","tool_calls":[{}]}}]}"#;
        write!(
            incoming,
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{response}",
            response.len()
        )
        .unwrap();
    });
    let raw = over_established_mock(socket).unwrap();
    worker.join().unwrap();
    assert!(matches!(
        crate::decode_response(raw, None),
        Err(ProviderError::InvalidResponse)
    ));
}

#[test]
fn one_tailnet_deadline_bounds_stalled_response_frames() {
    let (socket, worker) = mock(|mut incoming| {
        read_request(&mut incoming);
        let _ = incoming.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nx");
        thread::sleep(Duration::from_millis(500));
    });
    assert_eq!(
        exchange(
            socket,
            PRIVATE_HOST,
            b"{}".to_vec(),
            Instant::now() + Duration::from_millis(180),
        ),
        Err(ProviderError::Timeout)
    );
    worker.join().unwrap();
}

#[test]
fn existing_verified_stream_gets_only_fixed_catalog_and_capacity_paths() {
    for (kind, path) in [
        (RequestKind::Models, "/v1/models"),
        (RequestKind::Slots, "/slots"),
    ] {
        let (socket, worker) = mock(move |mut incoming| {
            incoming
                .set_read_timeout(Some(Duration::from_secs(2)))
                .unwrap();
            let mut head = Vec::new();
            let mut byte = [0u8];
            while !head.ends_with(b"\r\n\r\n") {
                incoming.read_exact(&mut byte).unwrap();
                head.push(byte[0]);
                assert!(head.len() <= 16_384);
            }
            let heads = String::from_utf8(head).unwrap();
            assert!(heads.starts_with(&format!("GET {path} HTTP/1.1\r\n")));
            assert!(heads
                .to_ascii_lowercase()
                .contains(&format!("host: {PRIVATE_HOST}")));
            assert!(!heads.to_ascii_lowercase().contains("authorization"));
            assert!(!heads.to_ascii_lowercase().contains("cookie"));
            incoming
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n[]")
                .unwrap();
        });
        let result = exchange_inner(
            socket,
            PRIVATE_HOST,
            kind,
            Instant::now() + Duration::from_secs(3),
        );
        worker.join().unwrap();
        assert_eq!(result.unwrap(), b"[]");
    }
}
