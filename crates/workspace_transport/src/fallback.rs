use std::collections::HashMap;
use std::time::{Duration, Instant};

pub const WEBRTC_FIRST_FRAME_TIMEOUT: Duration = Duration::from_secs(6);
pub const WEBRTC_FALLBACK_COOLDOWN: Duration = Duration::from_secs(600);

/// Tracks per-device WebRTC stall fallback cooldown (10 minutes) so stalled
/// LAN/WAN WebRTC paths immediately route over Binary WebSocket/TCP Relay.
#[derive(Default)]
pub struct TransportFallbackPolicy {
    cooldown_until: HashMap<String, Instant>,
}

impl TransportFallbackPolicy {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn is_in_cooldown(&mut self, device_code: &str, now: Instant) -> bool {
        self.cooldown_until.retain(|_, &mut until| now < until);
        self.cooldown_until
            .get(device_code)
            .is_some_and(|&until| now < until)
    }

    pub fn mark_fallback(&mut self, device_code: impl Into<String>, now: Instant) {
        self.cooldown_until
            .insert(device_code.into(), now + WEBRTC_FALLBACK_COOLDOWN);
    }

    pub fn clear_cooldown(&mut self, device_code: &str) {
        self.cooldown_until.remove(device_code);
    }
}
