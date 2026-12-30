use crate::config::RelayConfig;
use dashmap::DashMap;
use ed25519_dalek::VerifyingKey;
use serde::Serialize;
use std::sync::Arc;
use std::sync::atomic::{AtomicI64, AtomicUsize, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};
use subtle::ConstantTimeEq;
use tokio::sync::{Mutex, mpsc, oneshot};
use uuid::Uuid;
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, verify_ed25519, verify_hs256};
use workspace_proto::{Channel, Frame, PeerRole, SessionMode, SignalingMsg};

pub fn now_unix_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn now_unix_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

#[derive(Debug, Clone, Serialize)]
pub struct HostStatusInfo {
    pub online: bool,
    pub hostname: String,
    pub os: String,
    pub arch: String,
    pub agent_version: String,
    pub is_vip: bool,
    pub lan_ips: Vec<String>,
}

pub struct HostEntry {
    pub conn_id: Uuid,
    pub tx: mpsc::Sender<Frame>,
    pub hostname: String,
    pub os: String,
    pub arch: String,
    pub agent_version: String,
    pub is_vip: bool,
    pub lan_ips: Mutex<Vec<String>>,
    pub last_seen_ms: AtomicI64,
}

pub struct RelayPeerHandle {
    pub peer_tx: mpsc::Sender<Frame>,
}

struct WaitingRelayPeer {
    role: PeerRole,
    tx: mpsc::Sender<Frame>,
    ready_tx: oneshot::Sender<RelayPeerHandle>,
}

enum RelayBindState {
    Empty,
    Waiting(WaitingRelayPeer),
    Bound,
}

pub struct SessionEntry {
    pub session_id: String,
    pub host_device_code: String,
    pub viewer_tx: mpsc::Sender<Frame>,
    pub host_relay_token: String,
    pub viewer_relay_token: String,
    relay_state: Mutex<RelayBindState>,
    active_relay_closes: Mutex<Vec<oneshot::Sender<()>>>,
}

pub struct RelayState {
    pub config: RelayConfig,
    pub started_at_unix: i64,
    hosts: DashMap<String, Arc<HostEntry>>,
    sessions: DashMap<String, Arc<SessionEntry>>,
    used_session_ids: DashMap<String, i64>,
    active_relays: AtomicUsize,
}

impl RelayState {
    pub fn new(config: RelayConfig) -> Arc<Self> {
        Arc::new(Self {
            config,
            started_at_unix: now_unix_secs(),
            hosts: DashMap::new(),
            sessions: DashMap::new(),
            used_session_ids: DashMap::new(),
            active_relays: AtomicUsize::new(0),
        })
    }

    fn random_relay_token() -> String {
        use rand::RngCore;
        let mut buf = [0u8; 32];
        rand::rngs::OsRng.fill_bytes(&mut buf);
        let mut out = String::with_capacity(64);
        for b in buf {
            out.push_str(&format!("{b:02x}"));
        }
        out
    }

    pub fn session_belongs_to_host(&self, session_id: &str, device_code: &str) -> bool {
        self.sessions
            .get(session_id)
            .is_some_and(|s| s.host_device_code == device_code)
    }

    pub fn verify_device_token(&self, token: &str) -> Result<DeviceAuthClaims, String> {
        if let Some(pk_bytes) = self.config.ed25519_verifying_key {
            let vk = VerifyingKey::from_bytes(&pk_bytes).map_err(|e| e.to_string())?;
            return verify_ed25519::<DeviceAuthClaims>(token, &vk, now_unix_secs())
                .map_err(|e| e.to_string());
        }
        verify_hs256::<DeviceAuthClaims>(token, &self.config.signing_secret, now_unix_secs())
            .map_err(|e| e.to_string())
    }

    pub fn verify_session_token(&self, token: &str) -> Result<RelaySessionClaims, String> {
        if let Some(pk_bytes) = self.config.ed25519_verifying_key {
            let vk = VerifyingKey::from_bytes(&pk_bytes).map_err(|e| e.to_string())?;
            return verify_ed25519::<RelaySessionClaims>(token, &vk, now_unix_secs())
                .map_err(|e| e.to_string());
        }
        verify_hs256::<RelaySessionClaims>(token, &self.config.signing_secret, now_unix_secs())
            .map_err(|e| e.to_string())
    }

    #[allow(clippy::too_many_arguments)]
    pub fn register_host(
        &self,
        device_code: String,
        tx: mpsc::Sender<Frame>,
        hostname: String,
        os: String,
        arch: String,
        agent_version: String,
        is_vip: bool,
        lan_ips: Vec<String>,
    ) -> Uuid {
        let conn_id = Uuid::new_v4();
        let entry = Arc::new(HostEntry {
            conn_id,
            tx,
            hostname,
            os,
            arch,
            agent_version,
            is_vip,
            lan_ips: Mutex::new(lan_ips),
            last_seen_ms: AtomicI64::new(now_unix_ms()),
        });
        self.hosts.insert(device_code, entry);
        conn_id
    }

    pub async fn update_host_heartbeat(
        &self,
        device_code: &str,
        conn_id: Uuid,
        lan_ips: Vec<String>,
    ) {
        if let Some(entry) = self.hosts.get(device_code)
            && entry.conn_id == conn_id
        {
            entry.last_seen_ms.store(now_unix_ms(), Ordering::Relaxed);
            if !lan_ips.is_empty() {
                *entry.lan_ips.lock().await = lan_ips;
            }
        }
    }

    pub fn unregister_host_if_same(&self, device_code: &str, conn_id: Uuid) {
        if let Some(existing) = self.hosts.get(device_code)
            && existing.conn_id == conn_id
        {
            drop(existing);
            self.hosts
                .remove_if(device_code, |_, v| v.conn_id == conn_id);
        }
    }

    pub async fn open_session(
        &self,
        claims: &RelaySessionClaims,
        session_id: String,
        target_device_code: String,
        mode: SessionMode,
        viewer_tx: mpsc::Sender<Frame>,
    ) -> Result<SignalingMsg, Box<SignalingMsg>> {
        if claims.target_device_code != target_device_code || claims.session_id != session_id {
            return Err(Box::new(SignalingMsg::SessionReject {
                session_id,
                code: "forbidden_target".to_string(),
                message: "session token does not match target device or session".to_string(),
            }));
        }

        let now = now_unix_secs();
        self.used_session_ids.retain(|_, exp| *exp >= now);
        if self.used_session_ids.contains_key(&session_id) {
            return Err(Box::new(SignalingMsg::SessionReject {
                session_id,
                code: "replayed_session".to_string(),
                message: "session_id has already been used".to_string(),
            }));
        }

        let Some(host) = self
            .hosts
            .get(&target_device_code)
            .map(|r| r.value().clone())
        else {
            return Err(Box::new(SignalingMsg::SessionReject {
                session_id,
                code: "host_offline".to_string(),
                message: "target device is offline".to_string(),
            }));
        };

        self.used_session_ids
            .insert(session_id.clone(), claims.exp.max(now + 60));

        let host_relay_token = Self::random_relay_token();
        let viewer_relay_token = Self::random_relay_token();
        let host_lan_ips = host.lan_ips.lock().await.clone();

        let session = Arc::new(SessionEntry {
            session_id: session_id.clone(),
            host_device_code: target_device_code.clone(),
            viewer_tx,
            host_relay_token: host_relay_token.clone(),
            viewer_relay_token: viewer_relay_token.clone(),
            relay_state: Mutex::new(RelayBindState::Empty),
            active_relay_closes: Mutex::new(Vec::new()),
        });
        self.sessions.insert(session_id.clone(), session);

        let incoming = SignalingMsg::SessionIncoming {
            session_id: session_id.clone(),
            viewer_id: claims.sub.clone(),
            actor_name: claims.actor_name.clone(),
            mode,
            relay_token: host_relay_token,
            auto_auth_allowed: claims.auto_auth_allowed,
        };
        if let Ok(frame) = Frame::json(Channel::Signaling, &incoming) {
            let _ = host.tx.try_send(frame);
        }

        Ok(SignalingMsg::SessionReady {
            session_id,
            target_device_code,
            relay_token: viewer_relay_token,
            host_lan_ips,
            auto_auth_allowed: claims.auto_auth_allowed,
        })
    }

    pub fn forward_to_host(&self, session_id: &str, msg: &SignalingMsg) {
        if let Some(sess) = self.sessions.get(session_id)
            && let Some(host) = self.hosts.get(&sess.host_device_code)
            && let Ok(frame) = Frame::json(Channel::Signaling, msg)
        {
            let _ = host.tx.try_send(frame);
        }
    }

    pub fn forward_to_viewer(&self, session_id: &str, msg: &SignalingMsg) {
        if let Some(sess) = self.sessions.get(session_id)
            && let Ok(frame) = Frame::json(Channel::Signaling, msg)
        {
            let _ = sess.viewer_tx.try_send(frame);
        }
    }

    pub fn remove_session(&self, session_id: &str) {
        self.sessions.remove(session_id);
    }

    /// Pairs a Viewer or Host stream into the session's binary relay switchboard.
    /// Each side reads from its own `my_rx` & `my_close_rx` and writes to counterparty's `peer_tx`.
    pub async fn bind_relay_peer(
        &self,
        session_id: &str,
        relay_token: &str,
        role: PeerRole,
    ) -> Result<
        (
            mpsc::Receiver<Frame>,
            oneshot::Receiver<()>,
            oneshot::Receiver<RelayPeerHandle>,
        ),
        String,
    > {
        let sess = self
            .sessions
            .get(session_id)
            .map(|r| r.value().clone())
            .ok_or_else(|| "session not found".to_string())?;

        let expected_token = match role {
            PeerRole::Host => &sess.host_relay_token,
            PeerRole::Viewer => &sess.viewer_relay_token,
        };
        let token_ok = expected_token.len() == relay_token.len()
            && bool::from(expected_token.as_bytes().ct_eq(relay_token.as_bytes()));
        if !token_ok {
            return Err("invalid relay token".to_string());
        }

        let (my_tx, my_rx) = mpsc::channel::<Frame>(self.config.max_queue_frames);
        let (close_tx, my_close_rx) = oneshot::channel::<()>();
        sess.active_relay_closes.lock().await.push(close_tx);

        let (ready_tx, ready_rx) = oneshot::channel::<RelayPeerHandle>();
        let mut relay_state = sess.relay_state.lock().await;
        let current = std::mem::replace(&mut *relay_state, RelayBindState::Empty);

        match current {
            RelayBindState::Bound => {
                *relay_state = RelayBindState::Bound;
                Err("relay session already bound".to_string())
            }
            RelayBindState::Waiting(other) => {
                if other.role == role {
                    *relay_state = RelayBindState::Waiting(other);
                    return Err("duplicate peer role for relay session".to_string());
                }
                *relay_state = RelayBindState::Bound;
                let _ = other.ready_tx.send(RelayPeerHandle { peer_tx: my_tx });
                let _ = ready_tx.send(RelayPeerHandle { peer_tx: other.tx });
                self.active_relays.fetch_add(1, Ordering::Relaxed);
                Ok((my_rx, my_close_rx, ready_rx))
            }
            RelayBindState::Empty => {
                *relay_state = RelayBindState::Waiting(WaitingRelayPeer {
                    role,
                    tx: my_tx,
                    ready_tx,
                });
                Ok((my_rx, my_close_rx, ready_rx))
            }
        }
    }

    pub fn decrement_active_relays(&self) {
        let mut cur = self.active_relays.load(Ordering::Relaxed);
        while cur > 0 {
            match self.active_relays.compare_exchange_weak(
                cur,
                cur - 1,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(next) => cur = next,
            }
        }
    }

    pub async fn disconnect_matching(
        &self,
        device_code: Option<&str>,
        session_id: Option<&str>,
    ) -> usize {
        let target_ids: Vec<String> = self
            .sessions
            .iter()
            .filter(|entry| {
                let matches_sess = session_id.is_some_and(|sid| entry.key() == sid);
                let matches_dev =
                    device_code.is_some_and(|dc| entry.value().host_device_code == dc);
                matches_sess || matches_dev
            })
            .map(|entry| entry.key().clone())
            .collect();

        let mut count = 0;
        for sid in target_ids {
            if let Some((_, sess)) = self.sessions.remove(&sid) {
                count += 1;
                let close_msg = SignalingMsg::SessionClose {
                    session_id: sid.clone(),
                    reason: "disconnected_by_admin".to_string(),
                };
                if let Ok(frame) = Frame::json(Channel::Signaling, &close_msg) {
                    let _ = sess.viewer_tx.try_send(frame.clone());
                    if let Some(host) = self.hosts.get(&sess.host_device_code) {
                        let _ = host.tx.try_send(frame);
                    }
                }
                let mut closes = sess.active_relay_closes.lock().await;
                for tx in closes.drain(..) {
                    let _ = tx.send(());
                }
            }
        }
        count
    }

    pub fn reap_stale_hosts(&self) {
        let cutoff_ms = now_unix_ms() - (self.config.host_timeout_secs as i64 * 1000);
        self.hosts
            .retain(|_, entry| entry.last_seen_ms.load(Ordering::Relaxed) >= cutoff_ms);
    }

    pub async fn online_lookup(
        &self,
        ids: &[String],
    ) -> std::collections::HashMap<String, HostStatusInfo> {
        let mut out = std::collections::HashMap::with_capacity(ids.len());
        for id in ids {
            if let Some(entry) = self.hosts.get(id) {
                let lan_ips = entry.lan_ips.lock().await.clone();
                out.insert(
                    id.clone(),
                    HostStatusInfo {
                        online: true,
                        hostname: entry.hostname.clone(),
                        os: entry.os.clone(),
                        arch: entry.arch.clone(),
                        agent_version: entry.agent_version.clone(),
                        is_vip: entry.is_vip,
                        lan_ips,
                    },
                );
            } else {
                out.insert(
                    id.clone(),
                    HostStatusInfo {
                        online: false,
                        hostname: String::new(),
                        os: String::new(),
                        arch: String::new(),
                        agent_version: String::new(),
                        is_vip: false,
                        lan_ips: Vec::new(),
                    },
                );
            }
        }
        out
    }

    pub fn stats(&self) -> (usize, usize, usize, i64) {
        let uptime = (now_unix_secs() - self.started_at_unix).max(0);
        (
            self.hosts.len(),
            self.sessions.len(),
            self.active_relays.load(Ordering::Relaxed),
            uptime,
        )
    }
}
