//! Windows-only IP Helper + Winsock verification. No route modifications,
//! DNS, subprocesses, service discovery, credentials, or endpoint probes.
use super::valid_route_address;
use crate::ProviderError::{self, TailnetRouteUnverified as Unverified};
use socket2::{Domain, Protocol, SockAddr, Socket, Type};
use std::{
    io,
    net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpStream},
    os::windows::io::AsRawSocket,
    ptr,
    time::{Duration, Instant},
};
use windows_sys::{
    core::GUID,
    Win32::{
        NetworkManagement::{
            IpHelper::{
                GetBestInterfaceEx, GetBestRoute2, GetIfEntry2, GetIpInterfaceEntry,
                GetUnicastIpAddressEntry, IF_TYPE_PROP_VIRTUAL, MIB_IF_ROW2, MIB_IPFORWARD_ROW2,
                MIB_IPINTERFACE_ROW, MIB_UNICASTIPADDRESS_ROW,
            },
            Ndis::{IfOperStatusUp, NET_IF_ADMIN_STATUS_UP},
        },
        Networking::WinSock::{
            getsockopt, setsockopt, IpDadStatePreferred, AF_INET, AF_UNSPEC, IN_ADDR, IN_ADDR_0,
            IPPROTO_IP, IP_UNICAST_IF, SOCKADDR_IN, SOCKADDR_INET,
        },
    },
};

// Official Tailscale Windows Wintun identity:
// https://github.com/tailscale/tailscale/blob/main/tsconst/tsconst.go
// The upstream net/netmon/interfaces_windows.go also recognizes this GUID.
// A user-editable network connection Alias is never used as evidence.
const TAILSCALE_GUID: GUID = GUID::from_u128(0x37217669_42da_4657_a55b_0d995d328250);
const TAILSCALE_DESCRIPTION: &str = "Tailscale Tunnel";

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) struct VerifiedRoute {
    index: u32,
    luid: u64,
    source: Ipv4Addr,
    prefix: Ipv4Addr,
    prefix_len: u8,
    gateway: Ipv4Addr,
}

fn sockaddr(ip: Ipv4Addr) -> SOCKADDR_INET {
    SOCKADDR_INET {
        Ipv4: SOCKADDR_IN {
            sin_family: AF_INET,
            sin_port: 0,
            sin_addr: IN_ADDR {
                S_un: IN_ADDR_0 {
                    // Preserve the four wire-order bytes in the C struct.
                    S_addr: u32::from_ne_bytes(ip.octets()),
                },
            },
            sin_zero: [0; 8],
        },
    }
}

fn ipv4(address: &SOCKADDR_INET) -> Option<Ipv4Addr> {
    // SAFETY: SOCKADDR_INET lays all discriminants out at offset zero.
    // Read sin_addr only when the active family is IPv4.
    unsafe {
        (address.si_family == AF_INET)
            .then(|| Ipv4Addr::from(address.Ipv4.sin_addr.S_un.S_addr.to_ne_bytes()))
    }
}

fn gateway(address: &SOCKADDR_INET) -> Option<Ipv4Addr> {
    ipv4(address).or_else(|| {
        // SAFETY: The family is the common union field; Win32 can report
        // an absent next hop as AF_UNSPEC with an all-zero IPv4 address.
        unsafe {
            (address.si_family == AF_UNSPEC && address.Ipv4.sin_addr.S_un.S_addr == 0)
                .then_some(Ipv4Addr::UNSPECIFIED)
        }
    })
}

fn same_guid(a: GUID, b: GUID) -> bool {
    a.data1 == b.data1 && a.data2 == b.data2 && a.data3 == b.data3 && a.data4 == b.data4
}

fn exact_description(value: &[u16]) -> bool {
    value.split(|&unit| unit == 0).next().is_some_and(|prefix| {
        prefix
            .iter()
            .copied()
            .eq(TAILSCALE_DESCRIPTION.encode_utf16())
    })
}

fn best_route(
    index: u32,
    destination: &SOCKADDR_INET,
    source: Option<&SOCKADDR_INET>,
) -> Result<(MIB_IPFORWARD_ROW2, Ipv4Addr), ProviderError> {
    let mut row = MIB_IPFORWARD_ROW2::default();
    let mut best_source = SOCKADDR_INET::default();
    // SAFETY: Inputs live for the call, index was found by IP Helper, and
    // both outputs are writable Windows SDK structures. No socket is opened.
    let status = unsafe {
        GetBestRoute2(
            ptr::null(),
            index,
            source.map_or(ptr::null(), ptr::from_ref),
            destination,
            0,
            &mut row,
            &mut best_source,
        )
    };
    if status != 0 || row.InterfaceIndex != index || row.Loopback {
        return Err(Unverified);
    }
    let source = ipv4(&best_source).ok_or(Unverified)?;
    Ok((row, source))
}

pub(super) fn verified_route(dest: Ipv4Addr) -> Result<VerifiedRoute, ProviderError> {
    let destination = sockaddr(dest);
    let mut index = 0;
    // SAFETY: SOCKADDR_INET and SOCKADDR start with the same address family
    // as specified by Winsock; the actual value here is a SOCKADDR_IN.
    if unsafe { GetBestInterfaceEx(ptr::from_ref(&destination).cast(), &mut index) } != 0
        || !(1..=0x00ff_ffff).contains(&index)
    {
        return Err(Unverified);
    }

    let mut iface = MIB_IF_ROW2 {
        InterfaceIndex: index,
        ..Default::default()
    };
    // SAFETY: Windows fills this initialized row; index is the lookup key.
    if unsafe { GetIfEntry2(&mut iface) } != 0
        || iface.InterfaceIndex != index
        || iface.Type != IF_TYPE_PROP_VIRTUAL
        || iface.AdminStatus != NET_IF_ADMIN_STATUS_UP
        || iface.OperStatus != IfOperStatusUp
        || !same_guid(iface.InterfaceGuid, TAILSCALE_GUID)
        || !exact_description(&iface.Description)
    {
        return Err(Unverified);
    }
    // SAFETY: NET_LUID_LH.Value is the numeric representation of the LUID
    // returned by the Windows API, independent of the bitfield interpretation.
    let luid = unsafe { iface.InterfaceLuid.Value };
    let mut ip_iface = MIB_IPINTERFACE_ROW {
        Family: AF_INET,
        InterfaceIndex: index,
        InterfaceLuid: iface.InterfaceLuid,
        ..Default::default()
    };
    // SAFETY: The caller owns the initialized row and does not use it until
    // the API returns; Family and identity select this exact IPv4 interface.
    if unsafe { GetIpInterfaceEntry(&mut ip_iface) } != 0
        || ip_iface.InterfaceIndex != index
        || unsafe { ip_iface.InterfaceLuid.Value } != luid
        || !ip_iface.Connected
        || ip_iface.WeakHostSend
    {
        return Err(Unverified);
    }

    let (route, source) = best_route(index, &destination, None)?;
    let prefix_len = route.DestinationPrefix.PrefixLength;
    let prefix = ipv4(&route.DestinationPrefix.Prefix).ok_or(Unverified)?;
    let next = gateway(&route.NextHop).ok_or(Unverified)?;
    if unsafe { route.InterfaceLuid.Value } != luid
        || !valid_route_address(dest, source, prefix, prefix_len, next)
    {
        return Err(Unverified);
    }

    let source_address = sockaddr(source);
    let mut assigned = MIB_UNICASTIPADDRESS_ROW {
        Address: source_address,
        InterfaceIndex: index,
        InterfaceLuid: iface.InterfaceLuid,
        ..Default::default()
    };
    // SAFETY: initialized IPv4 address/adapter identify a single address row.
    if unsafe { GetUnicastIpAddressEntry(&mut assigned) } != 0
        || assigned.InterfaceIndex != index
        || unsafe { assigned.InterfaceLuid.Value } != luid
        || assigned.DadState != IpDadStatePreferred
        || assigned.SkipAsSource
        || ipv4(&assigned.Address) != Some(source)
    {
        return Err(Unverified);
    }

    let (constrained, actual) = best_route(index, &destination, Some(&source_address))?;
    if actual != source
        || unsafe { constrained.InterfaceLuid.Value } != luid
        || constrained.DestinationPrefix.PrefixLength != prefix_len
        || ipv4(&constrained.DestinationPrefix.Prefix) != Some(prefix)
        || gateway(&constrained.NextHop) != Some(next)
    {
        return Err(Unverified);
    }

    Ok(VerifiedRoute {
        index,
        luid,
        source,
        prefix,
        prefix_len,
        gateway: next,
    })
}

fn pin_outgoing_interface(socket: &Socket, index: u32) -> Result<(), ProviderError> {
    let descriptor = socket.as_raw_socket() as _;
    let mut actual = 0u32;
    let network_index = index.to_be();
    let mut length = size_of::<u32>() as i32;
    // Get uses host byte order; set uses network byte order, per IP_UNICAST_IF.
    // SAFETY: socket owns a live IPv4 descriptor, both option buffers are
    // four bytes and live throughout the synchronous Windows calls.
    if unsafe {
        setsockopt(
            descriptor,
            IPPROTO_IP,
            IP_UNICAST_IF,
            ptr::from_ref(&network_index).cast(),
            length,
        )
    } != 0
        || unsafe {
            getsockopt(
                descriptor,
                IPPROTO_IP,
                IP_UNICAST_IF,
                ptr::from_mut(&mut actual).cast(),
                &mut length,
            )
        } != 0
        || length != size_of::<u32>() as i32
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
    pin_outgoing_interface(&socket, verified.index)?;
    socket
        .bind(&SockAddr::from(SocketAddrV4::new(verified.source, 0)))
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
    if stream.local_addr().map(|s| s.ip()).ok() != Some(verified.source.into())
        || stream.peer_addr().ok() != Some(SocketAddr::V4(destination))
        || verified_route(*destination.ip())? != verified
    {
        return Err(Unverified);
    }
    Ok(stream)
}
