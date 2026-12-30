//! Loopback JSON IPC between `workspace-host --service` / `--host` and
//! UI clients (`bvdkkh-bridge`, `bvdkkh-client`, `workspace-host --ui`, `--tray`).

pub use workspace_agent::ipc_types::{
    IPC_STATE_FILE, IncomingChatItem, IncomingSessionInfo, IpcEndpoint, IpcRequest, IpcResponse,
    IpcStatusPayload, ipc_endpoint_path, send_ipc_request,
};

use rand::RngCore;
use rand::rngs::OsRng;
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use subtle::ConstantTimeEq;
use tokio::sync::{mpsc, oneshot, watch};
use workspace_agent::identity::{
    AccessMode, HostSettings, PasswordMode, PasswordPolicy, generate_temp_password_with_options,
    hash_password_sha256, load_host_settings, load_password_policy, merge_host_settings_patch,
    save_host_settings, save_password_policy,
};
use workspace_agent::privacy_curtain::{hash_unlock_pin, verify_unlock_pin};

#[derive(Debug, Clone, Default)]
pub struct IncomingCallerMeta {
    pub caller_name: String,
    pub caller_hostname: String,
    pub caller_device_code: String,
    pub peer_ip: String,
    pub session_mode: String,
    pub is_priority: bool,
    pub auth_kind: String,
}

pub struct IncomingSessionHandle {
    pub info: IncomingSessionInfo,
    pub decision_tx: Option<oneshot::Sender<bool>>,
    pub disconnect_tx: Option<watch::Sender<bool>>,
    pub outbound_chat_tx: Option<mpsc::UnboundedSender<String>>,
}

#[derive(Clone)]
pub struct HostIpcState {
    pub device_code: String,
    pub hostname: String,
    pub api_route: Arc<Mutex<String>>,
    pub data_dir: PathBuf,
    pub is_portable: bool,
    pub vip_locked: Arc<AtomicBool>,
    pub host_ready: Arc<AtomicBool>,
    pub privacy_curtain_active: Arc<AtomicBool>,
    pub deactivate_curtain_requested: Arc<AtomicBool>,
    pub temp_password: Arc<Mutex<String>>,
    pub password_policy: Arc<Mutex<PasswordPolicy>>,
    pub settings: Arc<Mutex<HostSettings>>,
    pub incoming_sessions: Arc<Mutex<HashMap<String, IncomingSessionHandle>>>,
    pub shutdown_tx: Arc<Mutex<Option<watch::Sender<bool>>>>,
    pub pin_failures: Arc<Mutex<(u32, Option<Instant>)>>,
    pub update_in_progress: Arc<AtomicBool>,
    pub machine_key: Arc<ed25519_dalek::SigningKey>,
}

impl std::fmt::Debug for HostIpcState {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("HostIpcState")
            .field("device_code", &self.device_code)
            .field("hostname", &self.hostname)
            .field("is_portable", &self.is_portable)
            .finish()
    }
}

impl HostIpcState {
    pub fn new(device_code: String) -> Self {
        Self::with_config(
            device_code,
            std::env::var("COMPUTERNAME").unwrap_or_else(|_| "bvdkkh-workstation".into()),
            crate::cli::default_data_dir(),
            false,
            PasswordPolicy::default(),
            HostSettings::default(),
        )
    }

    pub fn with_config(
        device_code: String,
        hostname: String,
        data_dir: PathBuf,
        is_portable: bool,
        policy: PasswordPolicy,
        settings: HostSettings,
    ) -> Self {
        let temp_len = settings.temp_password_len;
        let numeric_only = settings.numeric_temp_password;
        let vip = policy.vip_locked;
        let machine_key = crate::machine_key::load_or_create_machine_key(&data_dir)
            .unwrap_or_else(|_| ed25519_dalek::SigningKey::generate(&mut OsRng));
        Self {
            device_code,
            hostname,
            api_route: Arc::new(Mutex::new("internal".to_string())),
            data_dir,
            is_portable,
            vip_locked: Arc::new(AtomicBool::new(vip)),
            host_ready: Arc::new(AtomicBool::new(false)),
            privacy_curtain_active: Arc::new(AtomicBool::new(false)),
            deactivate_curtain_requested: Arc::new(AtomicBool::new(false)),
            temp_password: Arc::new(Mutex::new(generate_temp_password_with_options(
                temp_len,
                numeric_only,
            ))),
            password_policy: Arc::new(Mutex::new(policy)),
            settings: Arc::new(Mutex::new(settings)),
            incoming_sessions: Arc::new(Mutex::new(HashMap::new())),
            shutdown_tx: Arc::new(Mutex::new(None)),
            pin_failures: Arc::new(Mutex::new((0, None))),
            update_in_progress: Arc::new(AtomicBool::new(false)),
            machine_key: Arc::new(machine_key),
        }
    }

    pub fn active_session_count(&self) -> usize {
        self.incoming_sessions.lock().map(|m| m.len()).unwrap_or(0)
    }

    pub fn set_shutdown_tx(&self, tx: watch::Sender<bool>) {
        if let Ok(mut guard) = self.shutdown_tx.lock() {
            *guard = Some(tx);
        }
    }

    pub fn take_deactivate_curtain_request(&self) -> bool {
        self.deactivate_curtain_requested
            .swap(false, Ordering::AcqRel)
    }

    pub fn current_temp_password(&self) -> String {
        self.temp_password
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }

    pub fn current_policy(&self) -> PasswordPolicy {
        self.password_policy
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }

    pub fn current_settings(&self) -> HostSettings {
        self.settings.lock().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn snapshot_incoming_sessions(&self) -> Vec<IncomingSessionInfo> {
        self.incoming_sessions
            .lock()
            .map(|m| m.values().map(|v| v.info.clone()).collect())
            .unwrap_or_default()
    }

    pub fn snapshot_status(&self) -> IpcStatusPayload {
        let mut settings = self.current_settings();
        settings.proxy_password = String::new();
        let policy = self.current_policy();
        let incoming = self.snapshot_incoming_sessions();
        let api_route = self
            .api_route
            .lock()
            .map(|s| s.clone())
            .unwrap_or_else(|_| "internal".into());

        IpcStatusPayload {
            device_code: self.device_code.clone(),
            hostname: self.hostname.clone(),
            host_ready: self.host_ready.load(Ordering::Acquire),
            api_route,
            service_installed: crate::service_win::is_service_installed(),
            service_running: crate::service_win::is_service_running(),
            is_portable: self.is_portable,
            temp_password: self.current_temp_password(),
            has_custom_password: policy.custom_password_sha256.is_some(),
            password_mode: enum_str(&settings.password_mode),
            access_mode: enum_str(&settings.access_mode),
            privacy_curtain_active: self.privacy_curtain_active.load(Ordering::Acquire),
            vip_locked: self.vip_locked.load(Ordering::Acquire) || policy.vip_locked,
            has_unlock_pin: load_unlock_pin_hash(&self.data_dir).is_some(),
            incoming_sessions: incoming,
            settings,
            version: env!("CARGO_PKG_VERSION").to_string(),
        }
    }

    pub fn register_pending_incoming(
        &self,
        session_id: String,
        caller_name: String,
        peer_ip: String,
    ) -> oneshot::Receiver<bool> {
        self.register_pending_incoming_with_meta(
            session_id,
            IncomingCallerMeta {
                caller_name,
                peer_ip,
                session_mode: "desktop".to_string(),
                is_priority: false,
                auth_kind: "click_accept".to_string(),
                ..Default::default()
            },
        )
    }

    pub fn register_pending_incoming_with_meta(
        &self,
        session_id: String,
        meta: IncomingCallerMeta,
    ) -> oneshot::Receiver<bool> {
        let (tx, rx) = oneshot::channel();
        let (allow_input, allow_clipboard, allow_file_transfer, allow_audio) =
            profile_permissions(&self.current_settings());
        let entry = IncomingSessionHandle {
            info: IncomingSessionInfo {
                session_id: session_id.clone(),
                caller_name: meta.caller_name,
                peer_ip: meta.peer_ip,
                state: "pending".to_string(),
                allow_input,
                allow_clipboard,
                allow_file_transfer,
                allow_audio,
                chat_messages: Vec::new(),
                caller_hostname: meta.caller_hostname,
                caller_device_code: meta.caller_device_code,
                session_mode: if meta.session_mode.trim().is_empty() {
                    "desktop".to_string()
                } else {
                    meta.session_mode
                },
                is_priority: meta.is_priority,
                auth_kind: meta.auth_kind,
            },
            decision_tx: Some(tx),
            disconnect_tx: None,
            outbound_chat_tx: None,
        };
        if let Ok(mut map) = self.incoming_sessions.lock() {
            map.insert(session_id, entry);
        }
        rx
    }

    pub fn mark_incoming_active(
        &self,
        session_id: &str,
        caller_name: String,
        peer_ip: String,
        disconnect_tx: watch::Sender<bool>,
        outbound_chat_tx: mpsc::UnboundedSender<String>,
    ) {
        self.mark_incoming_active_with_meta(
            session_id,
            IncomingCallerMeta {
                caller_name,
                peer_ip,
                session_mode: "desktop".to_string(),
                ..Default::default()
            },
            disconnect_tx,
            outbound_chat_tx,
        );
    }

    pub fn mark_incoming_active_with_meta(
        &self,
        session_id: &str,
        meta: IncomingCallerMeta,
        disconnect_tx: watch::Sender<bool>,
        outbound_chat_tx: mpsc::UnboundedSender<String>,
    ) {
        let (allow_input, allow_clipboard, allow_file_transfer, allow_audio) =
            profile_permissions(&self.current_settings());
        let mode_str = if meta.session_mode.trim().is_empty() {
            "desktop".to_string()
        } else {
            meta.session_mode
        };
        if let Ok(mut map) = self.incoming_sessions.lock() {
            let entry =
                map.entry(session_id.to_string())
                    .or_insert_with(|| IncomingSessionHandle {
                        info: IncomingSessionInfo {
                            session_id: session_id.to_string(),
                            caller_name: meta.caller_name.clone(),
                            peer_ip: meta.peer_ip.clone(),
                            state: "active".to_string(),
                            allow_input,
                            allow_clipboard,
                            allow_file_transfer,
                            allow_audio,
                            chat_messages: Vec::new(),
                            caller_hostname: meta.caller_hostname.clone(),
                            caller_device_code: meta.caller_device_code.clone(),
                            session_mode: mode_str.clone(),
                            is_priority: meta.is_priority,
                            auth_kind: meta.auth_kind.clone(),
                        },
                        decision_tx: None,
                        disconnect_tx: None,
                        outbound_chat_tx: None,
                    });
            entry.info.state = "active".to_string();
            entry.info.caller_name = meta.caller_name;
            if !meta.peer_ip.is_empty() {
                entry.info.peer_ip = meta.peer_ip;
            }
            if !meta.caller_hostname.is_empty() {
                entry.info.caller_hostname = meta.caller_hostname;
            }
            if !meta.caller_device_code.is_empty() {
                entry.info.caller_device_code = meta.caller_device_code;
            }
            entry.info.session_mode = mode_str;
            entry.info.is_priority = meta.is_priority;
            if !meta.auth_kind.is_empty() {
                entry.info.auth_kind = meta.auth_kind;
            }
            entry.disconnect_tx = Some(disconnect_tx);
            entry.outbound_chat_tx = Some(outbound_chat_tx);
        }
    }

    pub fn decide_incoming(&self, session_id: &str, accept: bool) -> bool {
        let mut found = false;
        if let Ok(mut map) = self.incoming_sessions.lock()
            && let Some(entry) = map.get_mut(session_id)
        {
            if let Some(tx) = entry.decision_tx.take() {
                let _ = tx.send(accept);
                found = true;
            }
            if !accept {
                map.remove(session_id);
            }
        }
        found
    }

    pub fn disconnect_incoming(&self, session_id: &str) -> bool {
        let mut found = false;
        if let Ok(mut map) = self.incoming_sessions.lock()
            && let Some(entry) = map.remove(session_id)
        {
            if let Some(tx) = entry.disconnect_tx {
                let _ = tx.send(true);
            }
            found = true;
        }
        found
    }

    pub fn remove_incoming(&self, session_id: &str) {
        if let Ok(mut map) = self.incoming_sessions.lock() {
            map.remove(session_id);
        }
    }

    pub fn push_incoming_chat(
        &self,
        session_id: &str,
        sender: String,
        text: String,
        timestamp_ms: i64,
    ) {
        if let Ok(mut map) = self.incoming_sessions.lock()
            && let Some(entry) = map.get_mut(session_id)
        {
            entry.info.chat_messages.push(IncomingChatItem {
                sender,
                text,
                timestamp_ms,
            });
        }
    }

    pub fn session_permissions(&self, session_id: &str) -> (bool, bool, bool, bool) {
        if let Ok(map) = self.incoming_sessions.lock()
            && let Some(entry) = map.get(session_id)
        {
            return (
                entry.info.allow_input,
                entry.info.allow_clipboard,
                entry.info.allow_file_transfer,
                entry.info.allow_audio,
            );
        }
        profile_permissions(&self.current_settings())
    }
}

fn profile_permissions(s: &HostSettings) -> (bool, bool, bool, bool) {
    match s.permission_profile.as_str() {
        "full" => (true, true, true, true),
        "view" => (false, false, false, false),
        _ => (
            s.allow_keyboard,
            s.allow_clipboard,
            s.allow_file_transfer,
            s.allow_audio,
        ),
    }
}

fn enum_str<T: serde::Serialize>(val: &T) -> String {
    serde_json::to_value(val)
        .ok()
        .and_then(|v| v.as_str().map(ToOwned::to_owned))
        .unwrap_or_else(|| "both".into())
}

fn generate_token() -> String {
    let mut bytes = [0u8; 32];
    OsRng.fill_bytes(&mut bytes);
    let mut out = String::with_capacity(64);
    for b in bytes {
        out.push_str(&format!("{b:02x}"));
    }
    out
}

/// Spawns the loopback IPC listener on `127.0.0.1:0` and persists `bvdkkh_ipc.json`.
pub fn spawn_ipc_server(
    data_dir: PathBuf,
    state: Arc<HostIpcState>,
    shutdown_rx: watch::Receiver<bool>,
) -> std::io::Result<std::thread::JoinHandle<()>> {
    std::fs::create_dir_all(&data_dir)?;
    let _ = workspace_agent::win_acl::harden_directory_acl(&data_dir, true);
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    listener.set_nonblocking(true)?;
    let token = generate_token();
    let ep_file = ipc_endpoint_path(&data_dir);
    let ep = IpcEndpoint {
        port,
        token: token.clone(),
        pid: std::process::id(),
    };
    let json = serde_json::to_vec(&ep).unwrap_or_default();
    std::fs::write(&ep_file, json)?;
    let _ = workspace_agent::win_acl::harden_file_acl(&ep_file, true);

    let handle = std::thread::Builder::new()
        .name("workspace-host-ipc".into())
        .spawn(move || {
            while !*shutdown_rx.borrow() {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
                        let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
                        handle_connection(&mut stream, &token, &state);
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(Duration::from_millis(50));
                    }
                    Err(_) => break,
                }
            }
            let _ = std::fs::remove_file(&ep_file);
        })?;
    Ok(handle)
}

fn ok_with_status(state: &HostIpcState, message: impl Into<String>) -> IpcResponse {
    let status = state.snapshot_status();
    IpcResponse {
        ok: true,
        device_code: status.device_code.clone(),
        host_ready: status.host_ready,
        privacy_curtain_active: status.privacy_curtain_active,
        message: message.into(),
        status: Some(status),
        data: serde_json::Value::Null,
    }
}

fn err_with_status(state: &HostIpcState, message: impl Into<String>) -> IpcResponse {
    let status = state.snapshot_status();
    IpcResponse {
        ok: false,
        device_code: status.device_code.clone(),
        host_ready: status.host_ready,
        privacy_curtain_active: status.privacy_curtain_active,
        message: message.into(),
        status: Some(status),
        data: serde_json::Value::Null,
    }
}

fn handle_connection(stream: &mut TcpStream, expected_token: &str, state: &HostIpcState) {
    let Ok(cloned) = stream.try_clone() else {
        return;
    };
    let mut reader = BufReader::new(cloned.take(64 * 1024));
    let mut line = String::new();
    if reader.read_line(&mut line).is_err() {
        return;
    }
    let resp = match serde_json::from_str::<IpcRequest>(line.trim()) {
        Ok(req)
            if req.token.len() == expected_token.len()
                && bool::from(req.token.as_bytes().ct_eq(expected_token.as_bytes())) =>
        {
            dispatch_command(state, &req.cmd, req.payload)
        }
        _ => IpcResponse {
            ok: false,
            device_code: String::new(),
            host_ready: false,
            privacy_curtain_active: false,
            message: "unauthorized or invalid json".into(),
            status: None,
            data: serde_json::Value::Null,
        },
    };
    if let Ok(mut bytes) = serde_json::to_vec(&resp) {
        bytes.push(b'\n');
        let _ = stream.write_all(&bytes);
        let _ = stream.flush();
    }
}

fn is_pin_rate_limited(state: &HostIpcState) -> bool {
    let Ok(mut guard) = state.pin_failures.lock() else {
        return false;
    };
    if let Some(last) = guard.1 {
        if Instant::now().duration_since(last) >= Duration::from_secs(60) {
            *guard = (0, None);
            return false;
        }
        return guard.0 >= 5;
    }
    false
}

fn record_pin_failure(state: &HostIpcState) {
    if let Ok(mut guard) = state.pin_failures.lock() {
        let now = Instant::now();
        if guard
            .1
            .is_some_and(|last| now.duration_since(last) >= Duration::from_secs(60))
        {
            *guard = (1, Some(now));
        } else {
            guard.0 = guard.0.saturating_add(1);
            guard.1 = Some(now);
        }
    }
}

fn reset_pin_failures(state: &HostIpcState) {
    if let Ok(mut guard) = state.pin_failures.lock() {
        *guard = (0, None);
    }
}

fn dispatch_command(state: &HostIpcState, cmd: &str, payload: serde_json::Value) -> IpcResponse {
    match cmd {
        "status" => ok_with_status(state, "ok"),
        "sign_device_binding" => {
            let user_id_raw = payload
                .get("user_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let client_dev_raw = payload
                .get("client_device_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let nonce = payload
                .get("nonce")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            let Ok(user_id) = uuid::Uuid::parse_str(user_id_raw.trim()) else {
                return err_with_status(state, "invalid user_id uuid");
            };
            let Ok(client_device_id) = uuid::Uuid::parse_str(client_dev_raw.trim()) else {
                return err_with_status(state, "invalid client_device_id uuid");
            };
            if nonce.is_empty() || nonce.len() > 128 {
                return err_with_status(state, "invalid nonce");
            }
            let signed = crate::machine_key::sign_device_binding_challenge(
                &state.machine_key,
                &state.device_code,
                user_id,
                client_device_id,
                nonce,
            );
            let mut resp = ok_with_status(state, "device_binding_signed");
            resp.data = serde_json::to_value(signed).unwrap_or(serde_json::Value::Null);
            resp
        }
        "refresh_temp_password" => {
            let s = state.current_settings();
            let next_pw =
                generate_temp_password_with_options(s.temp_password_len, s.numeric_temp_password);
            if let Ok(mut guard) = state.temp_password.lock() {
                *guard = next_pw.clone();
            }
            let mut resp = ok_with_status(state, "temp_password_refreshed");
            resp.data = serde_json::json!({ "temp_password": next_pw });
            resp
        }
        "set_password" => {
            let pw = payload
                .get("password")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let mut policy = load_password_policy(&state.data_dir);
            policy.custom_password_sha256 = if pw.is_empty() {
                None
            } else {
                Some(hash_password_sha256(&pw))
            };
            if let Err(e) = save_password_policy(&state.data_dir, &policy) {
                return err_with_status(state, format!("save password policy failed: {e}"));
            }
            if let Ok(mut guard) = state.password_policy.lock() {
                *guard = policy;
            }
            ok_with_status(state, "password_updated")
        }
        "set_password_mode" => {
            let raw_mode = payload
                .get("mode")
                .and_then(|v| v.as_str())
                .unwrap_or("both");
            let parsed = match raw_mode {
                "one_time" => PasswordMode::OneTime,
                "permanent" => PasswordMode::Permanent,
                _ => PasswordMode::Both,
            };
            let mut settings = load_host_settings(&state.data_dir);
            let old_len = settings.temp_password_len;
            let old_num = settings.numeric_temp_password;
            settings.password_mode = parsed;
            if let Some(len) = payload.get("temp_len").and_then(|v| v.as_u64()) {
                settings.temp_password_len = (len as usize).clamp(6, 16);
            }
            if let Some(num) = payload.get("numeric_only").and_then(|v| v.as_bool()) {
                settings.numeric_temp_password = num;
            }
            if let Err(e) = save_host_settings(&state.data_dir, &settings) {
                return err_with_status(state, format!("save settings failed: {e}"));
            }
            let regen =
                settings.temp_password_len != old_len || settings.numeric_temp_password != old_num;
            let next_len = settings.temp_password_len;
            let next_num = settings.numeric_temp_password;
            if let Ok(mut guard) = state.settings.lock() {
                *guard = settings;
            }
            if regen {
                let next_pw = generate_temp_password_with_options(next_len, next_num);
                if let Ok(mut guard) = state.temp_password.lock() {
                    *guard = next_pw;
                }
            }
            ok_with_status(state, "password_mode_updated")
        }
        "set_access_mode" => {
            let raw_mode = payload
                .get("mode")
                .and_then(|v| v.as_str())
                .unwrap_or("both");
            let parsed = match raw_mode {
                "click_only" => AccessMode::ClickOnly,
                "password_only" => AccessMode::PasswordOnly,
                _ => AccessMode::Both,
            };
            let mut settings = load_host_settings(&state.data_dir);
            settings.access_mode = parsed;
            if let Err(e) = save_host_settings(&state.data_dir, &settings) {
                return err_with_status(state, format!("save settings failed: {e}"));
            }
            if let Ok(mut guard) = state.settings.lock() {
                *guard = settings;
            }
            ok_with_status(state, "access_mode_updated")
        }
        "set_unlock_pin" => {
            let pin = payload
                .get("pin")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            let pin_file = state.data_dir.join("bvdkkh_unlock_pin.sha256");
            let _ = std::fs::create_dir_all(&state.data_dir);
            let res = if pin.is_empty() {
                let _ = std::fs::remove_file(&pin_file);
                Ok(())
            } else {
                std::fs::write(&pin_file, hash_unlock_pin(pin))
            };
            match res {
                Ok(()) => ok_with_status(state, "unlock_pin_updated"),
                Err(e) => err_with_status(state, format!("save unlock pin failed: {e}")),
            }
        }
        "deactivate_curtain" => {
            if let Some(expected_hash) = load_unlock_pin_hash(&state.data_dir) {
                let pin = payload
                    .get("pin")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim();
                if pin.is_empty() || !verify_unlock_pin(pin, &expected_hash) {
                    return err_with_status(state, "invalid or missing unlock pin");
                }
            }
            state
                .deactivate_curtain_requested
                .store(true, Ordering::Release);
            state.privacy_curtain_active.store(false, Ordering::Release);
            ok_with_status(state, "deactivate_curtain_queued")
        }
        "set_privacy_curtain" => {
            let enabled = payload
                .get("enabled")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            if !enabled {
                if let Some(expected_hash) = load_unlock_pin_hash(&state.data_dir) {
                    let pin = payload
                        .get("pin")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .trim();
                    if pin.is_empty() || !verify_unlock_pin(pin, &expected_hash) {
                        return err_with_status(state, "invalid or missing unlock pin");
                    }
                }
                state
                    .deactivate_curtain_requested
                    .store(true, Ordering::Release);
            }
            state
                .privacy_curtain_active
                .store(enabled, Ordering::Release);
            ok_with_status(state, "privacy_curtain_updated")
        }
        "update_settings" => {
            if let Some(obj) = payload.as_object() {
                const PRIVILEGED_KEYS: [&str; 9] = [
                    "api_internal",
                    "api_origin",
                    "relay_host",
                    "tcp_signal_port",
                    "tcp_relay_port",
                    "ws_relay_port",
                    "allow_insecure_tls",
                    "ui_locked",
                    "tech_pin_sha256",
                ];
                if obj.keys().any(|k| PRIVILEGED_KEYS.contains(&k.as_str())) {
                    return err_with_status(
                        state,
                        "privileged setting cannot be modified via update_settings",
                    );
                }
            }
            let base = load_host_settings(&state.data_dir);
            match merge_host_settings_patch(&base, &payload) {
                Ok(mut next_settings) => {
                    if next_settings.proxy_password.is_empty() && !base.proxy_password.is_empty() {
                        next_settings.proxy_password = base.proxy_password.clone();
                    }
                    if let Err(e) = save_host_settings(&state.data_dir, &next_settings) {
                        return err_with_status(state, format!("save settings failed: {e}"));
                    }
                    let regen = next_settings.temp_password_len != base.temp_password_len
                        || next_settings.numeric_temp_password != base.numeric_temp_password;
                    let wallpaper_changed = next_settings.wallpaper_lock != base.wallpaper_lock
                        || (next_settings.wallpaper_update_on_startup
                            && !base.wallpaper_update_on_startup);
                    let next_len = next_settings.temp_password_len;
                    let next_num = next_settings.numeric_temp_password;
                    if let Ok(mut guard) = state.settings.lock() {
                        *guard = next_settings.clone();
                    }
                    if regen {
                        let next_pw = generate_temp_password_with_options(next_len, next_num);
                        if let Ok(mut guard) = state.temp_password.lock() {
                            *guard = next_pw;
                        }
                    }
                    if wallpaper_changed && !state.is_portable {
                        spawn_wallpaper_sync_thread(&state.data_dir, &next_settings);
                    }
                    ok_with_status(state, "settings_updated")
                }
                Err(e) => err_with_status(state, e),
            }
        }
        "accept_incoming" | "reject_incoming" => {
            let sid = payload
                .get("session_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let accept = cmd == "accept_incoming";
            if state.decide_incoming(sid, accept) {
                ok_with_status(
                    state,
                    if accept {
                        "incoming_accepted"
                    } else {
                        "incoming_rejected"
                    },
                )
            } else {
                err_with_status(state, "incoming session not found or already decided")
            }
        }
        "disconnect_incoming" => {
            let sid = payload
                .get("session_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if state.disconnect_incoming(sid) {
                ok_with_status(state, "incoming_disconnected")
            } else {
                err_with_status(state, "session not found")
            }
        }
        "send_incoming_chat" => {
            let sid = payload
                .get("session_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let text = payload
                .get("text")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            if text.is_empty() {
                return err_with_status(state, "empty chat message");
            }
            let now_ms = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.as_millis() as i64)
                .unwrap_or(0);
            let mut sent = false;
            if let Ok(mut map) = state.incoming_sessions.lock()
                && let Some(entry) = map.get_mut(sid)
            {
                entry.info.chat_messages.push(IncomingChatItem {
                    sender: state.hostname.clone(),
                    text: text.clone(),
                    timestamp_ms: now_ms,
                });
                if let Some(ref tx) = entry.outbound_chat_tx {
                    let _ = tx.send(text);
                }
                sent = true;
            }
            if sent {
                ok_with_status(state, "chat_sent")
            } else {
                err_with_status(state, "session not found")
            }
        }
        "set_incoming_permissions" => {
            let sid = payload
                .get("session_id")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let mut found = false;
            if let Ok(mut map) = state.incoming_sessions.lock()
                && let Some(entry) = map.get_mut(sid)
            {
                if let Some(v) = payload.get("allow_input").and_then(|v| v.as_bool()) {
                    entry.info.allow_input = v;
                }
                if let Some(v) = payload.get("allow_clipboard").and_then(|v| v.as_bool()) {
                    entry.info.allow_clipboard = v;
                }
                if let Some(v) = payload.get("allow_file_transfer").and_then(|v| v.as_bool()) {
                    entry.info.allow_file_transfer = v;
                }
                if let Some(v) = payload.get("allow_audio").and_then(|v| v.as_bool()) {
                    entry.info.allow_audio = v;
                }
                found = true;
            }
            if found {
                ok_with_status(state, "permissions_updated")
            } else {
                err_with_status(state, "session not found")
            }
        }
        "sync_wallpaper" => {
            if !state.is_portable {
                let settings = state.current_settings();
                spawn_wallpaper_sync_thread(&state.data_dir, &settings);
            }
            ok_with_status(state, "wallpaper_sync_started")
        }
        "verify_tech_pin" => {
            let pin = payload
                .get("pin")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            if is_pin_rate_limited(state) {
                return err_with_status(state, "too many failed pin attempts");
            }
            let settings = state.current_settings();
            let Some(ref expected) = settings.tech_pin_sha256 else {
                return err_with_status(state, "tech pin not configured");
            };
            if workspace_crypto::verify_secret_hash(pin, expected, None) {
                reset_pin_failures(state);
                ok_with_status(state, "tech_pin_verified")
            } else {
                record_pin_failure(state);
                err_with_status(state, "invalid tech pin")
            }
        }
        "set_tech_pin" => {
            let current_pin = payload
                .get("current_pin")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            let new_pin = payload
                .get("pin")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            if new_pin.len() < 4 {
                return err_with_status(state, "tech pin must be at least 4 characters");
            }
            let mut settings = load_host_settings(&state.data_dir);
            if let Some(ref existing) = settings.tech_pin_sha256
                && !workspace_crypto::verify_secret_hash(current_pin, existing, None)
            {
                return err_with_status(state, "invalid current tech pin");
            }
            settings.tech_pin_sha256 = Some(workspace_crypto::hash_secret_pbkdf2(new_pin));
            if let Err(e) = save_host_settings(&state.data_dir, &settings) {
                return err_with_status(state, format!("save settings failed: {e}"));
            }
            if let Ok(mut guard) = state.settings.lock() {
                *guard = settings;
            }
            ok_with_status(state, "tech_pin_updated")
        }
        "set_ui_locked" => {
            let locked = payload
                .get("locked")
                .and_then(|v| v.as_bool())
                .unwrap_or(true);
            let mut settings = load_host_settings(&state.data_dir);
            if !locked {
                if is_pin_rate_limited(state) {
                    return err_with_status(state, "too many failed pin attempts");
                }
                if let Some(ref existing) = settings.tech_pin_sha256 {
                    let pin = payload
                        .get("pin")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .trim();
                    if !workspace_crypto::verify_secret_hash(pin, existing, None) {
                        record_pin_failure(state);
                        return err_with_status(state, "invalid tech pin");
                    }
                    reset_pin_failures(state);
                }
            }
            settings.ui_locked = locked;
            if let Err(e) = save_host_settings(&state.data_dir, &settings) {
                return err_with_status(state, format!("save settings failed: {e}"));
            }
            if let Ok(mut guard) = state.settings.lock() {
                *guard = settings;
            }
            ok_with_status(state, "ui_locked_updated")
        }
        "shutdown_portable_host" => {
            if !state.is_portable {
                return err_with_status(
                    state,
                    "shutdown_portable_host is only allowed in portable mode",
                );
            }
            if let Ok(guard) = state.shutdown_tx.lock()
                && let Some(ref tx) = *guard
            {
                let _ = tx.send(true);
            }
            ok_with_status(state, "shutting_down")
        }
        "apply_update" => {
            if state.is_portable {
                return err_with_status(state, "portable mode cannot self-update service");
            }
            if state.active_session_count() > 0 {
                return err_with_status(state, "update deferred while remote session is active");
            }
            if state.update_in_progress.swap(true, Ordering::AcqRel) {
                return err_with_status(state, "update already in progress");
            }
            spawn_self_update_thread(state.clone());
            ok_with_status(state, "update_started")
        }
        other => err_with_status(state, format!("unknown command: {other}")),
    }
}

/// Spawns a background thread to fetch, SHA-256 verify, and launch a server-hosted update.
fn spawn_self_update_thread(state: HostIpcState) {
    let settings = state.current_settings();
    let data_dir = state.data_dir.clone();
    let mut bases = Vec::new();
    if !settings.api_internal.trim().is_empty() {
        bases.push(settings.api_internal.trim().to_string());
    }
    if bases.is_empty() {
        bases.push("https://172.16.3.28".to_string());
    }

    let _ = std::thread::Builder::new()
        .name("bvdkkh-self-update".into())
        .spawn(move || {
            let Ok(rt) = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
            else {
                state.update_in_progress.store(false, Ordering::Release);
                return;
            };
            rt.block_on(async move {
                let client = reqwest::Client::builder()
                    .redirect(reqwest::redirect::Policy::none())
                    .timeout(Duration::from_secs(120))
                    .build()
                    .unwrap_or_else(|_| reqwest::Client::new());
                let mut launched = false;
                for base in &bases {
                    if let Ok(Some(manifest)) =
                        workspace_agent::updater::fetch_server_update_manifest(&client, base).await
                        && workspace_agent::updater::evaluate_update_readiness(
                            env!("CARGO_PKG_VERSION"),
                            &manifest.version,
                            state.active_session_count(),
                        ) == workspace_agent::updater::UpdateState::ReadyToInstall
                        && let Ok(staged) = workspace_agent::updater::download_and_stage_update(
                            &client, base, &data_dir, &manifest,
                        )
                        .await
                        && state.active_session_count() == 0
                        && workspace_agent::updater::launch_staged_update(&staged).is_ok()
                    {
                        launched = true;
                        break;
                    }
                }
                if !launched {
                    state.update_in_progress.store(false, Ordering::Release);
                }
            });
        });
}

/// Spawns a detached thread to re-render and apply the hospital wallpaper immediately.
fn spawn_wallpaper_sync_thread(data_dir: &Path, settings: &HostSettings) {
    let dir = data_dir.to_path_buf();
    let lock_wp = settings.wallpaper_lock;
    let mut api_bases = Vec::new();
    if !settings.api_internal.trim().is_empty() {
        api_bases.push(settings.api_internal.clone());
    }
    let _ = std::thread::Builder::new()
        .name("bvdkkh-wallpaper-sync".into())
        .spawn(move || {
            let tpl = std::env::current_exe()
                .ok()
                .and_then(|p| p.parent().map(|d| d.join("assets").join("hinh_nen.jpg")))
                .filter(|p| p.exists())
                .or_else(|| {
                    let canonical =
                        PathBuf::from(r"C:\Program Files\BVDKKH-Workspace\assets\hinh_nen.jpg");
                    canonical.exists().then_some(canonical)
                });
            let _ = workspace_agent::wallpaper::sync_and_apply_hospital_wallpaper_blocking(
                &workspace_agent::wallpaper::WallpaperSyncOptions {
                    data_dir: dir,
                    bundled_template: tpl,
                    api_bases,
                    lock_wallpaper: lock_wp,
                    skip_if_unchanged: false,
                },
            );
        });
}

/// Sends a single JSON command to the running `workspace-host` IPC server.
pub fn send_ipc_command(data_dir: &Path, cmd: &str) -> Result<IpcResponse, String> {
    send_ipc_request(data_dir, cmd, serde_json::Value::Null)
}

/// Loads persisted unlock PIN SHA-256 hash (`bvdkkh_unlock_pin.sha256`), if present.
pub fn load_unlock_pin_hash(data_dir: &Path) -> Option<String> {
    let raw = std::fs::read_to_string(data_dir.join("bvdkkh_unlock_pin.sha256")).ok()?;
    let trimmed = raw.trim().to_ascii_lowercase();
    if trimmed.starts_with("pbkdf2$sha256$")
        || (trimmed.len() == 64 && trimmed.chars().all(|c| c.is_ascii_hexdigit()))
    {
        Some(trimmed)
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partial_update_settings_preserves_existing_fields() {
        let tmp = std::env::temp_dir().join(format!("bvdkkh-ipc-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();

        let init = HostSettings {
            api_internal: "http://172.16.3.99:21114".into(),
            allow_clipboard: false,
            ..Default::default()
        };
        save_host_settings(&tmp, &init).unwrap();

        let state = HostIpcState::with_config(
            "102938475".into(),
            "TEST-PC".into(),
            tmp.clone(),
            false,
            PasswordPolicy::default(),
            init,
        );

        let resp = dispatch_command(
            &state,
            "update_settings",
            serde_json::json!({ "allow_keyboard": false, "numeric_temp_password": true }),
        );
        assert!(resp.ok, "update_settings failed: {}", resp.message);
        let st = resp.status.expect("status");
        assert_eq!(st.settings.api_internal, "http://172.16.3.99:21114");
        assert!(!st.settings.allow_clipboard);
        assert!(!st.settings.allow_keyboard);
        assert!(st.settings.numeric_temp_password);
        assert!(st.temp_password.chars().all(|c| c.is_ascii_digit()));

        let resp2 = dispatch_command(
            &state,
            "set_password_mode",
            serde_json::json!({ "mode": "one_time", "temp_len": 8, "numeric_only": true }),
        );
        assert!(resp2.ok);
        let st2 = resp2.status.unwrap();
        assert_eq!(st2.password_mode, "one_time");
        assert_eq!(st2.temp_password.len(), 8);

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
