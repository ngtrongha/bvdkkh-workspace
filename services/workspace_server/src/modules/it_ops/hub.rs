//! In-process WebSocket hub for live agent push (deployment jobs, WOL, power actions)
//! and LAN-only WebRTC P2P SDP/ICE signaling relay.

use chrono::{DateTime, Utc};
use dashmap::DashMap;
use std::collections::HashMap;
use std::net::Ipv4Addr;
use std::sync::Arc;
use tokio::sync::mpsc;
use uuid::Uuid;

pub const AGENT_WS_OUTBOUND_QUEUE_CAP: usize = 256;

#[derive(Debug, Clone)]
pub struct AgentConnInfo {
    pub conn_id: Uuid,
    pub device_code: String,
    pub tx: mpsc::Sender<String>,
    pub ip_address: String,
    pub subnet: String,
    pub agent_version: String,
    pub hostname: String,
    pub connected_at: DateTime<Utc>,
}

#[derive(Debug, Clone)]
pub struct AgentRelayCandidate {
    pub device_code: String,
    pub ip_address: String,
    pub subnet: String,
    pub agent_version: String,
    pub hostname: String,
}

pub fn extract_subnet_key(ip: &str) -> Option<String> {
    let parsed: Ipv4Addr = ip.trim().parse().ok()?;
    if parsed.is_loopback() || parsed.is_unspecified() || parsed.is_link_local() {
        return None;
    }
    let o = parsed.octets();
    Some(format!("{}.{}.{}", o[0], o[1], o[2]))
}

fn parse_semver_tuple(raw: &str) -> (u32, u32, u32) {
    let clean = raw.trim().trim_start_matches(['v', 'V']);
    let core = clean.split('-').next().unwrap_or("");
    let mut parts = core.split('.');
    let maj = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    let min = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    let pat = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    (maj, min, pat)
}

#[derive(Clone, Default)]
pub struct AgentWsHub {
    agents: Arc<DashMap<String, AgentConnInfo>>,
    webrtc_peers: Arc<DashMap<String, mpsc::UnboundedSender<String>>>,
}

impl AgentWsHub {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register_agent(&self, device_code: String, tx: mpsc::Sender<String>) -> Uuid {
        self.register_agent_with_meta(device_code, tx, String::new(), String::new(), String::new())
    }

    pub fn register_agent_with_meta(
        &self,
        device_code: String,
        tx: mpsc::Sender<String>,
        ip_address: String,
        agent_version: String,
        hostname: String,
    ) -> Uuid {
        let conn_id = Uuid::now_v7();
        let subnet = extract_subnet_key(&ip_address).unwrap_or_default();
        self.agents.insert(
            device_code.clone(),
            AgentConnInfo {
                conn_id,
                device_code,
                tx,
                ip_address,
                subnet,
                agent_version,
                hostname,
                connected_at: Utc::now(),
            },
        );
        conn_id
    }

    pub fn unregister_agent(&self, device_code: &str) {
        self.agents.remove(device_code);
    }

    pub fn unregister_agent_if_same(&self, device_code: &str, conn_id: Uuid) -> bool {
        self.agents
            .remove_if(device_code, |_, v| v.conn_id == conn_id)
            .is_some()
    }

    pub fn is_connected(&self, device_code: &str) -> bool {
        self.agents.contains_key(device_code)
    }

    pub fn online_device_codes(&self) -> Vec<String> {
        let mut codes: Vec<String> = self.agents.iter().map(|e| e.key().clone()).collect();
        codes.sort();
        codes
    }

    pub fn push_json(&self, device_code: &str, payload: &serde_json::Value) -> bool {
        let Ok(text) = serde_json::to_string(payload) else {
            return false;
        };
        if let Some(conn) = self.agents.get(device_code) {
            return match conn.tx.try_send(text) {
                Ok(()) => true,
                Err(mpsc::error::TrySendError::Full(_)) => {
                    tracing::warn!(device_code = %device_code, conn_id = %conn.conn_id, "agent outbound queue full; dropping message");
                    false
                }
                Err(mpsc::error::TrySendError::Closed(_)) => false,
            };
        }
        false
    }

    pub fn pick_online_relay(&self, exclude_device_code: Option<&str>) -> Option<String> {
        self.pick_subnet_relays(None, exclude_device_code, 1)
            .into_iter()
            .next()
            .map(|c| c.device_code)
    }

    /// Picks up to `limit` online relay agents preferring the matching `/24` subnet,
    /// sorted by newest semver version and then most recent connection time.
    /// Falls back to any other online agent when no same-subnet relay is connected.
    pub fn pick_subnet_relays(
        &self,
        target_subnet: Option<&str>,
        exclude_device_code: Option<&str>,
        limit: usize,
    ) -> Vec<AgentRelayCandidate> {
        if limit == 0 {
            return Vec::new();
        }
        let target_norm = target_subnet.map(str::trim).filter(|s| !s.is_empty());
        let mut all: Vec<AgentConnInfo> = self
            .agents
            .iter()
            .filter(|e| exclude_device_code != Some(e.key().as_str()))
            .map(|e| e.value().clone())
            .collect();

        all.sort_by(|a, b| {
            let a_match = target_norm.is_some_and(|s| a.subnet == s);
            let b_match = target_norm.is_some_and(|s| b.subnet == s);
            b_match
                .cmp(&a_match)
                .then_with(|| {
                    parse_semver_tuple(&b.agent_version).cmp(&parse_semver_tuple(&a.agent_version))
                })
                .then_with(|| b.connected_at.cmp(&a.connected_at))
        });

        let same_subnet: Vec<AgentConnInfo> = if let Some(sub) = target_norm {
            all.iter().filter(|c| c.subnet == sub).cloned().collect()
        } else {
            Vec::new()
        };
        let chosen = if !same_subnet.is_empty() {
            same_subnet
        } else {
            all
        };

        chosen
            .into_iter()
            .take(limit)
            .map(|c| AgentRelayCandidate {
                device_code: c.device_code,
                ip_address: c.ip_address,
                subnet: c.subnet,
                agent_version: c.agent_version,
                hostname: c.hostname,
            })
            .collect()
    }

    pub fn subnet_coverage(&self) -> HashMap<String, usize> {
        let mut map: HashMap<String, usize> = HashMap::new();
        for entry in self.agents.iter() {
            let key = if entry.subnet.is_empty() {
                "unknown".to_string()
            } else {
                entry.subnet.clone()
            };
            *map.entry(key).or_insert(0) += 1;
        }
        map
    }

    pub fn register_webrtc_peer(&self, peer_id: String, tx: mpsc::UnboundedSender<String>) {
        self.webrtc_peers.insert(peer_id, tx);
    }

    pub fn unregister_webrtc_peer(&self, peer_id: &str) {
        self.webrtc_peers.remove(peer_id);
    }

    pub fn forward_webrtc_signal(&self, target_peer_id: &str, text: String) -> bool {
        if let Some(tx) = self.webrtc_peers.get(target_peer_id) {
            return tx.send(text).is_ok();
        }
        false
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unregister_if_same_preserves_newer_connection() {
        let hub = AgentWsHub::new();
        let (tx1, _rx1) = mpsc::channel(AGENT_WS_OUTBOUND_QUEUE_CAP);
        let (tx2, mut rx2) = mpsc::channel(AGENT_WS_OUTBOUND_QUEUE_CAP);

        let conn1 = hub.register_agent("DEV-001".to_string(), tx1);
        let conn2 = hub.register_agent("DEV-001".to_string(), tx2);
        assert_ne!(conn1, conn2);

        // Stale disconnect must not remove the replacement connection.
        assert!(!hub.unregister_agent_if_same("DEV-001", conn1));
        assert!(hub.is_connected("DEV-001"));
        assert!(hub.push_json("DEV-001", &serde_json::json!({"type": "pong"})));
        assert_eq!(rx2.try_recv().unwrap(), r#"{"type":"pong"}"#);

        // Current connection disconnect removes the agent.
        assert!(hub.unregister_agent_if_same("DEV-001", conn2));
        assert!(!hub.is_connected("DEV-001"));
    }

    #[test]
    fn push_json_returns_false_when_bounded_queue_is_full() {
        let hub = AgentWsHub::new();
        let (tx, _rx) = mpsc::channel(2);
        let _conn = hub.register_agent("DEV-FULL".to_string(), tx);

        assert!(hub.push_json("DEV-FULL", &serde_json::json!({"n": 1})));
        assert!(hub.push_json("DEV-FULL", &serde_json::json!({"n": 2})));
        assert!(!hub.push_json("DEV-FULL", &serde_json::json!({"n": 3})));
    }
}
