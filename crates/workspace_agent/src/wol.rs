//! Wake-on-LAN (WOL) magic packet builder, virtual adapter filter, and UDP broadcaster.

use crate::AgentError;
use serde::{Deserialize, Serialize};
use std::net::UdpSocket;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NetworkAdapterInfo {
    pub name: String,
    pub description: String,
    pub ip: String,
    pub broadcast_ip: String,
    pub is_up: bool,
}

/// Parses `AA:BB:CC:DD:EE:FF` or `AA-BB-CC-DD-EE-FF` into 6 MAC bytes.
pub fn parse_mac(mac_str: &str) -> Result<[u8; 6], AgentError> {
    let cleaned: String = mac_str.chars().filter(|c| c.is_ascii_hexdigit()).collect();
    if cleaned.len() != 12 {
        return Err(AgentError::InvalidInput(format!(
            "Invalid MAC address: {mac_str}"
        )));
    }
    let mut bytes = [0u8; 6];
    for (idx, chunk) in cleaned.as_bytes().as_chunks::<2>().0.iter().enumerate() {
        let hex = std::str::from_utf8(chunk)
            .map_err(|_| AgentError::InvalidInput("Invalid UTF-8 in MAC".into()))?;
        bytes[idx] = u8::from_str_radix(hex, 16)
            .map_err(|_| AgentError::InvalidInput(format!("Invalid hex byte: {hex}")))?;
    }
    Ok(bytes)
}

/// Builds a standard 102-byte Wake-on-LAN magic packet (6x 0xFF + 16x MAC).
pub fn build_magic_packet(mac: [u8; 6]) -> [u8; 102] {
    let mut packet = [0xFFu8; 102];
    for i in 0..16 {
        let offset = 6 + i * 6;
        packet[offset..offset + 6].copy_from_slice(&mac);
    }
    packet
}

/// Filters out virtual/tunnel adapters that do not carry physical L2 WOL broadcasts.
pub fn is_virtual_adapter(name: &str, description: &str) -> bool {
    let hay = format!("{} {}", name, description).to_ascii_lowercase();
    const VIRTUAL_MARKERS: &[&str] = &[
        "virtual",
        "hyper-v",
        "vethernet",
        "vmware",
        "virtualbox",
        "vbox",
        "loopback",
        "tap-windows",
        "wintun",
        "tailscale",
        "wireguard",
        "docker",
        "wsl",
        "isatap",
        "teredo",
    ];
    VIRTUAL_MARKERS.iter().any(|m| hay.contains(m))
}

/// Selects physical subnet broadcast targets plus `255.255.255.255`.
pub fn select_broadcast_targets(adapters: &[NetworkAdapterInfo]) -> Vec<String> {
    let mut targets = vec!["255.255.255.255".to_string()];
    for adapter in adapters {
        if !adapter.is_up || is_virtual_adapter(&adapter.name, &adapter.description) {
            continue;
        }
        let bcast = adapter.broadcast_ip.trim();
        if !bcast.is_empty() && !targets.iter().any(|t| t == bcast) {
            targets.push(bcast.to_string());
        }
    }
    targets
}

/// Broadcasts a WOL magic packet over UDP ports 9 and 7.
pub fn broadcast_wol(
    mac_str: &str,
    adapters: Option<&[NetworkAdapterInfo]>,
) -> Result<usize, AgentError> {
    let mac = parse_mac(mac_str)?;
    let packet = build_magic_packet(mac);
    let targets = match adapters {
        Some(list) => select_broadcast_targets(list),
        None => vec!["255.255.255.255".to_string()],
    };

    let socket = UdpSocket::bind("0.0.0.0:0")?;
    socket.set_broadcast(true)?;

    let mut sent_count = 0usize;
    for target in targets {
        for port in [9u16, 7u16] {
            let addr = format!("{target}:{port}");
            if socket.send_to(&packet, &addr).is_ok() {
                sent_count += 1;
            }
        }
    }
    Ok(sent_count)
}
