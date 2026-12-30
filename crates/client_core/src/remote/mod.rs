//! Unified multi-session Remote Desktop engine embedded in `client_core` (FRB v2).
//! LAN-only, zero static passwords, Ed25519 Relay JWT authorization.

pub mod audio_out;
pub mod file_client;
pub mod local_ops;
pub mod session_slot;

use file_client::{BridgeEvent, create_download_entry, spawn_upload_task};
use serde::{Deserialize, Serialize};
use session_slot::{SessionSlot, run_viewer_session};
use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::runtime::{Builder as RuntimeBuilder, Runtime};
use tokio::sync::watch;
use uuid::Uuid;
use workspace_agent::wol::broadcast_wol;
use workspace_proto::{Channel, ControlMsg, FileControlMsg, InputMsg, SessionMode};

const DEFAULT_SIGNAL_WS_URL: &str = "wss://172.16.3.28/ws/bvdkkh/signal";
const DEFAULT_API_INTERNAL_URL: &str = "https://172.16.3.28";
pub(crate) const OUTBOUND_QUEUE_CAP: usize = 128;
pub(crate) const PING_INTERVAL: Duration = Duration::from_secs(3);
pub(crate) const DIRECT_DIAL_TIMEOUT: Duration = Duration::from_secs(5);
pub(crate) const DIRECT_AUTH_PASSWORD_TIMEOUT: Duration = Duration::from_secs(12);
pub(crate) const DIRECT_AUTH_CLICK_ACCEPT_TIMEOUT: Duration = Duration::from_secs(35);
pub(crate) const RELAY_CONNECT_TIMEOUT: Duration = Duration::from_secs(6);

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteConfig {
    #[serde(default)]
    pub device_code: String,
    #[serde(default)]
    pub relay_ws_url: String,
    #[serde(default)]
    pub api_internal_url: String,
    #[serde(default)]
    pub api_auth_token: String,
}

impl Default for RemoteConfig {
    fn default() -> Self {
        Self {
            device_code: String::new(),
            relay_ws_url: DEFAULT_SIGNAL_WS_URL.into(),
            api_internal_url: DEFAULT_API_INTERNAL_URL.into(),
            api_auth_token: String::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteStatus {
    pub protocol_version: String,
    pub device_code: String,
    pub connected: bool,
    pub connecting: bool,
    pub active_target: Option<String>,
    pub peer_hostname: Option<String>,
    pub frame_seq: u64,
    pub width: u32,
    pub height: u32,
    pub fps: f32,
    pub rtt_ms: Option<u32>,
    pub last_error: Option<String>,
    pub supported_codecs: Vec<String>,
    pub hw_codecs: Vec<String>,
    pub peer_codecs: Vec<String>,
    pub active_codec: Option<String>,
    pub codec_hw: bool,
}

#[derive(Debug, Clone)]
pub struct ParsedConnect {
    pub session_token: String,
    pub password: Option<String>,
    pub session_id: String,
    pub viewer_name: Option<String>,
    pub signal_ws_url: String,
    pub relay_ws_url: String,
    pub mode: SessionMode,
    pub mode_str: &'static str,
}

struct EngineInner {
    config: RemoteConfig,
    active_target: Option<String>,
    sessions: HashMap<String, Arc<Mutex<SessionSlot>>>,
    events: Arc<Mutex<VecDeque<BridgeEvent>>>,
}

impl EngineInner {
    fn new(config: RemoteConfig) -> Self {
        Self {
            config,
            active_target: None,
            sessions: HashMap::new(),
            events: Arc::new(Mutex::new(VecDeque::new())),
        }
    }

    fn get_or_create_slot(&mut self, target: &str) -> Arc<Mutex<SessionSlot>> {
        self.sessions
            .entry(target.to_string())
            .or_insert_with(|| Arc::new(Mutex::new(SessionSlot::new(target.to_string()))))
            .clone()
    }

    fn stop_all(&mut self) {
        self.active_target = None;
        for slot in self.sessions.values() {
            if let Ok(mut s) = slot.lock() {
                s.stop();
            }
        }
        self.sessions.clear();
    }
}

pub struct RemoteEngine {
    inner: Arc<Mutex<EngineInner>>,
    runtime: Runtime,
}

fn global_engine() -> &'static RemoteEngine {
    static ENGINE: OnceLock<RemoteEngine> = OnceLock::new();
    ENGINE.get_or_init(|| {
        let runtime = RuntimeBuilder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .thread_name("workspace-remote")
            .build()
            .expect("failed to build remote tokio runtime");
        RemoteEngine {
            inner: Arc::new(Mutex::new(EngineInner::new(RemoteConfig::default()))),
            runtime,
        }
    })
}

pub fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn derive_urls(
    cfg_url: &str,
    override_signal: Option<&str>,
    override_relay: Option<&str>,
) -> (String, String) {
    let trimmed_cfg = cfg_url.trim().trim_end_matches('/');
    let signal = if let Some(s) = override_signal.filter(|v| !v.trim().is_empty()) {
        s.trim().trim_end_matches('/').to_string()
    } else if !trimmed_cfg.is_empty() {
        if trimmed_cfg.ends_with("/ws/bvdkkh/relay") {
            trimmed_cfg.replace("/ws/bvdkkh/relay", "/ws/bvdkkh/signal")
        } else if trimmed_cfg.ends_with("/ws/bvdkkh") {
            format!("{trimmed_cfg}/signal")
        } else {
            trimmed_cfg.to_string()
        }
    } else {
        DEFAULT_SIGNAL_WS_URL.to_string()
    };
    let relay = if let Some(r) = override_relay.filter(|v| !v.trim().is_empty()) {
        r.trim().trim_end_matches('/').to_string()
    } else if signal.ends_with("/ws/bvdkkh/signal") {
        signal.replace("/ws/bvdkkh/signal", "/ws/bvdkkh/relay")
    } else if signal.ends_with("/ws/bvdkkh") {
        format!("{signal}/relay")
    } else {
        trimmed_cfg.to_string()
    };
    (signal, relay)
}

fn resolve_slot(target: Option<&str>) -> Option<Arc<Mutex<SessionSlot>>> {
    let guard = global_engine().inner.lock().ok()?;
    let key = target
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or(guard.active_target.as_deref())?;
    guard.sessions.get(key).cloned()
}

pub fn init_config(config: RemoteConfig) {
    if let Ok(mut guard) = global_engine().inner.lock() {
        guard.config = config;
    }
}

#[allow(clippy::too_many_arguments)]
pub fn connect(
    target: String,
    session_token: Option<String>,
    password: Option<String>,
    session_id: Option<String>,
    viewer_name: Option<String>,
    signal_ws_url: Option<String>,
    relay_ws_url: Option<String>,
    mode: Option<String>,
    stop_others: bool,
) -> Result<(), String> {
    let target = target.trim().to_string();
    if target.is_empty() {
        return Err("target device_code is required".to_string());
    }
    let eng = global_engine();
    let mut guard = eng
        .inner
        .lock()
        .map_err(|_| "remote engine mutex poisoned".to_string())?;
    let (sig_url, rel_url) = derive_urls(
        &guard.config.relay_ws_url,
        signal_ws_url.as_deref(),
        relay_ws_url.as_deref(),
    );
    let (parsed_mode, mode_str) = match mode.as_deref() {
        Some("file_transfer") => (SessionMode::FileTransfer, "file_transfer"),
        _ => (SessionMode::Desktop, "desktop"),
    };
    let parsed = ParsedConnect {
        session_token: session_token.unwrap_or_default().trim().to_string(),
        password: password
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty()),
        session_id: session_id
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| Uuid::now_v7().to_string()),
        viewer_name: viewer_name.filter(|s| !s.trim().is_empty()),
        signal_ws_url: sig_url,
        relay_ws_url: rel_url,
        mode: parsed_mode,
        mode_str,
    };

    if stop_others {
        let others: Vec<String> = guard
            .sessions
            .keys()
            .filter(|k| *k != &target)
            .cloned()
            .collect();
        for k in others {
            if let Some(old) = guard.sessions.remove(&k)
                && let Ok(mut s) = old.lock()
            {
                s.stop();
            }
        }
    }

    let slot_arc = guard.get_or_create_slot(&target);
    guard.active_target = Some(target.clone());
    let cfg = guard.config.clone();
    let events = guard.events.clone();
    drop(guard);

    let mut s = slot_arc
        .lock()
        .map_err(|_| "session slot mutex poisoned".to_string())?;
    s.stop();
    let session_gen = s.session_gen;
    s.connecting = true;
    let (cancel_tx, cancel_rx) = watch::channel(false);
    s.cancel_tx = Some(cancel_tx);
    let task = eng.runtime.spawn(run_viewer_session(
        slot_arc.clone(),
        events,
        session_gen,
        cfg,
        target,
        parsed,
        cancel_rx,
    ));
    s.session_task = Some(task);
    Ok(())
}

pub fn disconnect(target: Option<&str>) {
    let eng = global_engine();
    if let Ok(mut guard) = eng.inner.lock() {
        let key = target
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
            .or_else(|| guard.active_target.clone());
        if let Some(k) = key {
            if let Some(slot) = guard.sessions.remove(&k)
                && let Ok(mut s) = slot.lock()
            {
                s.stop();
            }
            if guard.active_target.as_deref() == Some(k.as_str()) {
                guard.active_target = guard.sessions.keys().next().cloned();
            }
        }
    }
}

pub fn disconnect_all() {
    if let Ok(mut guard) = global_engine().inner.lock() {
        guard.stop_all();
    }
}

pub fn status(target: Option<&str>) -> RemoteStatus {
    let eng = global_engine();
    let (cfg, active_target, slot_opt) = {
        let guard = eng.inner.lock().expect("remote engine mutex poisoned");
        let chosen = target
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
            .or_else(|| guard.active_target.clone());
        let slot = chosen
            .as_deref()
            .and_then(|k| guard.sessions.get(k).cloned());
        (guard.config.clone(), chosen, slot)
    };
    if let Some(slot_arc) = slot_opt
        && let Ok(s) = slot_arc.lock()
    {
        return RemoteStatus {
            protocol_version: "v2-workspace".into(),
            device_code: cfg.device_code,
            connected: s.connected,
            connecting: s.connecting,
            active_target,
            peer_hostname: s.peer_hostname.clone(),
            frame_seq: s.frame_seq,
            width: s.last_width,
            height: s.last_height,
            fps: s.fps,
            rtt_ms: s.rtt_ms,
            last_error: s.last_error.clone(),
            supported_codecs: s.supported_codecs.clone(),
            hw_codecs: s.hw_codecs.clone(),
            peer_codecs: s.peer_codecs.clone(),
            active_codec: s.active_codec.clone(),
            codec_hw: s.codec_hw,
        };
    }
    let (supported_codecs, hw_codecs) = workspace_codec::probe_host_decoder_capabilities();
    RemoteStatus {
        protocol_version: "v2-workspace".into(),
        device_code: cfg.device_code,
        connected: false,
        connecting: false,
        active_target,
        peer_hostname: None,
        frame_seq: 0,
        width: 0,
        height: 0,
        fps: 0.0,
        rtt_ms: None,
        last_error: None,
        supported_codecs,
        hw_codecs,
        peer_codecs: Vec::new(),
        active_codec: None,
        codec_hw: false,
    }
}

pub fn poll_frame(target: Option<&str>) -> Option<(u64, u32, u32, Vec<u8>)> {
    let slot = resolve_slot(target)?;
    let mut s = slot.lock().ok()?;
    if s.frame_seq == 0 || s.frame_seq == s.exported_seq || s.last_rgba.is_empty() {
        return None;
    }
    s.exported_seq = s.frame_seq;
    Some((
        s.frame_seq,
        s.last_width,
        s.last_height,
        s.last_rgba.clone(),
    ))
}

pub fn poll_events() -> Vec<BridgeEvent> {
    let eng = global_engine();
    let Ok(guard) = eng.inner.lock() else {
        return Vec::new();
    };
    let Ok(mut q) = guard.events.lock() else {
        return Vec::new();
    };
    q.drain(..).collect()
}

pub fn send_input_json(target: Option<&str>, input_json: &str) -> Result<(), String> {
    let _: InputMsg =
        serde_json::from_str(input_json).map_err(|e| format!("invalid input json: {e}"))?;
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let tx = slot
        .lock()
        .ok()
        .and_then(|s| s.outbound_tx.clone())
        .ok_or_else(|| "session not connected".to_string())?;
    tx.try_send((Channel::Input, input_json.as_bytes().to_vec()))
        .map_err(|e| format!("send input failed: {e}"))
}

pub fn send_control_json(target: Option<&str>, control_json: &str) -> Result<(), String> {
    let _: ControlMsg =
        serde_json::from_str(control_json).map_err(|e| format!("invalid control json: {e}"))?;
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let tx = slot
        .lock()
        .ok()
        .and_then(|s| s.outbound_tx.clone())
        .ok_or_else(|| "session not connected".to_string())?;
    tx.try_send((Channel::Control, control_json.as_bytes().to_vec()))
        .map_err(|e| format!("send control failed: {e}"))
}

pub fn set_audio_muted(target: Option<&str>, muted: bool) {
    if let Some(slot) = resolve_slot(target)
        && let Ok(s) = slot.lock()
    {
        s.audio_player.set_muted(muted);
    }
}

pub fn list_dir(target: Option<&str>, path: String, include_hidden: bool) -> Result<u32, String> {
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let (request_id, tx) = {
        let mut s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        let tx = s
            .outbound_tx
            .clone()
            .ok_or_else(|| "session not connected".to_string())?;
        (s.alloc_transfer_id(), tx)
    };
    let msg = FileControlMsg::ReadDir {
        request_id,
        path,
        include_hidden,
    };
    let bytes = serde_json::to_vec(&msg).map_err(|e| e.to_string())?;
    tx.try_send((Channel::FileTransfer, bytes))
        .map_err(|e| format!("list_dir send failed: {e}"))?;
    Ok(request_id)
}

pub fn upload_file(
    target: Option<&str>,
    local_path: String,
    remote_dir: String,
) -> Result<u32, String> {
    let eng = global_engine();
    let events = eng.inner.lock().map_err(|_| "poisoned")?.events.clone();
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let (transfer_id, tx, cancelled, target_name) = {
        let mut s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        let tx = s
            .outbound_tx
            .clone()
            .ok_or_else(|| "session not connected".to_string())?;
        (
            s.alloc_transfer_id(),
            tx,
            s.cancelled_transfers.clone(),
            s.target.clone(),
        )
    };
    eng.runtime.spawn(async move {
        spawn_upload_task(
            target_name,
            transfer_id,
            local_path,
            remote_dir,
            tx,
            cancelled,
            events,
        );
    });
    Ok(transfer_id)
}

pub fn download_file(
    target: Option<&str>,
    remote_path: String,
    local_path: String,
) -> Result<u32, String> {
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let entry = create_download_entry(&local_path)?;
    let (transfer_id, tx, active_downloads) = {
        let mut s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        let tx = s
            .outbound_tx
            .clone()
            .ok_or_else(|| "session not connected".to_string())?;
        (s.alloc_transfer_id(), tx, s.active_downloads.clone())
    };
    active_downloads
        .lock()
        .map_err(|_| "download map poisoned".to_string())?
        .insert(transfer_id, entry);
    let msg = FileControlMsg::DownloadStart {
        transfer_id,
        remote_path,
    };
    let bytes = serde_json::to_vec(&msg).map_err(|e| e.to_string())?;
    tx.try_send((Channel::FileTransfer, bytes))
        .map_err(|e| format!("download_file send failed: {e}"))?;
    Ok(transfer_id)
}

pub fn delete_path(target: Option<&str>, remote_path: String) -> Result<u32, String> {
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let (request_id, tx) = {
        let mut s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        let tx = s
            .outbound_tx
            .clone()
            .ok_or_else(|| "session not connected".to_string())?;
        (s.alloc_transfer_id(), tx)
    };
    let msg = FileControlMsg::RemoveFile {
        request_id,
        path: remote_path,
    };
    let bytes = serde_json::to_vec(&msg).map_err(|e| e.to_string())?;
    tx.try_send((Channel::FileTransfer, bytes))
        .map_err(|e| format!("delete_path send failed: {e}"))?;
    Ok(request_id)
}

pub fn mkdir(target: Option<&str>, remote_path: String) -> Result<u32, String> {
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let (request_id, tx) = {
        let mut s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        let tx = s
            .outbound_tx
            .clone()
            .ok_or_else(|| "session not connected".to_string())?;
        (s.alloc_transfer_id(), tx)
    };
    let msg = FileControlMsg::CreateDir {
        request_id,
        path: remote_path,
    };
    let bytes = serde_json::to_vec(&msg).map_err(|e| e.to_string())?;
    tx.try_send((Channel::FileTransfer, bytes))
        .map_err(|e| format!("mkdir send failed: {e}"))?;
    Ok(request_id)
}

pub fn cancel_transfer(target: Option<&str>, transfer_id: u32) -> Result<(), String> {
    let slot = resolve_slot(target).ok_or_else(|| "no active session".to_string())?;
    let (tx, cancelled, downloads) = {
        let s = slot.lock().map_err(|_| "slot poisoned".to_string())?;
        (
            s.outbound_tx.clone(),
            s.cancelled_transfers.clone(),
            s.active_downloads.clone(),
        )
    };
    if let Ok(mut c) = cancelled.lock() {
        c.insert(transfer_id);
    }
    if let Ok(mut dl) = downloads.lock() {
        dl.remove(&transfer_id);
    }
    if let Some(tx) = tx {
        let msg = FileControlMsg::TransferCancel { transfer_id };
        if let Ok(bytes) = serde_json::to_vec(&msg) {
            let _ = tx.try_send((Channel::FileTransfer, bytes));
        }
    }
    Ok(())
}

pub fn send_wol(macs: Vec<String>, _subnet: Option<String>) -> Result<u32, String> {
    let mut total = 0usize;
    for mac in &macs {
        total += broadcast_wol(mac, None).map_err(|e| e.to_string())?;
    }
    Ok(total as u32)
}
