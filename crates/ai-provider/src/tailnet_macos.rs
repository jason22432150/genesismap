//! Fail-closed macOS Standalone Tailscale Network Extension transport.
//! OS service identity (not its display name or utun prefix), active signed
//! system extension, exact source and peer route, and kernel IP_BOUND_IF.
use super::{contains, valid_route_address};
use crate::ProviderError::{self, TailnetRouteUnverified as Unverified};
use core_foundation::{
    array::CFArray,
    base::{CFType, CFTypeRef, TCFType},
    dictionary::CFDictionary,
    string::{CFString, CFStringRef},
    url::CFURL,
};
use security_framework::os::macos::code_signing::{Flags, SecRequirement, SecStaticCode};
use socket2::{Domain, Protocol, SockAddr, Socket, Type};
use std::{
    ffi::{c_void, CStr, CString},
    fs,
    io::{self, Read},
    net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpStream},
    os::unix::{fs::MetadataExt, io::AsRawFd},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    ptr,
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

const SUBTYPE: &str = "io.tailscale.ipn.macsys";
const EXTENSION: &str = "io.tailscale.ipn.macsys.network-extension";
const TEAM: &str = "W5364U7YZB";
const EXTENSIONS: &str = "/Library/SystemExtensions";
const MAX_TOOL_OUTPUT: u64 = 128 * 1024;

// Apple SystemConfiguration framework. All returned Copy/Create objects are
// retained exactly once; borrowed CF objects are retained before conversion.
#[link(name = "SystemConfiguration", kind = "framework")]
unsafe extern "C" {
    fn SCDynamicStoreCreate(
        allocator: *const c_void,
        name: CFStringRef,
        callout: *const c_void,
        context: *const c_void,
    ) -> CFTypeRef;
    fn SCDynamicStoreCopyKeyList(store: CFTypeRef, pattern: CFStringRef) -> CFTypeRef;
    fn SCDynamicStoreCopyValue(store: CFTypeRef, key: CFStringRef) -> CFTypeRef;
    fn SCNetworkConnectionCreateWithServiceID(
        allocator: *const c_void,
        service: CFStringRef,
        callout: *const c_void,
        context: *const c_void,
    ) -> CFTypeRef;
    fn SCNetworkConnectionGetStatus(connection: CFTypeRef) -> i32;
    fn SCNetworkConnectionCopyExtendedStatus(connection: CFTypeRef) -> CFTypeRef;
}

fn created(reference: CFTypeRef) -> Option<CFType> {
    (!reference.is_null()).then(|| {
        // SAFETY: only called with a newly retained object from Create/Copy.
        unsafe { CFType::wrap_under_create_rule(reference) }
    })
}

fn borrowed(reference: *const c_void) -> Option<CFType> {
    (!reference.is_null()).then(|| {
        // SAFETY: caller retains owning array/dictionary for this call.
        unsafe { CFType::wrap_under_get_rule(reference) }
    })
}

fn value(dict: &CFDictionary, key: &str) -> Option<CFType> {
    let key = CFString::new(key);
    let reference = dict.find(key.as_CFTypeRef())?;
    borrowed(*reference)
}

fn string(dict: &CFDictionary, key: &str) -> Option<String> {
    Some(value(dict, key)?.downcast::<CFString>()?.to_string())
}

fn array_values(array: &CFArray) -> impl Iterator<Item = CFType> + '_ {
    array.get_all_values().into_iter().filter_map(borrowed)
}

fn valid_service_id(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
}

fn valid_utun(s: &str) -> bool {
    s.strip_prefix("utun")
        .and_then(|n| n.parse::<u32>().ok().filter(|v| v.to_string() == n))
        .is_some()
}

fn active_official_extension(output: &str) -> bool {
    let matching: Vec<_> = output
        .lines()
        .filter(|line| line.split_whitespace().any(|t| t == EXTENSION))
        .collect();
    if matching.len() != 1 {
        return false;
    }
    let mut fields = matching[0].split_whitespace();
    fields.next() == Some("*")
        && fields.next() == Some("*")
        && fields.next() == Some(TEAM)
        && fields.next() == Some(EXTENSION)
        && matching[0].trim_end().ends_with("[activated enabled]")
}

// Fixed system executable, cleared environment, no shell, capped output and
// bounded wait in the same request deadline. Reject anomalous tool output.
fn system_output(program: &str, args: &[&str], deadline: Instant) -> Result<String, ProviderError> {
    let deadline = deadline.min(Instant::now() + Duration::from_secs(2));
    if deadline <= Instant::now() {
        return Err(ProviderError::Timeout);
    }
    let mut child = Command::new(program)
        .args(args)
        .env_clear()
        .env("LC_ALL", "C")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| Unverified)?;
    let mut pipe = child.stdout.take().ok_or(Unverified)?;
    let (tx, rx) = mpsc::sync_channel(1);
    thread::spawn(move || {
        let mut out = Vec::new();
        let read = (&mut pipe).take(MAX_TOOL_OUTPUT + 1).read_to_end(&mut out);
        let _ = tx.send(read.map(|_| out));
    });
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(5)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(Unverified);
            }
        }
    };
    let out = rx
        .recv_timeout(deadline.saturating_duration_since(Instant::now()))
        .map_err(|_| Unverified)?
        .map_err(|_| Unverified)?;
    if !status.success() || out.len() as u64 > MAX_TOOL_OUTPUT {
        return Err(Unverified);
    }
    String::from_utf8(out).map_err(|_| Unverified)
}

fn direct_route(
    output: &str,
    destination: Ipv4Addr,
    interface: &str,
    service_prefix: Ipv4Addr,
    service_prefix_len: u8,
) -> bool {
    let exactly = |key: &str, expected: &str| {
        let mut vals = output.lines().filter_map(|line| {
            line.split_once(':')
                .filter(|(k, _)| k.trim() == key)
                .map(|(_, v)| v.trim())
        });
        vals.next() == Some(expected) && vals.next().is_none()
    };
    let expected = destination.to_string();
    if !exactly("route to", &expected)
        || !exactly("interface", interface)
        || output.lines().any(|l| {
            l.split_once(':')
                .is_some_and(|(k, _)| k.trim() == "gateway")
        })
    {
        return false;
    }
    let mut flags = output.lines().filter_map(|l| {
        l.split_once(':')
            .filter(|(k, _)| k.trim() == "flags")
            .map(|(_, v)| v.trim())
    });
    let Some(flags_value) = flags
        .next()
        .and_then(|s| s.strip_prefix('<')?.strip_suffix('>'))
    else {
        return false;
    };
    if flags.next().is_some() {
        return false;
    }
    let flags: Vec<_> = flags_value.split(',').collect();
    if !flags.contains(&"UP")
        || flags.iter().any(|f| {
            matches!(
                *f,
                "GATEWAY" | "REJECT" | "BLACKHOLE" | "LOCAL" | "BROADCAST" | "MULTICAST"
            )
        })
    {
        return false;
    }
    if exactly("destination", &expected) && flags.contains(&"HOST") && flags.contains(&"IFSCOPE") {
        return true;
    }
    // A fresh official Tailscale session may expose its on-link cloning
    // network route before macOS creates a scoped per-peer host route.
    // Only accept the exact prefix/mask from the already verified signed
    // service, never a default, arbitrary network, gateway or other interface.
    // Socket connection still binds IP_BOUND_IF and verifies the route again.
    if !(10..32).contains(&service_prefix_len)
        || !contains(destination)
        || !contains(service_prefix)
        || !flags.contains(&"CLONING")
        || !flags.contains(&"STATIC")
        || flags
            .iter()
            .any(|f| !matches!(*f, "UP" | "DONE" | "CLONING" | "STATIC" | "IFSCOPE"))
    {
        return false;
    }
    let mask = u32::MAX << (32 - service_prefix_len);
    let prefix = u32::from(service_prefix);
    prefix & mask == prefix
        && u32::from(destination) & mask == prefix
        && exactly("destination", &service_prefix.to_string())
        && exactly("mask", &Ipv4Addr::from(mask).to_string())
}

fn root_directory(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| {
        m.is_dir() && !m.file_type().is_symlink() && m.uid() == 0 && m.mode() & 0o022 == 0
    })
}

// The installed (not just bundled) extension's signature must be Apple's
// Developer ID anchored to the official Team + exact extension identifier.
fn verify_extension(deadline: Instant) -> Result<PathBuf, ProviderError> {
    if !active_official_extension(&system_output(
        "/usr/bin/systemextensionsctl",
        &["list"],
        deadline,
    )?) {
        return Err(Unverified);
    }
    let base = Path::new(EXTENSIONS);
    if !root_directory(base) {
        return Err(Unverified);
    }
    let mut found = Vec::new();
    for entry in fs::read_dir(base).map_err(|_| Unverified)? {
        let entry = entry.map_err(|_| Unverified)?;
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        if !valid_service_id(name) {
            continue;
        }
        let parent = entry.path();
        let path = parent.join(format!("{EXTENSION}.systemextension"));
        if !path.exists() {
            continue;
        }
        if !root_directory(&parent) || !root_directory(&path) {
            return Err(Unverified);
        }
        found.push(path);
    }
    if found.len() != 1 {
        return Err(Unverified);
    }
    let path = found.pop().ok_or(Unverified)?;
    let url = CFURL::from_path(&path, true).ok_or(Unverified)?;
    let req: SecRequirement = format!("anchor apple generic and certificate leaf[subject.OU] = \"{TEAM}\" and identifier \"{EXTENSION}\"")
        .parse().map_err(|_| Unverified)?;
    let code = SecStaticCode::from_path(&url, Flags::NONE).map_err(|_| Unverified)?;
    code.check_validity(Flags::STRICT_VALIDATE | Flags::NO_NETWORK_ACCESS, &req)
        .map_err(|_| Unverified)?;
    if Instant::now() >= deadline {
        return Err(ProviderError::Timeout);
    }
    Ok(path)
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Service {
    id: String,
    interface: String,
    source: Ipv4Addr,
    prefix: Ipv4Addr,
    prefix_len: u8,
}

fn ipv4_service(id: String, ipv4: &CFDictionary, destination: Ipv4Addr) -> Option<Service> {
    let interface = string(ipv4, "InterfaceName")?;
    if !valid_utun(&interface) {
        return None;
    }
    let addresses = value(ipv4, "Addresses")?.downcast::<CFArray>()?;
    if addresses.len() != 1 {
        return None;
    }
    let source: Ipv4Addr = array_values(&addresses)
        .next()?
        .downcast::<CFString>()?
        .to_string()
        .parse()
        .ok()?;
    let router: Ipv4Addr = string(ipv4, "Router")?.parse().ok()?;
    if router != source || string(ipv4, "ServerAddress")? != "127.0.0.1" {
        return None;
    }
    let routes = value(ipv4, "AdditionalRoutes")?.downcast::<CFArray>()?;
    let mut best = None;
    for route in array_values(&routes) {
        let dict = route.downcast::<CFDictionary>()?;
        let prefix: Ipv4Addr = string(&dict, "DestinationAddress")?.parse().ok()?;
        let mask: Ipv4Addr = string(&dict, "SubnetMask")?.parse().ok()?;
        let mask = u32::from(mask);
        let plen = mask.leading_ones() as u8;
        if plen == 0 || mask != u32::MAX << (32 - plen) {
            continue;
        }
        // Specific, direct node routes only, never an exit-node default.
        if valid_route_address(destination, source, prefix, plen, router)
            && u32::from(prefix) & mask == u32::from(prefix)
            && best.is_none_or(|(_, old)| plen > old)
        {
            best = Some((prefix, plen));
        }
    }
    let (prefix, prefix_len) = best?;
    Some(Service {
        id,
        interface,
        source,
        prefix,
        prefix_len,
    })
}

fn service(destination: Ipv4Addr) -> Result<Service, ProviderError> {
    let name = CFString::new("GenesisMap Tailnet");
    // SAFETY: null allocator/callback/context are supported read-only arguments.
    let store = created(unsafe {
        SCDynamicStoreCreate(
            ptr::null(),
            name.as_concrete_TypeRef(),
            ptr::null(),
            ptr::null(),
        )
    })
    .ok_or(Unverified)?;
    let pattern = CFString::new("^Setup:/Network/Service/[^/]+/Interface$");
    let keys = created(unsafe {
        SCDynamicStoreCopyKeyList(store.as_CFTypeRef(), pattern.as_concrete_TypeRef())
    })
    .and_then(|a| a.downcast::<CFArray>())
    .ok_or(Unverified)?;
    let mut matched = Vec::new();
    for key in array_values(&keys) {
        let Some(key) = key.downcast::<CFString>() else {
            return Err(Unverified);
        };
        let text = key.to_string();
        let Some(id) = text
            .strip_prefix("Setup:/Network/Service/")
            .and_then(|s| s.strip_suffix("/Interface"))
            .filter(|s| valid_service_id(s))
        else {
            continue;
        };
        let Some(config) = created(unsafe {
            SCDynamicStoreCopyValue(store.as_CFTypeRef(), key.as_concrete_TypeRef())
        })
        .and_then(|v| v.downcast::<CFDictionary>()) else {
            continue;
        };
        if string(&config, "Type").as_deref() != Some("VPN")
            || string(&config, "SubType").as_deref() != Some(SUBTYPE)
        {
            continue;
        }
        let cfid = CFString::new(id);
        let connection = created(unsafe {
            SCNetworkConnectionCreateWithServiceID(
                ptr::null(),
                cfid.as_concrete_TypeRef(),
                ptr::null(),
                ptr::null(),
            )
        })
        .ok_or(Unverified)?;
        // kSCNetworkConnectionConnected == 2, never invoke Start/Stop.
        if unsafe { SCNetworkConnectionGetStatus(connection.as_CFTypeRef()) } != 2 {
            continue;
        }
        let extended =
            created(unsafe { SCNetworkConnectionCopyExtendedStatus(connection.as_CFTypeRef()) })
                .and_then(|v| v.downcast::<CFDictionary>())
                .ok_or(Unverified)?;
        let ipv4 = value(&extended, "IPv4")
            .and_then(|v| v.downcast::<CFDictionary>())
            .ok_or(Unverified)?;
        let verified = ipv4_service(id.to_owned(), &ipv4, destination).ok_or(Unverified)?;
        matched.push(verified);
    }
    if matched.len() == 1 {
        Ok(matched.pop().unwrap())
    } else {
        Err(Unverified)
    }
}

fn interface_index(service: &Service) -> Result<u32, ProviderError> {
    let name = CString::new(service.interface.as_str()).map_err(|_| Unverified)?;
    // SAFETY: a canonical NUL-terminated interface name.
    let index = unsafe { libc::if_nametoindex(name.as_ptr()) };
    if index == 0 {
        return Err(Unverified);
    }
    let mut raw = ptr::null_mut();
    // SAFETY: getifaddrs writes a list owned by this scope. RAII frees once.
    if unsafe { libc::getifaddrs(&mut raw) } != 0 || raw.is_null() {
        return Err(Unverified);
    }
    struct List(*mut libc::ifaddrs);
    impl Drop for List {
        fn drop(&mut self) {
            unsafe {
                libc::freeifaddrs(self.0);
            }
        }
    }
    let list = List(raw);
    let mut iface = list.0;
    let mut count = 0;
    while !iface.is_null() {
        // SAFETY: linked list entries and sockaddr records from getifaddrs.
        let data = unsafe { &*iface };
        if !data.ifa_addr.is_null() && unsafe { (*data.ifa_addr).sa_family } == libc::AF_INET as u8
        {
            let address = unsafe { &*data.ifa_addr.cast::<libc::sockaddr_in>() };
            if Ipv4Addr::from(address.sin_addr.s_addr.to_ne_bytes()) == service.source {
                let expected = !data.ifa_name.is_null()
                    && unsafe { CStr::from_ptr(data.ifa_name) }.to_bytes() == name.as_bytes()
                    && data.ifa_flags
                        & ((libc::IFF_UP | libc::IFF_RUNNING | libc::IFF_POINTOPOINT) as u32)
                        == (libc::IFF_UP | libc::IFF_RUNNING | libc::IFF_POINTOPOINT) as u32;
                if !expected {
                    return Err(Unverified);
                }
                count += 1;
            }
        }
        iface = data.ifa_next;
    }
    if count != 1 {
        return Err(Unverified);
    }
    Ok(index)
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct VerifiedRoute {
    service: Service,
    index: u32,
    extension: PathBuf,
}

pub(super) fn verified_route(
    destination: Ipv4Addr,
    deadline: Instant,
) -> Result<VerifiedRoute, ProviderError> {
    if !contains(destination) {
        return Err(Unverified);
    }
    let extension = verify_extension(deadline)?;
    let service = service(destination)?;
    let index = interface_index(&service)?;
    let destination_text = destination.to_string();
    let actual = system_output("/sbin/route", &["-n", "get", &destination_text], deadline)?;
    if !direct_route(
        &actual,
        destination,
        &service.interface,
        service.prefix,
        service.prefix_len,
    ) || Instant::now() >= deadline
    {
        return Err(Unverified);
    }
    Ok(VerifiedRoute {
        service,
        index,
        extension,
    })
}

fn pin(socket: &Socket, index: u32) -> Result<(), ProviderError> {
    let fd = socket.as_raw_fd();
    let mut actual: u32 = 0;
    let mut length = size_of::<u32>() as libc::socklen_t;
    // SAFETY: live IPv4 socket and correctly sized host-order integer buffers.
    if unsafe {
        libc::setsockopt(
            fd,
            libc::IPPROTO_IP,
            libc::IP_BOUND_IF,
            ptr::from_ref(&index).cast(),
            length,
        )
    } != 0
        || unsafe {
            libc::getsockopt(
                fd,
                libc::IPPROTO_IP,
                libc::IP_BOUND_IF,
                ptr::from_mut(&mut actual).cast(),
                &mut length,
            )
        } != 0
        || length != size_of::<u32>() as libc::socklen_t
        || actual != index
    {
        return Err(Unverified);
    }
    Ok(())
}

pub(super) fn connect(
    verified: VerifiedRoute,
    destination: SocketAddrV4,
    deadline: Instant,
) -> Result<TcpStream, ProviderError> {
    use ProviderError as E;
    let socket =
        Socket::new(Domain::IPV4, Type::STREAM, Some(Protocol::TCP)).map_err(|_| E::Unavailable)?;
    pin(&socket, verified.index)?;
    socket
        .bind(&SockAddr::from(SocketAddrV4::new(
            verified.service.source,
            0,
        )))
        .map_err(|_| Unverified)?;
    let limit = deadline
        .saturating_duration_since(Instant::now())
        .min(Duration::from_secs(5));
    if limit.is_zero() {
        return Err(E::Timeout);
    }
    socket
        .connect_timeout(&SockAddr::from(destination), limit)
        .map_err(|err| {
            if matches!(
                err.kind(),
                io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock
            ) {
                E::Timeout
            } else {
                E::Unavailable
            }
        })?;
    let stream: TcpStream = socket.into();
    if stream.local_addr().map(|s| s.ip()).ok() != Some(verified.service.source.into())
        || stream.peer_addr().ok() != Some(SocketAddr::V4(destination))
        || verified_route(*destination.ip(), deadline)? != verified
    {
        return Err(Unverified);
    }
    Ok(stream)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn accepts_only_active_official_extension() {
        let good = "*\t*\tW5364U7YZB\tio.tailscale.ipn.macsys.network-extension (1.0/1)\tTailscale Network Extension\t[activated enabled]";
        assert!(active_official_extension(good));
        for bad in [
            good.replace("W5364U7YZB", "FAKETEAM01"),
            good.replace("[activated enabled]", "[activated waiting for user]"),
            good.replace("*\t*", "*\t "),
            format!("{good}\n{good}"),
        ] {
            assert!(!active_official_extension(&bad));
        }
    }
    #[test]
    fn best_route_requires_exact_on_link_peer_and_interface() {
        let dest = "100.66.10.4".parse().unwrap();
        let good = "route to: 100.66.10.4\ndestination: 100.66.10.4\ninterface: utun5\nflags: <UP,HOST,DONE,IFSCOPE>\n";
        assert!(direct_route(good, dest, "utun5", dest, 32));
        for bad in [
            good.replace("utun5", "en0"),
            good.replace("HOST", "GATEWAY"),
            good.replace("100.66.10.4", "default"),
            format!("{good}gateway: 192.168.0.1\n"),
            format!("{good}interface: utun5\n"),
        ] {
            assert!(!direct_route(&bad, dest, "utun5", dest, 32));
        }
    }
    #[test]
    fn direct_aggregate_route_matches_the_official_service_prefix() {
        let dest = "100.66.10.4".parse().unwrap();
        let good = "route to: 100.66.10.4\ndestination: 100.64.0.0\nmask: 255.192.0.0\ninterface: utun5\nflags: <UP,DONE,CLONING,STATIC>\n";
        // The official VPN's /10 on-link cloning route can exist before its
        // per-peer host route is materialized by the kernel.
        let prefix = "100.64.0.0".parse().unwrap();
        assert!(direct_route(good, dest, "utun5", prefix, 10));
        assert!(!direct_route(good, dest, "utun5", dest, 32));
        assert!(!direct_route(good, dest, "utun5", prefix, 11));
        assert!(!direct_route(
            good,
            dest,
            "utun5",
            "100.80.0.0".parse().unwrap(),
            12
        ));
        for bad in [
            good.replace("utun5", "en0"),
            good.replace("destination: 100.64.0.0", "destination: default"),
            good.replace("mask: 255.192.0.0", "mask: 0.0.0.0"),
            good.replace("mask: 255.192.0.0", "mask: 255.224.0.0"),
            good.replace("STATIC", "GATEWAY"),
            good.replace("CLONING", "HOST"),
            good.replace("UP,DONE", "UP,BLACKHOLE"),
            format!("{good}gateway: 100.100.100.100\n"),
            format!("{good}mask: 255.192.0.0\n"),
            good.replace("route to: 100.66.10.4", "route to: 100.66.10.5"),
        ] {
            assert!(!direct_route(&bad, dest, "utun5", prefix, 10), "{bad}");
        }
    }
    // Explicit opt-in integration test. Only GET /v1/models; never infer, assign
    // an agent, touch credentials or alter a route. No private host committed.
    #[test]
    #[ignore = "requires a user-approved active Standalone Tailnet and catalog URL"]
    fn live_verified_catalog_only() {
        let url = std::env::var("GENESIS_MAC_TAILNET_TEST_URL").expect("set approved URL");
        let profile = crate::Profile::new_with_tailscale_http(
            "native-mac-catalog",
            &url,
            "unused-test-id",
            false,
            15_000,
            true,
        )
        .unwrap();
        assert_eq!(profile.verify_tailscale_route(), Ok(()));
        let catalog = crate::discover_models(&profile, None).unwrap();
        assert!(!catalog.is_empty());
        println!(
            "macOS signed-extension, bound-socket catalog GET: {} models",
            catalog.len()
        );
    }
    #[test]
    fn native_routes_require_exact_official_type_and_canonical_names() {
        assert!(valid_service_id("B51924B8-EA2D-4D0A-9833-FAB9F379870A"));
        assert!(!valid_service_id("anything\n"));
        assert!(valid_utun("utun4"));
        assert!(!valid_utun("utun04"));
        assert!(!valid_utun("en0"));
        assert!(!valid_utun("utun4\n"));
    }
}
