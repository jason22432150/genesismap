//! Explicit credential-free HTTP over an already verified native Tailnet.
//! Numeric address validation is necessary but never a trust decision.
use crate::ProviderError;
use reqwest::Url;
use std::{
    net::{Ipv4Addr, SocketAddrV4},
    time::Instant,
};

const PATH: &str = "/v1/chat/completions";

#[cfg(target_os = "windows")]
#[path = "tailnet_windows.rs"]
mod platform;

#[cfg(target_os = "macos")]
#[path = "tailnet_macos.rs"]
mod platform;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) struct Target(SocketAddrV4);

impl Target {
    pub(super) fn parse(raw: &str, url: &Url) -> Option<Self> {
        // The WHATWG parser normalizes hex/octal/short IPv4, dot segments,
        // and a few path spellings. Require the original to be unambiguous.
        let without_scheme = raw.strip_prefix("http://")?;
        let authority = without_scheme.strip_suffix(PATH)?;
        let (host, raw_port) = if let Some((host, port)) = authority.split_once(':') {
            (host, Some(port))
        } else {
            (authority, None)
        };
        let ip: Ipv4Addr = host.parse().ok()?;
        let port = match raw_port {
            Some(value) => {
                let port = value.parse::<u16>().ok()?;
                if value != port.to_string() || port == 0 {
                    return None;
                }
                port
            }
            None => 80,
        };
        (contains(ip)
            && host == ip.to_string()
            && url.scheme() == "http"
            && url.host_str() == Some(host)
            && url.port_or_known_default() == Some(port)
            && url.path() == PATH)
            .then_some(Self(SocketAddrV4::new(ip, port)))
    }
}

fn contains(ip: Ipv4Addr) -> bool {
    let [first, second, _, _] = ip.octets();
    first == 100 && (64..=127).contains(&second)
}

#[cfg(target_os = "windows")]
pub(super) fn verify(target: Target) -> Result<(), ProviderError> {
    platform::verified_route(*target.0.ip()).map(|_| ())
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
pub(super) fn verify(_: Target) -> Result<(), ProviderError> {
    Err(ProviderError::TailnetUnsupported)
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
pub(super) fn request(_: Target, _: Vec<u8>, _: Instant) -> Result<Vec<u8>, ProviderError> {
    Err(ProviderError::TailnetUnsupported)
}

#[cfg(target_os = "windows")]
pub(super) fn request(
    target: Target,
    payload: Vec<u8>,
    deadline: Instant,
) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip()),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange(stream, &target.0.to_string(), payload, deadline)
        },
    )
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
pub(super) fn request_models(_: Target, _: Instant) -> Result<Vec<u8>, ProviderError> {
    Err(ProviderError::TailnetUnsupported)
}

#[cfg(target_os = "windows")]
pub(super) fn request_models(target: Target, deadline: Instant) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip()),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange_inner(stream, &target.0.to_string(), RequestKind::Models, deadline)
        },
    )
}

#[cfg(target_os = "macos")]
pub(super) fn verify(target: Target) -> Result<(), ProviderError> {
    platform::verified_route(
        *target.0.ip(),
        Instant::now() + std::time::Duration::from_secs(5),
    )
    .map(|_| ())
}

#[cfg(target_os = "macos")]
pub(super) fn request(
    target: Target,
    payload: Vec<u8>,
    deadline: Instant,
) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip(), deadline),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange(stream, &target.0.to_string(), payload, deadline)
        },
    )
}

#[cfg(target_os = "macos")]
pub(super) fn request_models(target: Target, deadline: Instant) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip(), deadline),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange_inner(stream, &target.0.to_string(), RequestKind::Models, deadline)
        },
    )
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
pub(super) fn request_slots(_: Target, _: Instant) -> Result<Vec<u8>, ProviderError> {
    Err(ProviderError::TailnetUnsupported)
}

#[cfg(target_os = "windows")]
pub(super) fn request_slots(target: Target, deadline: Instant) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip()),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange_inner(stream, &target.0.to_string(), RequestKind::Slots, deadline)
        },
    )
}

#[cfg(target_os = "macos")]
pub(super) fn request_slots(target: Target, deadline: Instant) -> Result<Vec<u8>, ProviderError> {
    only_verified(
        || platform::verified_route(*target.0.ip(), deadline),
        |route| {
            let stream = platform::connect(route, target.0, deadline)?;
            exchange_inner(stream, &target.0.to_string(), RequestKind::Slots, deadline)
        },
    )
}

// The production caller is fixed above, never selectable from a Profile or
// test flag. Failure to establish route identity never attempts a socket.
#[cfg(any(target_os = "windows", target_os = "macos", test))]
fn only_verified<T, R>(
    verifier: impl FnOnce() -> Result<T, ProviderError>,
    exchange: impl FnOnce(T) -> Result<R, ProviderError>,
) -> Result<R, ProviderError> {
    exchange(verifier()?)
}

#[cfg(any(target_os = "windows", target_os = "macos", test))]
fn valid_route_address(
    destination: Ipv4Addr,
    source: Ipv4Addr,
    prefix: Ipv4Addr,
    prefix_len: u8,
    next_hop: Ipv4Addr,
) -> bool {
    // Do not allow a default route through a Tailnet exit node. A route
    // must have a prefix inside the node-address block itself and be
    // directly attached to the selected tunnel interface.
    if !(10..=32).contains(&prefix_len)
        || !contains(destination)
        || !contains(source)
        || !contains(prefix)
        || destination == source
        // Tailscale uses its documented synthetic gateway for aggregate
        // Windows routes; single node routes are on-link.
        || !(next_hop.is_unspecified() || next_hop == source
            || next_hop == Ipv4Addr::new(100, 100, 100, 100))
    {
        return false;
    }
    let mask = u32::MAX << (32 - prefix_len);
    u32::from(prefix) & mask == u32::from(destination) & mask
}

// Standard Hyper HTTP/1.1 over the single verified connected stream: no
// HTTP Client connector, DNS, environment proxies, retries, or redirects.
#[cfg(any(target_os = "windows", target_os = "macos", test))]
fn exchange(
    stream: std::net::TcpStream,
    host: &str,
    payload: Vec<u8>,
    deadline: std::time::Instant,
) -> Result<Vec<u8>, ProviderError> {
    exchange_inner(stream, host, RequestKind::Chat(payload), deadline)
}

#[cfg(any(target_os = "windows", target_os = "macos", test))]
enum RequestKind {
    Chat(Vec<u8>),
    Models,
    Slots,
}

#[cfg(any(target_os = "windows", target_os = "macos", test))]
fn exchange_inner(
    stream: std::net::TcpStream,
    host: &str,
    kind: RequestKind,
    deadline: std::time::Instant,
) -> Result<Vec<u8>, ProviderError> {
    use crate::MAX_HTTP_RESPONSE;
    use bytes::Bytes;
    use http_body_util::{BodyExt, Full};
    use hyper::{body::Body, client::conn::http1, header, Request};
    use hyper_util::rt::TokioIo;
    use ProviderError as E;

    // The std Windows socket was made nonblocking only by the verified
    // connector; set again to keep this lower-level function a safe boundary.
    stream.set_nonblocking(true).map_err(|_| E::Unavailable)?;
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_io()
        .enable_time()
        .build()
        .map_err(|_| E::Unavailable)?;
    runtime.block_on(async {
        tokio::time::timeout_at(tokio::time::Instant::from_std(deadline), async {
            if std::time::Instant::now() >= deadline {
                return Err(E::Timeout);
            }
            let stream = tokio::net::TcpStream::from_std(stream).map_err(|_| E::Unavailable)?;
            let (mut sender, connection) = http1::Builder::new()
                .max_headers(64)
                .max_buf_size(16 * 1024)
                .handshake(TokioIo::new(stream))
                .await
                .map_err(|_| E::Unavailable)?;
            tokio::spawn(connection);
            let (builder, payload) = match kind {
                RequestKind::Chat(payload) => (
                    Request::post(PATH).header(header::CONTENT_TYPE, "application/json"),
                    payload,
                ),
                RequestKind::Models => (Request::get("/v1/models"), Vec::new()),
                RequestKind::Slots => (Request::get("/slots"), Vec::new()),
            };
            let request = builder
                .header(header::HOST, host)
                .header(header::ACCEPT, "application/json")
                .header(header::CONNECTION, "close")
                .body(Full::new(Bytes::from(payload)))
                .map_err(|_| E::InvalidRequest)?;
            let response = sender
                .send_request(request)
                .await
                .map_err(|_| E::Unavailable)?;
            if response.status().is_redirection() {
                return Err(E::Redirect);
            }
            if !response.status().is_success() {
                return Err(E::HttpStatus(response.status().as_u16()));
            }
            let mut body = response.into_body();
            if body
                .size_hint()
                .upper()
                .is_some_and(|n| n > MAX_HTTP_RESPONSE as u64)
            {
                return Err(E::ResponseTooLarge);
            }
            let mut out = Vec::new();
            while let Some(item) = body.frame().await {
                let frame = item.map_err(|_| E::Unavailable)?;
                let bytes = frame.into_data().map_err(|_| E::InvalidResponse)?;
                if bytes.len() > MAX_HTTP_RESPONSE - out.len() {
                    return Err(E::ResponseTooLarge);
                }
                out.extend_from_slice(&bytes);
            }
            Ok(out)
        })
        .await
        .map_err(|_| E::Timeout)?
    })
}

#[cfg(test)]
#[path = "tailnet_tests.rs"]
mod tests;
