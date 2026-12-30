//! In-process WebSocket hub for live agent push (deployment jobs, WOL)
//! and LAN-only WebRTC P2P SDP/ICE signaling relay.

use dashmap::DashMap;
use std::sync::Arc;
use tokio::sync::mpsc;

#[derive(Clone, Default)]
pub struct AgentWsHub {
    agents: Arc<DashMap<String, mpsc::UnboundedSender<String>>>,
    webrtc_peers: Arc<DashMap<String, mpsc::UnboundedSender<String>>>,
}

impl AgentWsHub {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register_agent(&self, device_code: String, tx: mpsc::UnboundedSender<String>) {
        self.agents.insert(device_code, tx);
    }

    pub fn unregister_agent(&self, device_code: &str) {
        self.agents.remove(device_code);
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
        if let Some(tx) = self.agents.get(device_code) {
            return tx.send(text).is_ok();
        }
        false
    }

    pub fn pick_online_relay(&self, exclude_device_code: Option<&str>) -> Option<String> {
        self.agents
            .iter()
            .map(|e| e.key().clone())
            .find(|code| exclude_device_code != Some(code.as_str()))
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
