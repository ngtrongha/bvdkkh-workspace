use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::time::{Duration, Instant};
use tokio::sync::watch;

pub const SERVER_OFFLINE_GRACE: Duration = Duration::from_secs(12);
pub const LAN_DIRECT_PORT: u16 = 21129;
pub const LAN_DISCOVERY_PORT: u16 = 21119;

/// Strict hospital offline-LAN fence: ONLY `10.0.0.0/16` (and IPv4-mapped `::ffff:10.0.x.x`)
/// is permitted for unmediated LAN direct fallback.
pub fn is_allowed_lan_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_allowed_lan_v4(v4),
        IpAddr::V6(v6) => v6.to_ipv4_mapped().is_some_and(is_allowed_lan_v4),
    }
}

fn is_allowed_lan_v4(v4: Ipv4Addr) -> bool {
    let octets = v4.octets();
    octets[0] == 10 && octets[1] == 0
}

/// Returns true for private hospital LAN ranges (`10.0.0.0/8`, `172.16.0.0/12`,
/// `192.168.0.0/16`), link-local, and loopback (including IPv4-mapped IPv6).
pub fn is_private_lan_ip(ip: IpAddr) -> bool {
    is_private_or_loopback_ip(ip)
}

/// Parses a 4-part dotted-decimal IPv4 address strictly in base 10,
/// normalizing accidental leading zeros (e.g. `10.0.01.160` -> `10.0.1.160`).
fn parse_decimal_ipv4(raw: &str) -> Option<Ipv4Addr> {
    let mut parts = raw.split('.');
    let mut octets = [0u8; 4];
    for slot in &mut octets {
        let part = parts.next()?;
        if part.is_empty() || part.len() > 3 || !part.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        *slot = part.parse::<u8>().ok()?;
    }
    if parts.next().is_some() {
        return None;
    }
    Some(Ipv4Addr::from(octets))
}

/// Parses an internal IP or `IP:port` target string (e.g. `10.0.2.251`,
/// `10.0.01.160`, `10.0.2.251:21129`, `[::1]:21129`), returning `None` for
/// 9-digit device codes or invalid inputs.
pub fn parse_direct_ip_target(raw: &str, default_port: u16) -> Option<SocketAddr> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let effective_port = if default_port == 0 {
        LAN_DIRECT_PORT
    } else {
        default_port
    };
    if let Ok(sock) = trimmed.parse::<SocketAddr>() {
        return Some(sock);
    }
    if let Ok(ip) = trimmed.parse::<IpAddr>() {
        return Some(SocketAddr::new(ip, effective_port));
    }
    if let Some(v4) = parse_decimal_ipv4(trimmed) {
        return Some(SocketAddr::new(IpAddr::V4(v4), effective_port));
    }
    if let Some((host, port_str)) = trimmed.rsplit_once(':')
        && let (Some(v4), Ok(port)) = (parse_decimal_ipv4(host), port_str.parse::<u16>())
        && port >= 1
    {
        return Some(SocketAddr::new(IpAddr::V4(v4), port));
    }
    None
}

/// Checks if `ip` matches an empty whitelist (allow all) or any exact IP / IPv4 CIDR entry.
pub fn ip_matches_whitelist(ip: IpAddr, whitelist: &[String]) -> bool {
    if whitelist.is_empty() {
        return true;
    }
    let normalized_ip = match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map(IpAddr::V4).unwrap_or(ip),
        other => other,
    };
    for raw in whitelist {
        let entry = raw.trim();
        if entry.is_empty() {
            continue;
        }
        if let Ok(exact) = entry.parse::<IpAddr>() {
            if exact == normalized_ip {
                return true;
            }
            continue;
        }
        if let Some((net_str, prefix_str)) = entry.split_once('/')
            && let (Ok(IpAddr::V4(net)), Ok(prefix), IpAddr::V4(target)) = (
                net_str.trim().parse::<IpAddr>(),
                prefix_str.trim().parse::<u32>(),
                normalized_ip,
            )
            && prefix <= 32
        {
            let mask = if prefix == 0 {
                0u32
            } else {
                !0u32 << (32 - prefix)
            };
            if (u32::from(net) & mask) == (u32::from(target) & mask) {
                return true;
            }
        }
    }
    false
}

fn is_private_or_loopback_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => v4.is_private() || v4.is_loopback() || v4.is_link_local(),
        IpAddr::V6(v6) => v6
            .to_ipv4_mapped()
            .is_some_and(|v4| is_private_or_loopback_ip(IpAddr::V4(v4))),
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanDiscoveryMsg {
    pub cmd: String, // "ping" | "pong"
    pub device_code: String,
    pub hostname: String,
    pub port: u16,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub os: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiscoveredLanPeer {
    pub device_code: String,
    pub hostname: String,
    pub ip: String,
    pub port: u16,
    pub version: String,
    pub os: String,
}

/// Spawns a UDP LAN discovery responder on `0.0.0.0:port` (normally `LAN_DISCOVERY_PORT`).
pub fn spawn_lan_discovery_responder(
    device_code: String,
    hostname: String,
    host_port: u16,
    version: String,
    port: u16,
    shutdown_rx: watch::Receiver<bool>,
) -> std::io::Result<std::thread::JoinHandle<()>> {
    let socket = UdpSocket::bind(SocketAddr::from(([0, 0, 0, 0], port)))?;
    socket.set_read_timeout(Some(Duration::from_millis(250)))?;
    let os_name = std::env::consts::OS.to_string();

    std::thread::Builder::new()
        .name("bvdkkh-lan-discovery".into())
        .spawn(move || {
            let mut buf = [0u8; 2048];
            while !*shutdown_rx.borrow() {
                match socket.recv_from(&mut buf) {
                    Ok((len, src)) => {
                        if !is_private_or_loopback_ip(src.ip()) {
                            continue;
                        }
                        if let Ok(req) = serde_json::from_slice::<LanDiscoveryMsg>(&buf[..len])
                            && req.cmd == "ping"
                            && req.device_code != device_code
                        {
                            let reply = LanDiscoveryMsg {
                                cmd: "pong".to_string(),
                                device_code: device_code.clone(),
                                hostname: hostname.clone(),
                                port: host_port,
                                version: version.clone(),
                                os: os_name.clone(),
                            };
                            if let Ok(bytes) = serde_json::to_vec(&reply) {
                                let _ = socket.send_to(&bytes, src);
                            }
                        }
                    }
                    Err(ref e)
                        if e.kind() == std::io::ErrorKind::WouldBlock
                            || e.kind() == std::io::ErrorKind::TimedOut => {}
                    Err(_) => break,
                }
            }
        })
}

/// Computes the directed IPv4 broadcast address for `(ip, mask)`.
pub fn ipv4_directed_broadcast(ip: Ipv4Addr, mask: Ipv4Addr) -> Ipv4Addr {
    Ipv4Addr::from((u32::from(ip) & u32::from(mask)) | !u32::from(mask))
}

/// Enumerates directed IPv4 broadcast addresses of active non-loopback, non-APIPA
/// network adapters so UDP LAN discovery reaches physical subnets on multi-NIC Windows hosts.
#[cfg(windows)]
pub fn directed_ipv4_broadcast_addrs() -> Vec<Ipv4Addr> {
    use std::collections::HashSet;

    #[repr(C)]
    #[allow(non_snake_case)]
    struct MibIpAddrRow {
        dwAddr: u32,
        dwIndex: u32,
        dwMask: u32,
        dwBCastAddr: u32,
        dwReasmSize: u32,
        unused1: u16,
        wType: u16,
    }

    #[link(name = "iphlpapi")]
    unsafe extern "system" {
        fn GetIpAddrTable(p_ip_addr_table: *mut u8, pdw_size: *mut u32, border: i32) -> u32;
    }

    let mut size: u32 = 0;
    let first_rc = unsafe { GetIpAddrTable(std::ptr::null_mut(), &mut size, 0) };
    if size < 4 || (first_rc != 0 && first_rc != 122) {
        return Vec::new();
    }
    let mut buf = vec![0u8; size as usize];
    let rc = unsafe { GetIpAddrTable(buf.as_mut_ptr(), &mut size, 0) };
    if rc != 0 {
        return Vec::new();
    }
    let count = u32::from_ne_bytes([buf[0], buf[1], buf[2], buf[3]]) as usize;
    let row_size = std::mem::size_of::<MibIpAddrRow>();
    let avail = buf.len().saturating_sub(4) / row_size;
    let n = count.min(avail);

    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for i in 0..n {
        let off = 4 + i * row_size;
        let row = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(off) as *const MibIpAddrRow) };
        let ip = Ipv4Addr::from(u32::from_be(row.dwAddr));
        let mask = Ipv4Addr::from(u32::from_be(row.dwMask));
        if ip.is_loopback()
            || ip.is_unspecified()
            || ip.is_link_local()
            || mask == Ipv4Addr::UNSPECIFIED
        {
            continue;
        }
        let bcast = ipv4_directed_broadcast(ip, mask);
        if bcast != Ipv4Addr::BROADCAST && seen.insert(bcast) {
            out.push(bcast);
        }
    }
    out
}

#[cfg(not(windows))]
pub fn directed_ipv4_broadcast_addrs() -> Vec<Ipv4Addr> {
    Vec::new()
}

/// Broadcasts a UDP LAN discovery ping on `LAN_DISCOVERY_PORT` and collects responses.
pub fn scan_lan_peers(timeout: Duration) -> Vec<DiscoveredLanPeer> {
    scan_lan_peers_on_port(LAN_DISCOVERY_PORT, timeout, false)
}

/// Scans for LAN peers on a specific UDP port (supports loopback testing).
pub fn scan_lan_peers_on_port(
    port: u16,
    timeout: Duration,
    include_loopback: bool,
) -> Vec<DiscoveredLanPeer> {
    let Ok(socket) = UdpSocket::bind("0.0.0.0:0") else {
        return Vec::new();
    };
    let _ = socket.set_broadcast(true);
    let _ = socket.set_read_timeout(Some(Duration::from_millis(80)));

    let ping = LanDiscoveryMsg {
        cmd: "ping".to_string(),
        device_code: String::new(),
        hostname: String::new(),
        port: 0,
        version: env!("CARGO_PKG_VERSION").to_string(),
        os: std::env::consts::OS.to_string(),
    };
    let Ok(payload) = serde_json::to_vec(&ping) else {
        return Vec::new();
    };

    let _ = socket.send_to(&payload, SocketAddr::from(([255, 255, 255, 255], port)));
    for bcast in directed_ipv4_broadcast_addrs() {
        let _ = socket.send_to(&payload, SocketAddr::from((bcast, port)));
    }
    if include_loopback {
        let _ = socket.send_to(&payload, SocketAddr::from(([127, 0, 0, 1], port)));
    }

    let deadline = Instant::now() + timeout;
    let mut found: HashMap<String, DiscoveredLanPeer> = HashMap::new();
    let mut buf = [0u8; 2048];

    while Instant::now() < deadline {
        match socket.recv_from(&mut buf) {
            Ok((len, src)) => {
                if !is_private_or_loopback_ip(src.ip()) {
                    continue;
                }
                if let Ok(msg) = serde_json::from_slice::<LanDiscoveryMsg>(&buf[..len])
                    && msg.cmd == "pong"
                    && !msg.device_code.trim().is_empty()
                {
                    found.insert(
                        msg.device_code.clone(),
                        DiscoveredLanPeer {
                            device_code: msg.device_code,
                            hostname: msg.hostname,
                            ip: src.ip().to_string(),
                            port: msg.port,
                            version: msg.version,
                            os: msg.os,
                        },
                    );
                }
            }
            Err(ref e)
                if e.kind() == std::io::ErrorKind::WouldBlock
                    || e.kind() == std::io::ErrorKind::TimedOut => {}
            Err(_) => break,
        }
    }

    let mut peers: Vec<DiscoveredLanPeer> = found.into_values().collect();
    peers.sort_by(|a, b| {
        a.hostname
            .cmp(&b.hostname)
            .then_with(|| a.device_code.cmp(&b.device_code))
    });
    peers
}

/// Gate controlling when a Host opens its emergency `10.0.0.0/16` direct listener.
/// Only opens when `direct_server_enabled`, `!stop_service`, and the central server
/// has been continuously offline for at least `SERVER_OFFLINE_GRACE` (12s).
pub struct DirectServerGate {
    offline_since: Option<Instant>,
    grace: Duration,
}

impl Default for DirectServerGate {
    fn default() -> Self {
        Self::new(SERVER_OFFLINE_GRACE)
    }
}

impl DirectServerGate {
    pub fn new(grace: Duration) -> Self {
        Self {
            offline_since: None,
            grace,
        }
    }

    pub fn update_server_status(&mut self, server_online: bool, now: Instant) {
        if server_online {
            self.offline_since = None;
        } else if self.offline_since.is_none() {
            self.offline_since = Some(now);
        }
    }

    pub fn should_listen(
        &self,
        direct_server_enabled: bool,
        stop_service: bool,
        now: Instant,
    ) -> bool {
        if !direct_server_enabled || stop_service {
            return false;
        }
        self.offline_since
            .is_some_and(|since| now.duration_since(since) >= self.grace)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_direct_ip_and_port_targets() {
        assert_eq!(
            parse_direct_ip_target("10.0.2.251", LAN_DIRECT_PORT),
            Some("10.0.2.251:21129".parse().unwrap())
        );
        assert_eq!(
            parse_direct_ip_target("10.0.2.251:21118", LAN_DIRECT_PORT),
            Some("10.0.2.251:21118".parse().unwrap())
        );
        assert_eq!(parse_direct_ip_target("874995495", LAN_DIRECT_PORT), None);
        assert_eq!(parse_direct_ip_target("not-an-ip", LAN_DIRECT_PORT), None);
        assert_eq!(
            parse_direct_ip_target("10.0.01.160", LAN_DIRECT_PORT),
            Some("10.0.1.160:21129".parse().unwrap())
        );
        assert_eq!(
            parse_direct_ip_target("10.0.01.160:21130", LAN_DIRECT_PORT),
            Some("10.0.1.160:21130".parse().unwrap())
        );
        assert_eq!(
            parse_direct_ip_target("10.0.0001.160", LAN_DIRECT_PORT),
            None
        );
        assert_eq!(parse_direct_ip_target("10.0.256.1", LAN_DIRECT_PORT), None);
        assert_eq!(
            parse_direct_ip_target("10.0.01.160:0", LAN_DIRECT_PORT),
            None
        );
    }

    #[test]
    fn checks_private_lan_ip_and_whitelist_cidr() {
        assert!(is_private_lan_ip("10.0.2.251".parse().unwrap()));
        assert!(is_private_lan_ip("172.16.3.50".parse().unwrap()));
        assert!(is_private_lan_ip("192.168.1.10".parse().unwrap()));
        assert!(!is_private_lan_ip("8.8.8.8".parse().unwrap()));

        let wl = vec!["10.0.2.0/24".to_string(), "172.16.3.50".to_string()];
        assert!(ip_matches_whitelist("10.0.2.251".parse().unwrap(), &wl));
        assert!(ip_matches_whitelist("172.16.3.50".parse().unwrap(), &wl));
        assert!(!ip_matches_whitelist("10.0.3.5".parse().unwrap(), &wl));
        assert!(ip_matches_whitelist("10.0.3.5".parse().unwrap(), &[]));
    }

    #[test]
    fn computes_directed_ipv4_broadcast() {
        assert_eq!(
            ipv4_directed_broadcast(
                Ipv4Addr::new(10, 0, 2, 251),
                Ipv4Addr::new(255, 255, 255, 0)
            ),
            Ipv4Addr::new(10, 0, 2, 255)
        );
        assert_eq!(
            ipv4_directed_broadcast(
                Ipv4Addr::new(172, 16, 3, 28),
                Ipv4Addr::new(255, 255, 240, 0)
            ),
            Ipv4Addr::new(172, 16, 15, 255)
        );
    }
}
