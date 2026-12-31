//! Clean-room full-duplex host remote session engine:
//! Capture (DXGI/GDI/Synthetic) -> OpenH264 Encode -> X25519+ChaCha20 E2EE ->
//! WS/TCP Relay <-> Input Injection, Control, File Transfer, Audio, Ping/Pong.

use crate::ipc::IncomingCallerMeta;
use serde::Deserialize;
use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, watch};
use workspace_agent::identity::{
    AccessMode, PasswordPolicy, PasswordVerifyResult, hash_password_sha256,
    verify_session_password, verify_session_password_with_temp,
};
use workspace_agent::privacy_curtain::PrivacyCurtainController;
use workspace_capture::{DisplayMonitor, ScreenCapturer, SyntheticCapturer};
use workspace_codec::{
    DynamicVideoEncoder, QualityController, VideoEncoder, color::scale_bgra_max_width,
    negotiate_codec, probe_host_capabilities, recommend_preset,
};
use workspace_crypto::EphemeralKeyPair;
use workspace_proto::{
    Channel, ControlMsg, DisplayInfo, DisplayResolution, FileChunkHeader, FileControlMsg, Frame,
    InputMsg, MAX_FILE_CHUNK_BYTES, PeerInfo, PeerRole, PingPayload, SessionMode, SignalingMsg,
    SystemActionKind, VideoPacketHeader, WindowsSessionInfo, decode_file_chunk, encode_file_chunk,
    encode_video_payload,
};
use workspace_transport::{
    ClipboardGuard, EncryptedSessionStream, FileSystemHandler, FrameTransport, HostRelayClient,
    TransportError,
};

pub struct HostSessionConfig {
    pub tcp_signal_addr: String,
    pub tcp_relay_addr: String,
    pub device_code: String,
    pub device_jwt: String,
    pub hostname: String,
    pub password_policy: PasswordPolicy,
    pub expected_password: Option<String>,
}

#[derive(Debug, Clone)]
pub struct HostRuntimeConfig {
    pub signal_endpoint: String,
    pub relay_endpoint: String,
    pub device_code: String,
    pub device_jwt: String,
    pub hostname: String,
    pub password_policy: PasswordPolicy,
    pub expected_password: Option<String>,
    pub use_synthetic: bool,
    pub enable_audio: bool,
    pub once: bool,
    pub unlock_pin_hash: Option<String>,
    pub ipc_state: Option<Arc<crate::ipc::HostIpcState>>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct AgentRegisterData {
    pub device_code: String,
    #[serde(default)]
    pub is_vip: bool,
    #[serde(default)]
    pub relay_ws_url: String,
    #[serde(default)]
    pub heartbeat_interval_secs: u64,
    pub device_token: String,
}

pub fn is_ws_endpoint(endpoint: &str) -> bool {
    let low = endpoint.trim().to_ascii_lowercase();
    low.starts_with("ws://") || low.starts_with("wss://")
}

/// Derives default WebSocket proxy URLs (`/ws/bvdkkh/host` and `/ws/bvdkkh/relay`)
/// from an HTTP(S) `api_base`.
pub fn derive_ws_endpoints_from_api(api_base: &str) -> (String, String) {
    let trimmed = api_base.trim().trim_end_matches('/');
    let ws_base = if let Some(rest) = trimmed.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        trimmed.to_string()
    };
    let root = ws_base.trim_end_matches("/ws/bvdkkh");
    (
        format!("{root}/ws/bvdkkh/host"),
        format!("{root}/ws/bvdkkh/relay"),
    )
}

/// Registers host with `workspace_server` `POST /api/v1/agent/register` using its
/// Ed25519 Machine Principal keypair to obtain a 24h `device_token`.
#[allow(clippy::too_many_arguments)]
pub async fn register_agent_http(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    hostname: &str,
    version: &str,
    machine_key: &ed25519_dalek::SigningKey,
    ip_address: Option<&str>,
    managed_password: Option<&str>,
) -> Result<AgentRegisterData, String> {
    let url = format!("{}/api/v1/agent/register", api_base.trim_end_matches('/'));
    let payload = crate::machine_key::build_signed_register_request(
        machine_key,
        device_code,
        machine_guid,
        hostname,
        std::env::consts::OS,
        version,
        ip_address,
        managed_password,
    );

    let resp = client
        .post(&url)
        .json(&payload)
        .send()
        .await
        .map_err(|e| format!("register_agent_http request failed: {e}"))?;
    let status = resp.status();
    let body = resp
        .text()
        .await
        .map_err(|e| format!("register_agent_http body read failed (HTTP {status}): {e}"))?;
    if !status.is_success() {
        let detail = body
            .chars()
            .take(160)
            .collect::<String>()
            .replace('\n', " ");
        return Err(format!("register_agent_http HTTP {status}: {detail}"));
    }
    serde_json::from_str::<AgentRegisterData>(&body)
        .map_err(|e| format!("register_agent_http bad JSON (HTTP {status}): {e}"))
}

/// Validates an incoming viewer password against VIP Lock + hospital password policy.
pub fn authorize_viewer_password(
    device_code: &str,
    provided_password: &str,
    policy: &PasswordPolicy,
) -> bool {
    matches!(
        verify_session_password(device_code, provided_password, policy),
        PasswordVerifyResult::ValidCustom | PasswordVerifyResult::ValidManaged
    )
}

/// Registers host on TCP signaling and serves one incoming viewer session over E2EE relay.
pub async fn run_host_once(cfg: HostSessionConfig) -> Result<(), TransportError> {
    let (_tx, rx) = watch::channel(false);
    let mut policy = cfg.password_policy;
    if let Some(ref pw) = cfg.expected_password
        && policy.custom_password_sha256.is_none()
    {
        policy.custom_password_sha256 = Some(hash_password_sha256(pw));
    }
    run_host_loop(
        HostRuntimeConfig {
            signal_endpoint: cfg.tcp_signal_addr,
            relay_endpoint: cfg.tcp_relay_addr,
            device_code: cfg.device_code,
            device_jwt: cfg.device_jwt,
            hostname: cfg.hostname,
            password_policy: policy,
            expected_password: cfg.expected_password,
            use_synthetic: true,
            enable_audio: false,
            once: true,
            unlock_pin_hash: None,
            ipc_state: None,
        },
        rx,
    )
    .await
}

fn synthetic_env_enabled() -> bool {
    matches!(
        std::env::var("BVDKKH_SYNTHETIC_CAPTURE")
            .ok()
            .as_deref()
            .map(str::trim),
        Some("1") | Some("true") | Some("TRUE")
    )
}

fn build_capturer(display_idx: u32, use_synthetic: bool) -> Box<dyn ScreenCapturer> {
    if use_synthetic {
        return Box::new(SyntheticCapturer::new(1280, 720));
    }
    #[cfg(windows)]
    {
        Box::new(workspace_capture::win_dxgi::AutoWindowsCapturer::new(
            display_idx,
        ))
    }
    #[cfg(not(windows))]
    {
        let _ = display_idx;
        Box::new(SyntheticCapturer::new(1280, 720))
    }
}

fn map_display_monitors(list: Vec<DisplayMonitor>) -> Vec<DisplayInfo> {
    list.into_iter()
        .map(|d| DisplayInfo {
            index: d.index,
            x: d.x,
            y: d.y,
            width: d.width,
            height: d.height,
            name: d.name,
            scale: d.scale_percent,
            resolutions: d
                .supported_modes
                .into_iter()
                .map(|(width, height)| DisplayResolution { width, height })
                .collect(),
        })
        .collect()
}

fn enumerate_peer_displays(use_synthetic: bool) -> Vec<DisplayInfo> {
    let cap = build_capturer(0, use_synthetic);
    let list: Vec<DisplayMonitor> = cap.enumerate_displays().unwrap_or_default();
    map_display_monitors(list)
}

fn enumerate_peer_sessions(use_synthetic: bool) -> Vec<WindowsSessionInfo> {
    if use_synthetic {
        return Vec::new();
    }
    #[cfg(windows)]
    {
        use workspace_input::InputInjector;
        workspace_input::win_input::WindowsInputInjector::new()
            .enumerate_sessions()
            .unwrap_or_default()
    }
    #[cfg(not(windows))]
    {
        Vec::new()
    }
}

/// Performs RelayBind + X25519 handshake while strictly enforcing `PasswordPolicy`
/// and `auto_auth_allowed` (VIP-locked devices NEVER permit `auto_auth`).
#[allow(clippy::too_many_arguments)]
async fn accept_relay_and_verify_handshake(
    mut relay_transport: FrameTransport,
    session_id: String,
    relay_token: String,
    peer_info: PeerInfo,
    device_code: &str,
    policy: &PasswordPolicy,
    expected_password: Option<&str>,
    auto_auth_allowed: bool,
    relay_caller_hint: Option<(String, String, SessionMode)>,
    ipc_state: Option<&crate::ipc::HostIpcState>,
) -> Result<
    (
        EncryptedSessionStream,
        Vec<String>,
        Vec<String>,
        IncomingCallerMeta,
    ),
    TransportError,
> {
    relay_transport
        .send_frame(Frame::json(
            Channel::Signaling,
            &SignalingMsg::RelayBind {
                session_id: session_id.clone(),
                relay_token,
                role: PeerRole::Host,
            },
        )?)
        .await?;

    let bound = relay_transport.recv_frame().await?;
    if !matches!(
        bound.parse_json::<SignalingMsg>()?,
        SignalingMsg::RelayBound { .. }
    ) {
        return Err(TransportError::Closed);
    }

    verify_auth_and_establish_e2ee(
        relay_transport,
        session_id,
        String::new(),
        peer_info,
        device_code,
        policy,
        expected_password,
        auto_auth_allowed,
        relay_caller_hint,
        ipc_state,
    )
    .await
}

/// Shared X25519 + password/click-accept handshake used by both Relay and Direct LAN TCP.
#[allow(clippy::too_many_arguments)]
async fn verify_auth_and_establish_e2ee(
    mut transport: FrameTransport,
    _session_id: String,
    peer_ip: String,
    mut peer_info: PeerInfo,
    device_code: &str,
    policy: &PasswordPolicy,
    expected_password: Option<&str>,
    auto_auth_allowed: bool,
    relay_caller_hint: Option<(String, String, SessionMode)>,
    ipc_state: Option<&crate::ipc::HostIpcState>,
) -> Result<
    (
        EncryptedSessionStream,
        Vec<String>,
        Vec<String>,
        IncomingCallerMeta,
    ),
    TransportError,
> {
    if let (Some(st), Ok(ip)) = (ipc_state, peer_ip.parse::<std::net::IpAddr>()) {
        let live_wl = st.current_settings().ip_whitelist;
        if !workspace_transport::lan_direct::ip_matches_whitelist(ip, &live_wl) {
            let reason = "peer IP is not in ip_whitelist";
            let _ = transport
                .send_frame(Frame::json(
                    Channel::Control,
                    &ControlMsg::AuthResult {
                        success: false,
                        error: Some(reason.to_string()),
                        peer_info: None,
                        ephemeral_public_key: None,
                    },
                )?)
                .await;
            return Err(TransportError::AuthFailed(reason.to_string()));
        }
    }

    let auth_frame = tokio::time::timeout(Duration::from_secs(10), transport.recv_frame())
        .await
        .map_err(|_| TransportError::AuthFailed("auth request timed out".into()))??;
    let ControlMsg::AuthRequest {
        password,
        auto_auth,
        ephemeral_public_key,
        viewer_codecs,
        viewer_hw_codecs,
        tech_auth_proof,
        viewer_name,
        viewer_hostname,
        viewer_device_code,
        session_mode,
    } = auth_frame.parse_json::<ControlMsg>()?
    else {
        return Err(TransportError::AuthFailed("expected AuthRequest".into()));
    };

    if is_peer_auth_blocked(&peer_ip) {
        return Err(TransportError::AuthFailed(
            "too many failed authentication attempts; try again later".into(),
        ));
    }

    let is_vip = policy.vip_locked || ipc_state.is_some_and(|st| st.current_policy().vip_locked);
    // `auto_auth_allowed` is asserted strictly by `workspace_relay` after verifying a
    // short-lived Ed25519 Relay JWT minted by `workspace_server` (RBAC + VIP allowlist).
    // Direct LAN TCP always passes `auto_auth_allowed = false`.
    let effective_auto_auth = auto_auth && auto_auth_allowed;
    let has_tech_proof = tech_auth_proof
        .as_deref()
        .is_some_and(|s| !s.trim().is_empty());
    let verified_tech_auth = !is_vip
        && tech_auth_proof.as_deref().is_some_and(|proof| {
            workspace_crypto::verify_technician_auth_proof(&ephemeral_public_key, proof)
        });

    let auth_kind = if effective_auto_auth {
        "admin_auto"
    } else if verified_tech_auth {
        "technician"
    } else {
        "password"
    };
    let mut is_priority = verified_tech_auth || effective_auto_auth;

    let auth_ok = if is_priority {
        true
    } else if is_vip || has_tech_proof {
        false
    } else if let Some(pw) = password.as_deref().filter(|s| !s.is_empty()) {
        if let Some(st) = ipc_state {
            let live_policy = st.current_policy();
            let live_settings = st.current_settings();
            if live_settings.access_mode == AccessMode::ClickOnly || live_policy.vip_locked {
                false
            } else {
                let temp = st.current_temp_password();
                let ok = matches!(
                    verify_session_password_with_temp(
                        device_code,
                        pw,
                        Some(&temp),
                        &live_policy,
                        live_settings.password_mode,
                    ),
                    PasswordVerifyResult::ValidCustom
                        | PasswordVerifyResult::ValidManaged
                        | PasswordVerifyResult::ValidOneTime
                );
                if ok {
                    is_priority = true;
                }
                ok
            }
        } else {
            let mut effective_policy = policy.clone();
            if effective_policy.custom_password_sha256.is_none()
                && let Some(exp) = expected_password
            {
                effective_policy.custom_password_sha256 = Some(hash_password_sha256(exp));
            }
            let ok = authorize_viewer_password(device_code, pw, &effective_policy);
            if ok {
                is_priority = true;
            }
            ok
        }
    } else {
        false
    };

    let (hint_actor, hint_viewer_id, hint_mode) = match relay_caller_hint {
        Some((actor, vid, mode)) => (
            actor,
            vid,
            match mode {
                SessionMode::FileTransfer => "file_transfer".to_string(),
                SessionMode::Desktop => "desktop".to_string(),
            },
        ),
        None => (String::new(), String::new(), "desktop".to_string()),
    };
    let clean_str = |opt: Option<String>| -> String {
        opt.map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_default()
    };
    let resolved_hostname = clean_str(viewer_hostname);
    let resolved_device_code = clean_str(viewer_device_code);
    let resolved_mode = {
        let m = clean_str(session_mode);
        if m.is_empty() { hint_mode } else { m }
    };
    let resolved_name = {
        let req_name = clean_str(viewer_name);
        if !hint_actor.trim().is_empty() {
            hint_actor.trim().to_string()
        } else if !req_name.is_empty() {
            req_name
        } else if !resolved_hostname.is_empty() {
            resolved_hostname.clone()
        } else if verified_tech_auth {
            "Kỹ thuật viên".to_string()
        } else if !peer_ip.is_empty() {
            format!("Máy {peer_ip}")
        } else if !hint_viewer_id.trim().is_empty() {
            format!("Người dùng #{}", hint_viewer_id.trim())
        } else {
            "Người dùng từ xa".to_string()
        }
    };

    // Forced manual click-to-accept confirmation popups are removed by design.
    // Authorized sessions enter immediately with a compact non-blocking status banner
    // on the target screen and full immutable audit logging.

    if !auth_ok {
        record_peer_auth_failure(&peer_ip);
        let reason = if is_vip {
            "VIP lock denies automatic or password authentication"
        } else if has_tech_proof {
            "invalid technician auth proof"
        } else {
            "invalid password"
        };
        let _ = transport
            .send_frame(Frame::json(
                Channel::Control,
                &ControlMsg::AuthResult {
                    success: false,
                    error: Some(reason.to_string()),
                    peer_info: None,
                    ephemeral_public_key: None,
                },
            )?)
            .await;
        return Err(TransportError::AuthFailed(reason.to_string()));
    }
    reset_peer_auth_failures(&peer_ip);

    let host_kp = EphemeralKeyPair::generate();
    let host_pub = host_kp.public_bytes();
    let cipher = host_kp.derive_session_cipher(ephemeral_public_key, false)?;

    if let Some(ref caps) = peer_info.capabilities {
        let (init_codec, _) =
            negotiate_codec("auto", caps, &viewer_codecs, &viewer_hw_codecs, false);
        peer_info.active_codec = Some(init_codec.as_wire_name().to_string());
    }

    transport
        .send_frame(Frame::json(
            Channel::Control,
            &ControlMsg::AuthResult {
                success: true,
                error: None,
                peer_info: Some(peer_info),
                ephemeral_public_key: Some(host_pub),
            },
        )?)
        .await?;

    let caller_meta = IncomingCallerMeta {
        caller_name: resolved_name,
        caller_hostname: resolved_hostname,
        caller_device_code: resolved_device_code,
        peer_ip,
        session_mode: resolved_mode,
        is_priority,
        auth_kind: auth_kind.to_string(),
    };

    Ok((
        EncryptedSessionStream::new(transport, cipher),
        viewer_codecs,
        viewer_hw_codecs,
        caller_meta,
    ))
}

struct ActiveUpload {
    file: File,
    written: u64,
    expected: u64,
}

const MAX_UPLOAD_BYTES: u64 = 16 * 1024 * 1024 * 1024;
const MAX_UPLOAD_SPARSE_GAP: u64 = 16 * 1024 * 1024;

static AUTH_FAILURES: std::sync::OnceLock<std::sync::Mutex<HashMap<String, (u32, Instant)>>> =
    std::sync::OnceLock::new();

fn is_peer_auth_blocked(peer_ip: &str) -> bool {
    if peer_ip.is_empty() {
        return false;
    }
    let map = AUTH_FAILURES.get_or_init(|| std::sync::Mutex::new(HashMap::new()));
    let Ok(mut guard) = map.lock() else {
        return false;
    };
    let now = Instant::now();
    if let Some((count, last)) = guard.get(peer_ip).copied() {
        if now.duration_since(last) >= Duration::from_secs(60) {
            guard.remove(peer_ip);
            return false;
        }
        return count >= 5;
    }
    false
}

fn record_peer_auth_failure(peer_ip: &str) {
    if peer_ip.is_empty() {
        return;
    }
    let map = AUTH_FAILURES.get_or_init(|| std::sync::Mutex::new(HashMap::new()));
    if let Ok(mut guard) = map.lock() {
        let now = Instant::now();
        let entry = guard.entry(peer_ip.to_string()).or_insert((0, now));
        if now.duration_since(entry.1) >= Duration::from_secs(60) {
            *entry = (1, now);
        } else {
            entry.0 = entry.0.saturating_add(1);
            entry.1 = now;
        }
    }
}

fn reset_peer_auth_failures(peer_ip: &str) {
    if peer_ip.is_empty() {
        return;
    }
    let map = AUTH_FAILURES.get_or_init(|| std::sync::Mutex::new(HashMap::new()));
    if let Ok(mut guard) = map.lock() {
        guard.remove(peer_ip);
    }
}

fn send_json_try<T: serde::Serialize>(
    out_tx: &mpsc::Sender<(Channel, Vec<u8>)>,
    channel: Channel,
    value: &T,
) {
    if let Ok(bytes) = serde_json::to_vec(value) {
        let _ = out_tx.try_send((channel, bytes));
    }
}

async fn send_json_await<T: serde::Serialize>(
    out_tx: &mpsc::Sender<(Channel, Vec<u8>)>,
    channel: Channel,
    value: &T,
) {
    if let Ok(bytes) = serde_json::to_vec(value) {
        let _ = out_tx.send((channel, bytes)).await;
    }
}

#[cfg(windows)]
fn apply_input_msg(msg: &InputMsg, use_synthetic: bool) {
    if use_synthetic {
        return;
    }
    use workspace_input::InputInjector;
    let mut injector = workspace_input::win_input::WindowsInputInjector::new();
    let res = match msg {
        InputMsg::Mouse(m) => injector.inject_mouse(m),
        InputMsg::Key(k) => injector.inject_key(k),
        InputMsg::PasteText { text } => injector.inject_paste_text(text),
    };
    if let Err(err) = res {
        tracing::debug!(%err, "Input injection failed");
    }
}

#[cfg(not(windows))]
fn apply_input_msg(_msg: &InputMsg, _use_synthetic: bool) {}

fn handle_system_action(action: SystemActionKind, use_synthetic: bool) -> Option<ControlMsg> {
    if use_synthetic {
        return matches!(
            action,
            SystemActionKind::ElevateDirect | SystemActionKind::ElevateCredentials
        )
        .then(|| ControlMsg::ElevationResponse {
            status: "ok".to_string(),
        });
    }
    #[cfg(windows)]
    {
        use workspace_input::InputInjector;
        let injector = workspace_input::win_input::WindowsInputInjector::new();
        match action {
            SystemActionKind::CtrlAltDel => {
                if let Err(err) = injector.send_ctrl_alt_del() {
                    tracing::warn!(%err, "Ctrl+Alt+Del injection failed");
                }
            }
            SystemActionKind::LockScreen => {
                if let Err(err) = injector.lock_workstation() {
                    tracing::warn!(%err, "LockWorkStation failed");
                }
            }
            SystemActionKind::RestartDevice => {
                tracing::warn!("Executing remote restart requested by IT");
                let _ = std::process::Command::new(workspace_agent::win_acl::system32_exe(
                    "shutdown.exe",
                ))
                .args([
                    "/r",
                    "/t",
                    "5",
                    "/c",
                    "Restart requested by BVDKKH Workspace",
                ])
                .spawn();
            }
            SystemActionKind::ShutdownDevice => {
                tracing::warn!("Executing remote shutdown requested by IT");
                let _ = std::process::Command::new(workspace_agent::win_acl::system32_exe(
                    "shutdown.exe",
                ))
                .args([
                    "/s",
                    "/t",
                    "5",
                    "/c",
                    "Shutdown requested by BVDKKH Workspace",
                ])
                .spawn();
            }
            SystemActionKind::ElevateDirect | SystemActionKind::ElevateCredentials => {
                return Some(ControlMsg::ElevationResponse {
                    status: "ok".to_string(),
                });
            }
            SystemActionKind::SwitchWindowsSession => {
                tracing::info!("SwitchWindowsSession requested");
            }
        }
        None
    }
    #[cfg(not(windows))]
    {
        matches!(
            action,
            SystemActionKind::ElevateDirect | SystemActionKind::ElevateCredentials
        )
        .then(|| ControlMsg::ElevationResponse {
            status: "unsupported".to_string(),
        })
    }
}

fn spawn_download_task(
    transfer_id: u32,
    remote_path: String,
    out_tx: mpsc::Sender<(Channel, Vec<u8>)>,
    cancelled: Arc<Mutex<HashSet<u32>>>,
) {
    tokio::spawn(async move {
        let path_owned = remote_path.clone();
        let (chunk_tx, mut chunk_rx) = mpsc::channel::<Result<(Vec<u8>, u64), String>>(8);
        let cancel_reader = cancelled.clone();

        tokio::task::spawn_blocking(move || {
            let mut file = match File::open(&path_owned) {
                Ok(f) => f,
                Err(e) => {
                    let _ = chunk_tx.blocking_send(Err(format!("open failed: {e}")));
                    return;
                }
            };
            let total = file.metadata().map(|m| m.len()).unwrap_or(0);
            let mut buf = vec![0u8; MAX_FILE_CHUNK_BYTES];
            let mut offset: u64 = 0;

            loop {
                if cancel_reader
                    .lock()
                    .map(|s| s.contains(&transfer_id))
                    .unwrap_or(false)
                {
                    break;
                }
                let n = match file.read(&mut buf) {
                    Ok(n) => n,
                    Err(e) => {
                        let _ = chunk_tx.blocking_send(Err(format!("read failed: {e}")));
                        return;
                    }
                };
                if n == 0 {
                    if offset == 0 {
                        let hdr = FileChunkHeader {
                            transfer_id,
                            offset: 0,
                            is_last: true,
                        };
                        if let Ok(encoded) = encode_file_chunk(&hdr, &[]) {
                            let _ = chunk_tx.blocking_send(Ok((encoded.to_vec(), 0)));
                        }
                    }
                    break;
                }
                let is_last = offset + (n as u64) >= total;
                let hdr = FileChunkHeader {
                    transfer_id,
                    offset,
                    is_last,
                };
                match encode_file_chunk(&hdr, &buf[..n]) {
                    Ok(encoded) => {
                        offset += n as u64;
                        if chunk_tx
                            .blocking_send(Ok((encoded.to_vec(), offset)))
                            .is_err()
                        {
                            break;
                        }
                    }
                    Err(e) => {
                        let _ = chunk_tx.blocking_send(Err(e.to_string()));
                        return;
                    }
                }
                if is_last {
                    break;
                }
            }
        });

        let mut total_sent = 0u64;
        let mut failed = false;
        while let Some(item) = chunk_rx.recv().await {
            match item {
                Ok((bytes, sent_so_far)) => {
                    total_sent = sent_so_far;
                    if out_tx.send((Channel::FileTransfer, bytes)).await.is_err() {
                        failed = true;
                        break;
                    }
                }
                Err(message) => {
                    failed = true;
                    send_json_await(
                        &out_tx,
                        Channel::FileTransfer,
                        &FileControlMsg::Error {
                            request_id: None,
                            transfer_id: Some(transfer_id),
                            message,
                        },
                    )
                    .await;
                    break;
                }
            }
        }

        let was_cancelled = cancelled
            .lock()
            .map(|mut s| s.remove(&transfer_id))
            .unwrap_or(false);
        if !failed && !was_cancelled {
            send_json_await(
                &out_tx,
                Channel::FileTransfer,
                &FileControlMsg::TransferDone {
                    transfer_id,
                    total_bytes: total_sent,
                },
            )
            .await;
        }
    });
}

/// Serves one full-duplex E2EE remote session until disconnect or shutdown.
#[allow(clippy::too_many_arguments)]
pub async fn serve_session(
    relay_transport: FrameTransport,
    session_id: String,
    relay_token: String,
    auto_auth_allowed: bool,
    relay_caller_hint: Option<(String, String, SessionMode)>,
    cfg: HostRuntimeConfig,
    shutdown_rx: watch::Receiver<bool>,
) -> Result<(), TransportError> {
    let use_synthetic = cfg.use_synthetic || synthetic_env_enabled();
    let displays = enumerate_peer_displays(use_synthetic);
    let windows_sessions = enumerate_peer_sessions(use_synthetic);
    let host_caps = probe_host_capabilities();
    let (auto_preset, auto_fps, auto_max_w) = recommend_preset(&host_caps);

    let peer_info = PeerInfo {
        device_code: cfg.device_code.clone(),
        username: std::env::var("USERNAME")
            .or_else(|_| std::env::var("USER"))
            .unwrap_or_else(|_| "SYSTEM".into()),
        hostname: cfg.hostname.clone(),
        platform: std::env::consts::OS.to_string(),
        version: env!("CARGO_PKG_VERSION").to_string(),
        current_display: 0,
        displays,
        windows_sessions,
        sas_enabled: cfg!(windows),
        is_vip: cfg
            .ipc_state
            .as_ref()
            .map(|st| st.current_policy().vip_locked)
            .unwrap_or(cfg.password_policy.vip_locked),
        capabilities: Some(host_caps.clone()),
        active_codec: None,
        recommended_preset: Some(auto_preset.to_string()),
    };

    let (e2ee, viewer_codecs, viewer_hw_codecs, caller_meta) = accept_relay_and_verify_handshake(
        relay_transport,
        session_id.clone(),
        relay_token,
        peer_info,
        &cfg.device_code,
        &cfg.password_policy,
        cfg.expected_password.as_deref(),
        auto_auth_allowed,
        relay_caller_hint,
        cfg.ipc_state.as_deref(),
    )
    .await?;

    serve_authenticated_session(
        e2ee,
        session_id,
        caller_meta,
        viewer_codecs,
        viewer_hw_codecs,
        host_caps,
        auto_preset,
        auto_fps,
        auto_max_w,
        use_synthetic,
        cfg,
        shutdown_rx,
    )
    .await
}

/// Determines whether a direct LAN TCP connection from `peer_ip` is permitted:
/// - When `allow_direct_lan` is enabled: any private/loopback LAN IP is permitted.
/// - When `allow_direct_lan` is disabled (default): permitted ONLY as an emergency
///   offline fallback when the central server is unreachable (`!host_online`) AND
///   `peer_ip` is strictly within the hospital LAN fence (`10.0.0.0/16`).
///
/// All permitted connections still enforce `ip_whitelist`, full X25519 E2EE,
/// password/click-accept authentication, 5-attempt lockout, and VIP Lock.
pub fn is_direct_lan_permitted(
    allow_direct_lan: bool,
    host_online: bool,
    peer_ip: std::net::IpAddr,
) -> bool {
    if allow_direct_lan {
        return workspace_transport::lan_direct::is_private_lan_ip(peer_ip);
    }
    !host_online && workspace_transport::lan_direct::is_allowed_lan_ip(peer_ip)
}

/// Serves a direct LAN TCP connection (`IP:direct_access_port`) without any central relay.
pub async fn serve_direct_tcp_session(
    stream: tokio::net::TcpStream,
    peer_addr: std::net::SocketAddr,
    cfg: HostRuntimeConfig,
    shutdown_rx: watch::Receiver<bool>,
) -> Result<(), TransportError> {
    if !workspace_transport::lan_direct::is_private_lan_ip(peer_addr.ip()) {
        return Err(TransportError::AuthFailed(
            "direct TCP is restricted to private hospital LAN IPs".into(),
        ));
    }
    let reject_reason = cfg.ipc_state.as_ref().and_then(|st| {
        let s = st.current_settings();
        let host_online = st.host_ready.load(Ordering::Acquire);
        if !is_direct_lan_permitted(s.allow_direct_lan, host_online, peer_addr.ip()) {
            Some("Máy đích chưa bật 'Cho phép kết nối trực tiếp qua IP nội bộ' (Cài đặt → Bảo mật)")
        } else if !workspace_transport::lan_direct::ip_matches_whitelist(
            peer_addr.ip(),
            &s.ip_whitelist,
        ) {
            Some("Địa chỉ IP không nằm trong danh sách trắng IP (ip_whitelist) của máy đích")
        } else {
            None
        }
    });
    if let Some(reason) = reject_reason {
        let mut transport = FrameTransport::from_tcp_stream(stream);
        let _ = tokio::time::timeout(Duration::from_secs(2), transport.recv_frame()).await;
        let _ = transport
            .send_frame(Frame::json(
                Channel::Control,
                &ControlMsg::AuthResult {
                    success: false,
                    error: Some(reason.to_string()),
                    peer_info: None,
                    ephemeral_public_key: None,
                },
            )?)
            .await;
        return Err(TransportError::AuthFailed(reason.to_string()));
    }

    let use_synthetic = cfg.use_synthetic || synthetic_env_enabled();
    let displays = enumerate_peer_displays(use_synthetic);
    let windows_sessions = enumerate_peer_sessions(use_synthetic);
    let host_caps = probe_host_capabilities();
    let (auto_preset, auto_fps, auto_max_w) = recommend_preset(&host_caps);

    let peer_info = PeerInfo {
        device_code: cfg.device_code.clone(),
        username: std::env::var("USERNAME")
            .or_else(|_| std::env::var("USER"))
            .unwrap_or_else(|_| "SYSTEM".into()),
        hostname: cfg.hostname.clone(),
        platform: std::env::consts::OS.to_string(),
        version: env!("CARGO_PKG_VERSION").to_string(),
        current_display: 0,
        displays,
        windows_sessions,
        sas_enabled: cfg!(windows),
        is_vip: cfg
            .ipc_state
            .as_ref()
            .map(|st| st.current_policy().vip_locked)
            .unwrap_or(cfg.password_policy.vip_locked),
        capabilities: Some(host_caps.clone()),
        active_codec: None,
        recommended_preset: Some(auto_preset.to_string()),
    };

    let session_id = format!("direct-{}", uuid::Uuid::new_v4());
    let peer_ip = peer_addr.ip().to_string();
    let transport = FrameTransport::from_tcp_stream(stream);
    let (e2ee, viewer_codecs, viewer_hw_codecs, caller_meta) = verify_auth_and_establish_e2ee(
        transport,
        session_id.clone(),
        peer_ip,
        peer_info,
        &cfg.device_code,
        &cfg.password_policy,
        cfg.expected_password.as_deref(),
        false,
        None,
        cfg.ipc_state.as_deref(),
    )
    .await?;

    serve_authenticated_session(
        e2ee,
        session_id,
        caller_meta,
        viewer_codecs,
        viewer_hw_codecs,
        host_caps,
        auto_preset,
        auto_fps,
        auto_max_w,
        use_synthetic,
        cfg,
        shutdown_rx,
    )
    .await
}

/// Spawns a local TCP listener on `0.0.0.0:bind_port` (default `21129`) for direct LAN
/// P2P connections even when both central servers are offline.
pub fn spawn_direct_tcp_listener(
    bind_port: u16,
    cfg_template: HostRuntimeConfig,
    mut shutdown_rx: watch::Receiver<bool>,
) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let port = if bind_port == 0 {
            workspace_transport::lan_direct::LAN_DIRECT_PORT
        } else {
            bind_port
        };
        let listener = match tokio::net::TcpListener::bind(("0.0.0.0", port)).await {
            Ok(l) => {
                tracing::info!(port, "Direct LAN TCP listener active");
                l
            }
            Err(err) => {
                tracing::warn!(port, %err, "Failed to bind direct LAN TCP listener");
                return;
            }
        };

        loop {
            tokio::select! {
                _ = shutdown_rx.changed() => {
                    if *shutdown_rx.borrow() {
                        break;
                    }
                }
                accept_res = listener.accept() => {
                    match accept_res {
                        Ok((stream, peer_addr)) => {
                            let sess_cfg = cfg_template.clone();
                            let sess_rx = shutdown_rx.clone();
                            tokio::spawn(async move {
                                if let Err(err) =
                                    serve_direct_tcp_session(stream, peer_addr, sess_cfg, sess_rx)
                                        .await
                                {
                                    tracing::warn!(%peer_addr, %err, "Direct LAN TCP session ended");
                                }
                            });
                        }
                        Err(err) => {
                            tracing::warn!(%err, "Direct LAN TCP accept error");
                            tokio::time::sleep(Duration::from_millis(100)).await;
                        }
                    }
                }
            }
        }
    })
}

#[allow(clippy::too_many_arguments)]
async fn serve_authenticated_session(
    e2ee: EncryptedSessionStream,
    session_id: String,
    caller_meta: IncomingCallerMeta,
    viewer_codecs: Vec<String>,
    viewer_hw_codecs: Vec<String>,
    host_caps: workspace_proto::DeviceCapabilities,
    auto_preset: &'static str,
    auto_fps: u8,
    auto_max_w: u32,
    use_synthetic: bool,
    cfg: HostRuntimeConfig,
    mut shutdown_rx: watch::Receiver<bool>,
) -> Result<(), TransportError> {
    let is_file_transfer_only = caller_meta
        .session_mode
        .eq_ignore_ascii_case("file_transfer");
    let (mut enc_tx, mut enc_rx) = e2ee.into_split();
    let (out_tx, mut out_rx) = mpsc::channel::<(Channel, Vec<u8>)>(256);
    let (cm_disconnect_tx, mut cm_disconnect_rx) = watch::channel(false);
    let (cm_chat_tx, mut cm_chat_rx) = mpsc::unbounded_channel::<String>();
    if let Some(ref st) = cfg.ipc_state {
        st.mark_incoming_active_with_meta(&session_id, caller_meta, cm_disconnect_tx, cm_chat_tx);
    }

    let stop_flag = Arc::new(AtomicBool::new(false));
    let force_keyframe = Arc::new(AtomicBool::new(true));
    let target_display = Arc::new(AtomicU32::new(0));
    type PendingResolution = Arc<Mutex<Option<(u32, u32, Option<u32>)>>>;
    let pending_resolution: PendingResolution = Arc::new(Mutex::new(None));
    let preferred_codec = Arc::new(Mutex::new("auto".to_string()));
    let (init_codec, init_hw) =
        negotiate_codec("auto", &host_caps, &viewer_codecs, &viewer_hw_codecs, false);
    let quality_ctrl = Arc::new(Mutex::new({
        let mut qc = QualityController::default();
        qc.update_settings_ext(
            auto_preset,
            None,
            Some(auto_fps),
            Some(true),
            Some(auto_max_w),
        );
        qc
    }));
    let last_rtt_ms = Arc::new(AtomicU32::new(0));
    let in_flight_frames = Arc::new(AtomicU32::new(0));
    let last_ack_at = Arc::new(Mutex::new(Instant::now()));
    let block_input = Arc::new(AtomicBool::new(false));
    let last_video_ack_us = Arc::new(AtomicU64::new(0));
    let cancelled_transfers: Arc<Mutex<HashSet<u32>>> = Arc::new(Mutex::new(HashSet::new()));

    let privacy_curtain = Arc::new(Mutex::new({
        let mut ctrl = if use_synthetic {
            PrivacyCurtainController::new()
        } else {
            PrivacyCurtainController::with_os_overlay()
        };
        ctrl.set_unlock_pin_hash(cfg.unlock_pin_hash.clone());
        ctrl
    }));
    let ipc_state = cfg.ipc_state.clone();

    // Dedicated writer task prevents deadlock between Video, Audio, Ping, Control & FileTransfer.
    let writer_stop = stop_flag.clone();
    let writer_handle = tokio::spawn(async move {
        while let Some((ch, data)) = out_rx.recv().await {
            if enc_tx.send_encrypted(ch, &data).await.is_err() {
                break;
            }
        }
        writer_stop.store(true, Ordering::Release);
    });

    // Dedicated blocking capture + downscale + ABR + HW MFT / OpenH264 encoding loop.
    let cap_handle = if !is_file_transfer_only {
        let cap_stop = stop_flag.clone();
        let cap_key = force_keyframe.clone();
        let cap_disp = target_display.clone();
        let cap_pending_res = pending_resolution.clone();
        let cap_qc = quality_ctrl.clone();
        let cap_pref = preferred_codec.clone();
        let cap_host_caps = host_caps.clone();
        let cap_viewer_codecs = viewer_codecs.clone();
        let cap_viewer_hw = viewer_hw_codecs.clone();
        let cap_rtt = last_rtt_ms.clone();
        let cap_inflight = in_flight_frames.clone();
        let cap_last_ack = last_ack_at.clone();
        let cap_tx = out_tx.clone();
        let cap_auto_preset = auto_preset.to_string();
        Some(tokio::task::spawn_blocking(move || {
            let mut active_display = cap_disp.load(Ordering::Acquire);
            let mut active_bps = cap_qc
                .lock()
                .map(|q| q.target_bitrate_bps())
                .unwrap_or(2_000_000);
            let mut capturer = build_capturer(active_display, use_synthetic);
            let mut encoder =
                DynamicVideoEncoder::new(init_codec, init_hw, active_bps, auto_fps as u32);
            let mut last_target = (init_codec, init_hw);
            let mut is_wan_mode = false;
            let mut announced_status: Option<(workspace_proto::VideoCodec, bool)> = None;
            let mut warmup_frames: u8 = 8;
            let mut last_enc_dims: (u32, u32) = (0, 0);
            let mut last_effective_max_w: u32 = 0;
            let mut last_captured: Option<workspace_capture::CapturedFrame> = None;
            let mut scaled_scratch = Vec::new();
            let mut last_abr_tick = Instant::now();
            let mut last_err_log: Option<Instant> = None;

            while !cap_stop.load(Ordering::Acquire) {
                let tick_start = Instant::now();

                let pending_res = cap_pending_res.lock().ok().and_then(|mut p| p.take());
                if let Some((req_w, req_h, req_disp)) = pending_res {
                    let mut switch_err: Option<String> = None;
                    if let Some(idx) = req_disp
                        && idx != active_display
                    {
                        if let Err(err) = capturer.select_display(idx) {
                            switch_err = Some(err.to_string());
                        } else {
                            active_display = idx;
                            cap_disp.store(active_display, Ordering::Release);
                        }
                    }
                    if let Some(err) = switch_err {
                        send_json_try(
                            &cap_tx,
                            Channel::Control,
                            &ControlMsg::BackNotification {
                                block_input_state: None,
                                privacy_mode_state: None,
                                uac_active: None,
                                foreground_elevated: None,
                                details: Some(format!("change_resolution_failed: {err}")),
                            },
                        );
                    } else {
                        match capturer.set_resolution(req_w, req_h) {
                            Ok(_) => {
                                last_captured = None;
                                last_enc_dims = (0, 0);
                                cap_key.store(true, Ordering::Release);
                                warmup_frames = 8;
                                let displays = map_display_monitors(
                                    capturer.enumerate_displays().unwrap_or_default(),
                                );
                                send_json_try(
                                    &cap_tx,
                                    Channel::Control,
                                    &ControlMsg::DisplaysUpdated {
                                        current_display: active_display,
                                        displays,
                                    },
                                );
                            }
                            Err(err) => {
                                send_json_try(
                                    &cap_tx,
                                    Channel::Control,
                                    &ControlMsg::BackNotification {
                                        block_input_state: None,
                                        privacy_mode_state: None,
                                        uac_active: None,
                                        foreground_elevated: None,
                                        details: Some(format!("change_resolution_failed: {err}")),
                                    },
                                );
                            }
                        }
                    }
                }

                let desired_display = cap_disp.load(Ordering::Acquire);
                if desired_display != active_display {
                    if capturer.select_display(desired_display).is_ok() {
                        active_display = desired_display;
                        last_captured = None;
                        cap_key.store(true, Ordering::Release);
                    } else {
                        cap_disp.store(active_display, Ordering::Release);
                    }
                }

                let rtt_ms = cap_rtt.load(Ordering::Acquire);
                let queued_frames = 256usize.saturating_sub(cap_tx.capacity());
                if last_abr_tick.elapsed() >= Duration::from_secs(1) {
                    last_abr_tick = Instant::now();
                    if let Ok(mut qc) = cap_qc.lock() {
                        qc.adapt_to_network(rtt_ms, queued_frames);
                    }
                }

                let (desired_bps, fps, max_width, in_flight_limit) = cap_qc
                    .lock()
                    .map(|q| {
                        (
                            q.target_bitrate_bps(),
                            q.effective_fps().clamp(5, 120) as u64,
                            q.effective_max_width(),
                            q.effective_in_flight_limit(rtt_ms),
                        )
                    })
                    .unwrap_or((2_000_000, 30, 0, 4));

                if max_width != last_effective_max_w {
                    last_effective_max_w = max_width;
                    cap_key.store(true, Ordering::Release);
                    warmup_frames = warmup_frames.max(6);
                }

                if desired_bps != active_bps {
                    active_bps = desired_bps;
                    encoder.set_bitrate_bps(active_bps);
                }
                encoder.set_target_fps(fps as u32);
                if rtt_ms >= 60 {
                    is_wan_mode = true;
                } else if rtt_ms > 0 && rtt_ms <= 25 {
                    is_wan_mode = false;
                }
                let pref = cap_pref
                    .lock()
                    .map(|p| p.clone())
                    .unwrap_or_else(|_| "auto".into());
                let desired_target = negotiate_codec(
                    &pref,
                    &cap_host_caps,
                    &cap_viewer_codecs,
                    &cap_viewer_hw,
                    is_wan_mode,
                );
                if desired_target != last_target {
                    last_target = desired_target;
                    encoder.switch_codec(desired_target.0, desired_target.1);
                    warmup_frames = 8;
                    cap_key.store(true, Ordering::Release);
                }
                let interval = Duration::from_millis((1000 / fps).max(8));

                // Backpressure guard: prevent TCP/WS bufferbloat on high-RTT WAN links
                // while granting a 500ms lease if a viewer stops sending VideoAck.
                let inflight = cap_inflight.load(Ordering::Acquire);
                let ack_stale = cap_last_ack
                    .lock()
                    .map(|t| t.elapsed() >= Duration::from_millis(500))
                    .unwrap_or(true);
                if !ack_stale && inflight >= in_flight_limit {
                    if let Some(rem) = Duration::from_millis(12).checked_sub(tick_start.elapsed()) {
                        std::thread::sleep(rem);
                    }
                    continue;
                }
                if ack_stale && inflight >= in_flight_limit {
                    cap_inflight.store(0, Ordering::Release);
                }

                let frame_to_encode: Option<(bool, u64)> = match capturer.capture_next(100) {
                    Ok(captured) => {
                        let ts = captured.timestamp_us;
                        last_captured = Some(captured);
                        Some((true, ts))
                    }
                    Err(workspace_capture::CaptureError::Timeout) => {
                        let needs_reencode = cap_key.load(Ordering::Acquire) || warmup_frames > 0;
                        if needs_reencode && last_captured.is_some() {
                            Some((false, workspace_capture::now_timestamp_us()))
                        } else {
                            None
                        }
                    }
                    Err(err) => {
                        if last_err_log
                            .map(|t| t.elapsed() > Duration::from_secs(5))
                            .unwrap_or(true)
                        {
                            tracing::debug!(%err, "Screen capture error; retrying");
                            last_err_log = Some(Instant::now());
                        }
                        std::thread::sleep(Duration::from_millis(50));
                        None
                    }
                };

                if let Some((is_fresh, frame_ts_us)) = frame_to_encode
                    && let Some(captured) = last_captured.as_ref()
                {
                    let need_key = cap_key.swap(false, Ordering::AcqRel);
                    if need_key {
                        encoder.force_keyframe();
                        warmup_frames = warmup_frames.max(6);
                    }
                    if is_fresh && !captured.changed && !need_key && warmup_frames == 0 {
                        if let Some(rem) = interval.checked_sub(tick_start.elapsed()) {
                            std::thread::sleep(rem);
                        }
                        continue;
                    }
                    let (src_bgra, enc_w, enc_h) = match scale_bgra_max_width(
                        &captured.bgra,
                        captured.width,
                        captured.height,
                        max_width,
                        &mut scaled_scratch,
                    ) {
                        Ok(Some((nw, nh))) => (scaled_scratch.as_slice(), nw, nh),
                        Ok(None) => (captured.bgra.as_slice(), captured.width, captured.height),
                        Err(_) => (captured.bgra.as_slice(), captured.width, captured.height),
                    };
                    if (enc_w, enc_h) != last_enc_dims {
                        last_enc_dims = (enc_w, enc_h);
                        warmup_frames = warmup_frames.max(6);
                    }
                    match encoder.encode_bgra(src_bgra, enc_w, enc_h) {
                        Ok(encoded) => {
                            if encoded.data.is_empty() {
                                warmup_frames = warmup_frames.saturating_sub(1);
                                continue;
                            }
                            warmup_frames = warmup_frames.saturating_sub(1);
                            let status =
                                (encoder.active_codec(), encoder.is_hardware_accelerated());
                            if announced_status != Some(status) {
                                announced_status = Some(status);
                                send_json_try(
                                    &cap_tx,
                                    Channel::Control,
                                    &ControlMsg::CodecStatus {
                                        active_codec: status.0.as_wire_name().to_string(),
                                        hardware_accelerated: status.1,
                                        auto_preset: cap_auto_preset.clone(),
                                    },
                                );
                            }
                            let pkt = encode_video_payload(
                                &VideoPacketHeader {
                                    codec: encoded.codec,
                                    display_index: captured.display_index as u8,
                                    is_key: encoded.is_key,
                                    width: encoded.width,
                                    height: encoded.height,
                                    timestamp_us: frame_ts_us,
                                },
                                &encoded.data,
                            );
                            match cap_tx.try_send((Channel::Video, pkt.to_vec())) {
                                Ok(()) => {
                                    cap_inflight.fetch_add(1, Ordering::AcqRel);
                                }
                                Err(mpsc::error::TrySendError::Full(_)) => {
                                    cap_key.store(true, Ordering::Release);
                                }
                                Err(mpsc::error::TrySendError::Closed(_)) => break,
                            }
                        }
                        Err(err) => {
                            tracing::debug!(%err, "Video encode failed");
                        }
                    }
                }

                if let Some(rem) = interval.checked_sub(tick_start.elapsed()) {
                    std::thread::sleep(rem);
                }
            }
        }))
    } else {
        None
    };

    // Optional WASAPI loopback audio capture (gracefully skipped on headless hosts).
    #[cfg(windows)]
    let audio_handle = if cfg.enable_audio && !use_synthetic && !is_file_transfer_only {
        let a_stop = stop_flag.clone();
        let a_tx = out_tx.clone();
        let a_ipc = ipc_state.clone();
        let a_sid = session_id.clone();
        Some(tokio::task::spawn_blocking(move || {
            use workspace_audio::{
                AudioCapturer, encode_pcm_frame, wasapi::WasapiLoopbackCapturer,
            };
            let mut capturer = match WasapiLoopbackCapturer::new() {
                Ok(c) => c,
                Err(err) => {
                    tracing::debug!(%err, "WASAPI loopback unavailable; audio disabled");
                    return;
                }
            };
            while !a_stop.load(Ordering::Acquire) {
                let allow_audio = a_ipc
                    .as_ref()
                    .map(|st| st.session_permissions(&a_sid).3)
                    .unwrap_or(true);
                if !allow_audio {
                    std::thread::sleep(Duration::from_millis(50));
                    continue;
                }
                match capturer.read_chunk() {
                    Ok(Some(mut chunk)) => {
                        chunk.timestamp_us = workspace_capture::now_timestamp_us();
                        let encoded = encode_pcm_frame(&chunk);
                        if let Err(mpsc::error::TrySendError::Closed(_)) =
                            a_tx.try_send((Channel::Audio, encoded.to_vec()))
                        {
                            break;
                        }
                    }
                    Ok(None) => std::thread::sleep(Duration::from_millis(10)),
                    Err(_) => break,
                }
            }
        }))
    } else {
        None
    };

    let fs_handler = FileSystemHandler::new();
    let mut active_uploads: HashMap<u32, ActiveUpload> = HashMap::new();
    let mut clipboard_guard = ClipboardGuard::new();
    let mut clipboard_poll = tokio::time::interval(Duration::from_millis(300));
    clipboard_poll.tick().await;
    let mut last_clip_seq: u32 = if use_synthetic {
        0
    } else {
        crate::clipboard_win::clipboard_sequence_number()
    };
    let mut curtain_poll = tokio::time::interval(Duration::from_millis(250));
    curtain_poll.tick().await;
    let mut rtt_ping = tokio::time::interval(Duration::from_secs(2));
    rtt_ping.tick().await;
    let mut last_activity = Instant::now();

    tracing::info!(session_id = %session_id, use_synthetic, "Host session started");

    loop {
        if stop_flag.load(Ordering::Acquire) {
            break;
        }
        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    break;
                }
            }
            _ = cm_disconnect_rx.changed() => {
                if *cm_disconnect_rx.borrow() {
                    break;
                }
            }
            Some(reply_text) = cm_chat_rx.recv() => {
                let now_ms = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_millis() as i64)
                    .unwrap_or(0);
                send_json_try(
                    &out_tx,
                    Channel::Control,
                    &ControlMsg::ChatMessage {
                        sender: cfg.hostname.clone(),
                        text: reply_text,
                        timestamp_ms: now_ms,
                    },
                );
            }
            _ = rtt_ping.tick() => {
                let now_ms = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_millis() as u64)
                    .unwrap_or(0);
                let ping = PingPayload {
                    timestamp_ms: now_ms,
                    is_pong: false,
                }
                .encode();
                let _ = out_tx.try_send((Channel::Ping, ping.to_vec()));
            }
            _ = clipboard_poll.tick() => {
                if !use_synthetic {
                    let allow_clip = ipc_state
                        .as_ref()
                        .map(|st| st.session_permissions(&session_id).1)
                        .unwrap_or(true);
                    if allow_clip {
                        let seq = crate::clipboard_win::clipboard_sequence_number();
                        if seq != 0 && seq != last_clip_seq {
                            last_clip_seq = seq;
                            if let Ok(Some(text)) =
                                tokio::task::spawn_blocking(crate::clipboard_win::read_clipboard_text)
                                    .await
                                && clipboard_guard.should_send_local(&text) {
                                    send_json_try(
                                        &out_tx,
                                        Channel::Control,
                                        &ControlMsg::ClipboardSync {
                                            text,
                                            compressed: false,
                                        },
                                    );
                                }
                        }
                    }
                }
            }
            _ = curtain_poll.tick() => {
                if let Some(ref st) = ipc_state {
                    let live = st.current_settings();
                    if live.auto_disconnect_enabled
                        && last_activity.elapsed()
                            >= Duration::from_secs(live.auto_disconnect_minutes.max(1) as u64 * 60)
                    {
                        tracing::info!(
                            session_id = %session_id,
                            minutes = live.auto_disconnect_minutes,
                            "Disconnecting inactive host session per auto_disconnect policy"
                        );
                        break;
                    }
                }
                let ipc_deactivate = ipc_state
                    .as_ref()
                    .is_some_and(|st| st.take_deactivate_curtain_request());
                let unlocked = privacy_curtain
                    .lock()
                    .map(|mut c| {
                        let local = c.poll_overlay_unlocked();
                        if ipc_deactivate && c.state().active {
                            c.deactivate();
                            true
                        } else {
                            local
                        }
                    })
                    .unwrap_or(false);
                if unlocked {
                    if let Some(ref st) = ipc_state {
                        st.privacy_curtain_active.store(false, Ordering::Release);
                    }
                    send_json_try(
                        &out_tx,
                        Channel::Control,
                        &ControlMsg::BackNotification {
                            block_input_state: Some(block_input.load(Ordering::Acquire)),
                            privacy_mode_state: Some(false),
                            uac_active: None,
                            foreground_elevated: None,
                            details: Some(if ipc_deactivate {
                                "Unlocked locally via tray menu".into()
                            } else {
                                "Unlocked locally via emergency hotkey".into()
                            }),
                        },
                    );
                }
            }
            incoming = enc_rx.recv_decrypted() => {
                let Ok((channel, plain)) = incoming else {
                    break;
                };
                match channel {
                    Channel::Input => {
                        last_activity = Instant::now();
                        let allow_input = ipc_state
                            .as_ref()
                            .map(|st| st.session_permissions(&session_id).0)
                            .unwrap_or(true);
                        if allow_input && !block_input.load(Ordering::Acquire)
                            && let Ok(msg) = serde_json::from_slice::<InputMsg>(&plain) {
                                apply_input_msg(&msg, use_synthetic);
                            }
                    }
                    Channel::Control => {
                        last_activity = Instant::now();
                        if let Ok(msg) = serde_json::from_slice::<ControlMsg>(&plain) {
                            match msg {
                                ControlMsg::RefreshVideo { display_index } => {
                                    if let Some(idx) = display_index {
                                        target_display.store(idx, Ordering::Release);
                                    }
                                    force_keyframe.store(true, Ordering::Release);
                                }
                                ControlMsg::SetQuality {
                                    quality,
                                    custom_quality,
                                    fps,
                                    adaptive_bitrate,
                                    max_width,
                                    codec,
                                } => {
                                    if let Ok(mut qc) = quality_ctrl.lock() {
                                        qc.update_settings_ext(
                                            &quality,
                                            custom_quality,
                                            fps,
                                            adaptive_bitrate,
                                            max_width,
                                        );
                                    }
                                    if let Some(c) = codec
                                        && let Ok(mut p) = preferred_codec.lock() {
                                            *p = c.trim().to_ascii_lowercase();
                                        }
                                    force_keyframe.store(true, Ordering::Release);
                                }
                                ControlMsg::SwitchDisplay { display_index } => {
                                    target_display.store(display_index, Ordering::Release);
                                    force_keyframe.store(true, Ordering::Release);
                                }
                                ControlMsg::ChangeResolution {
                                    width,
                                    height,
                                    display_index,
                                } => {
                                    let allow_input = ipc_state
                                        .as_ref()
                                        .map(|st| st.session_permissions(&session_id).0)
                                        .unwrap_or(true);
                                    if !allow_input {
                                        tracing::warn!("ChangeResolution blocked in view-only session");
                                        send_json_try(
                                            &out_tx,
                                            Channel::Control,
                                            &ControlMsg::BackNotification {
                                                block_input_state: None,
                                                privacy_mode_state: None,
                                                uac_active: None,
                                                foreground_elevated: None,
                                                details: Some(
                                                    "change_resolution_denied: view-only session"
                                                        .into(),
                                                ),
                                            },
                                        );
                                        continue;
                                    }
                                    if !(640..=7680).contains(&width)
                                        || !(480..=4320).contains(&height)
                                    {
                                        send_json_try(
                                            &out_tx,
                                            Channel::Control,
                                            &ControlMsg::BackNotification {
                                                block_input_state: None,
                                                privacy_mode_state: None,
                                                uac_active: None,
                                                foreground_elevated: None,
                                                details: Some(format!(
                                                    "change_resolution_failed: invalid dimensions {width}x{height}"
                                                )),
                                            },
                                        );
                                        continue;
                                    }
                                    if let Ok(mut pending) = pending_resolution.lock() {
                                        *pending = Some((width, height, display_index));
                                    }
                                    force_keyframe.store(true, Ordering::Release);
                                }
                                ControlMsg::ToggleOption { name, value } => {
                                    let norm = name.trim().to_ascii_lowercase();
                                    let (allow_privacy, allow_block) = ipc_state
                                        .as_ref()
                                        .map(|st| {
                                            let s = st.current_settings();
                                            match s.permission_profile.as_str() {
                                                "full" => (true, true),
                                                "view" => (false, false),
                                                _ => (s.allow_privacy_mode, s.allow_block_input),
                                            }
                                        })
                                        .unwrap_or((true, true));
                                    match norm.as_str() {
                                        "privacy-mode" | "privacy_mode" => {
                                            if value && !allow_privacy {
                                                tracing::warn!("Privacy mode blocked by host settings");
                                                continue;
                                            }
                                            if let Ok(mut c) = privacy_curtain.lock() {
                                                if value {
                                                    c.activate("Phiên hỗ trợ kỹ thuật BVĐKKH");
                                                } else {
                                                    c.deactivate();
                                                }
                                            }
                                            if let Some(ref st) = ipc_state {
                                                st.privacy_curtain_active
                                                    .store(value, Ordering::Release);
                                            }
                                            send_json_try(
                                                &out_tx,
                                                Channel::Control,
                                                &ControlMsg::BackNotification {
                                                    block_input_state: Some(block_input.load(Ordering::Acquire)),
                                                    privacy_mode_state: Some(value),
                                                    uac_active: None,
                                                    foreground_elevated: None,
                                                    details: None,
                                                },
                                            );
                                        }
                                        "block-input" | "block_input" => {
                                            if value && !allow_block {
                                                tracing::warn!("Block input blocked by host settings");
                                                continue;
                                            }
                                            block_input.store(value, Ordering::Release);
                                            send_json_try(
                                                &out_tx,
                                                Channel::Control,
                                                &ControlMsg::BackNotification {
                                                    block_input_state: Some(value),
                                                    privacy_mode_state: None,
                                                    uac_active: None,
                                                    foreground_elevated: None,
                                                    details: None,
                                                },
                                            );
                                        }
                                        _ => {
                                            tracing::debug!(option = %name, value, "Unhandled ToggleOption");
                                        }
                                    }
                                }
                                ControlMsg::SystemAction { action, .. } => {
                                    let allow_input = ipc_state
                                        .as_ref()
                                        .map(|st| st.session_permissions(&session_id).0)
                                        .unwrap_or(true);
                                    if matches!(
                                        action,
                                        SystemActionKind::CtrlAltDel
                                            | SystemActionKind::LockScreen
                                            | SystemActionKind::SwitchWindowsSession
                                    ) && !allow_input
                                    {
                                        tracing::warn!("SystemAction blocked in view-only session");
                                        continue;
                                    }
                                    let allow_restart = ipc_state
                                        .as_ref()
                                        .map(|st| {
                                            let s = st.current_settings();
                                            match s.permission_profile.as_str() {
                                                "full" => true,
                                                "view" => false,
                                                _ => s.allow_remote_restart,
                                            }
                                        })
                                        .unwrap_or(true);
                                    if matches!(
                                        action,
                                        SystemActionKind::RestartDevice | SystemActionKind::ShutdownDevice
                                    ) && (!allow_input || !allow_restart)
                                    {
                                        tracing::warn!("Remote restart/shutdown blocked by host settings");
                                        continue;
                                    }
                                    if let Some(reply) = handle_system_action(action, use_synthetic) {
                                        send_json_try(&out_tx, Channel::Control, &reply);
                                    }
                                }
                                ControlMsg::VideoAck { timestamp_us } => {
                                    last_video_ack_us.store(timestamp_us, Ordering::Release);
                                    let mut cur = in_flight_frames.load(Ordering::Acquire);
                                    while cur > 0 {
                                        match in_flight_frames.compare_exchange_weak(
                                            cur,
                                            cur - 1,
                                            Ordering::AcqRel,
                                            Ordering::Acquire,
                                        ) {
                                            Ok(_) => break,
                                            Err(next) => cur = next,
                                        }
                                    }
                                    if let Ok(mut t) = last_ack_at.lock() {
                                        *t = Instant::now();
                                    }
                                }
                                ControlMsg::ClipboardSync { text, .. } => {
                                    let allow_clip = ipc_state
                                        .as_ref()
                                        .map(|st| st.session_permissions(&session_id).1)
                                        .unwrap_or(true);
                                    if allow_clip
                                        && let Some(clean) =
                                            crate::clipboard_win::sanitize_clipboard_text(&text)
                                            && clipboard_guard.on_remote_received(&clean) {
                                                if !use_synthetic
                                                    && let Ok(Ok(new_seq)) =
                                                        tokio::task::spawn_blocking(move || {
                                                            crate::clipboard_win::write_clipboard_text(
                                                                &clean,
                                                            )
                                                        })
                                                        .await
                                                    {
                                                        last_clip_seq = new_seq;
                                                    }
                                                tracing::debug!(len = text.len(), "Received remote clipboard sync");
                                            }
                                }
                                ControlMsg::ChatMessage { sender, text, timestamp_ms } => {
                                    if let Some(ref st) = ipc_state {
                                        st.push_incoming_chat(&session_id, sender.clone(), text.clone(), timestamp_ms);
                                    }
                                    tracing::info!(%sender, %text, timestamp_ms, "Received chat message");
                                }
                                ControlMsg::WhiteboardStroke { stroke_id, clear_all, .. } => {
                                    tracing::debug!(%stroke_id, clear_all, "Received whiteboard stroke");
                                }
                                _ => {}
                            }
                        }
                    }
                    Channel::FileTransfer => {
                        last_activity = Instant::now();
                        let allow_ft = ipc_state
                            .as_ref()
                            .map(|st| st.session_permissions(&session_id).2)
                            .unwrap_or(true);
                        if !allow_ft {
                            if plain.first() == Some(&b'{') {
                                send_json_await(
                                    &out_tx,
                                    Channel::FileTransfer,
                                    &FileControlMsg::Error {
                                        request_id: None,
                                        transfer_id: None,
                                        message: "file transfer disabled by host".into(),
                                    },
                                )
                                .await;
                            }
                            continue;
                        }
                        if plain.first() == Some(&b'{') {
                            if let Ok(msg) = serde_json::from_slice::<FileControlMsg>(&plain) {
                                match msg {
                                    FileControlMsg::ReadDir { .. }
                                    | FileControlMsg::CreateDir { .. }
                                    | FileControlMsg::RemoveFile { .. }
                                    | FileControlMsg::RemoveDir { .. }
                                    | FileControlMsg::Rename { .. } => {
                                        let resp = fs_handler.handle_control(&msg);
                                        send_json_await(&out_tx, Channel::FileTransfer, &resp).await;
                                    }
                                    FileControlMsg::DownloadStart { transfer_id, remote_path } => {
                                        if let Ok(mut s) = cancelled_transfers.lock() {
                                            s.remove(&transfer_id);
                                        }
                                        spawn_download_task(
                                            transfer_id,
                                            remote_path,
                                            out_tx.clone(),
                                            cancelled_transfers.clone(),
                                        );
                                    }
                                    FileControlMsg::UploadStart {
                                        transfer_id,
                                        remote_dir,
                                        filename,
                                        total_bytes,
                                    } => {
                                        let clean_name = Path::new(&filename)
                                            .file_name()
                                            .and_then(|n| n.to_str())
                                            .filter(|s| !s.is_empty());
                                        let Some(name) = clean_name else {
                                            send_json_await(
                                                &out_tx,
                                                Channel::FileTransfer,
                                                &FileControlMsg::Error {
                                                    request_id: None,
                                                    transfer_id: Some(transfer_id),
                                                    message: "invalid upload filename".into(),
                                                },
                                            )
                                            .await;
                                            continue;
                                        };
                                        if total_bytes > MAX_UPLOAD_BYTES {
                                            send_json_await(
                                                &out_tx,
                                                Channel::FileTransfer,
                                                &FileControlMsg::Error {
                                                    request_id: None,
                                                    transfer_id: Some(transfer_id),
                                                    message: "upload exceeds maximum allowed size".into(),
                                                },
                                            )
                                            .await;
                                            continue;
                                        }
                                        let dir = if remote_dir.trim().is_empty() {
                                            std::env::temp_dir()
                                        } else {
                                            PathBuf::from(remote_dir.trim())
                                        };
                                        let _ = std::fs::create_dir_all(&dir);
                                        let target = dir.join(name);
                                        match File::create(&target) {
                                            Ok(file) => {
                                                active_uploads.insert(
                                                    transfer_id,
                                                    ActiveUpload {
                                                        file,
                                                        written: 0,
                                                        expected: total_bytes,
                                                    },
                                                );
                                            }
                                            Err(err) => {
                                                send_json_await(
                                                    &out_tx,
                                                    Channel::FileTransfer,
                                                    &FileControlMsg::Error {
                                                        request_id: None,
                                                        transfer_id: Some(transfer_id),
                                                        message: format!("create upload file: {err}"),
                                                    },
                                                )
                                                .await;
                                            }
                                        }
                                    }
                                    FileControlMsg::TransferCancel { transfer_id } => {
                                        if let Ok(mut s) = cancelled_transfers.lock() {
                                            s.insert(transfer_id);
                                        }
                                        active_uploads.remove(&transfer_id);
                                    }
                                    FileControlMsg::TransferDone { transfer_id, .. } => {
                                        if let Some(mut up) = active_uploads.remove(&transfer_id) {
                                            let _ = up.file.flush();
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        } else if let Ok((hdr, data)) = decode_file_chunk(&plain) {
                            let mut finished: Option<u64> = None;
                            let mut err_msg: Option<String> = None;
                            if let Some(up) = active_uploads.get_mut(&hdr.transfer_id) {
                                let end_pos = hdr.offset.saturating_add(data.len() as u64);
                                if end_pos > MAX_UPLOAD_BYTES
                                    || (up.expected > 0 && end_pos > up.expected)
                                    || hdr.offset > up.written.saturating_add(MAX_UPLOAD_SPARSE_GAP)
                                {
                                    err_msg = Some("upload chunk offset/size out of bounds".into());
                                } else if hdr.offset != up.written
                                    && let Err(e) = up.file.seek(SeekFrom::Start(hdr.offset)) {
                                        err_msg = Some(format!("seek upload file: {e}"));
                                    }
                                if err_msg.is_none() {
                                    if let Err(e) = up.file.write_all(data) {
                                        err_msg = Some(format!("write upload chunk: {e}"));
                                    } else {
                                        up.written = up.written.max(hdr.offset + data.len() as u64);
                                        if hdr.is_last
                                            || (up.expected > 0 && up.written >= up.expected)
                                        {
                                            let _ = up.file.flush();
                                            finished = Some(up.written);
                                        }
                                    }
                                }
                            }
                            if let Some(message) = err_msg {
                                active_uploads.remove(&hdr.transfer_id);
                                send_json_await(
                                    &out_tx,
                                    Channel::FileTransfer,
                                    &FileControlMsg::Error {
                                        request_id: None,
                                        transfer_id: Some(hdr.transfer_id),
                                        message,
                                    },
                                )
                                .await;
                            } else if let Some(total_bytes) = finished {
                                active_uploads.remove(&hdr.transfer_id);
                                send_json_await(
                                    &out_tx,
                                    Channel::FileTransfer,
                                    &FileControlMsg::TransferDone {
                                        transfer_id: hdr.transfer_id,
                                        total_bytes,
                                    },
                                )
                                .await;
                            }
                        }
                    }
                    Channel::Ping => {
                        if let Ok(ping) = PingPayload::decode(&plain) {
                            if !ping.is_pong {
                                let pong = PingPayload {
                                    timestamp_ms: ping.timestamp_ms,
                                    is_pong: true,
                                }
                                .encode();
                                let _ = out_tx.try_send((Channel::Ping, pong.to_vec()));
                            } else {
                                let now_ms = std::time::SystemTime::now()
                                    .duration_since(std::time::UNIX_EPOCH)
                                    .map(|d| d.as_millis() as u64)
                                    .unwrap_or(0);
                                let rtt = now_ms.saturating_sub(ping.timestamp_ms).min(60_000) as u32;
                                last_rtt_ms.store(rtt, Ordering::Release);
                            }
                        }
                    }
                    Channel::Clipboard => {
                        let allow_clip = ipc_state
                            .as_ref()
                            .map(|st| st.session_permissions(&session_id).1)
                            .unwrap_or(true);
                        if !allow_clip {
                            continue;
                        }
                        let incoming_text =
                            if let Ok(ControlMsg::ClipboardSync { text, .. }) =
                                serde_json::from_slice::<ControlMsg>(&plain)
                            {
                                Some(text)
                            } else {
                                std::str::from_utf8(&plain).ok().map(|s| s.to_string())
                            };
                        if let Some(raw_text) = incoming_text
                            && let Some(clean) =
                                crate::clipboard_win::sanitize_clipboard_text(&raw_text)
                                && clipboard_guard.on_remote_received(&clean) {
                                    if !use_synthetic
                                        && let Ok(Ok(new_seq)) =
                                            tokio::task::spawn_blocking(move || {
                                                crate::clipboard_win::write_clipboard_text(&clean)
                                            })
                                            .await
                                        {
                                            last_clip_seq = new_seq;
                                        }
                                    tracing::debug!(len = raw_text.len(), "Clipboard channel updated");
                                }
                    }
                    Channel::Chat => {
                        tracing::debug!(bytes = plain.len(), "Chat channel message received");
                    }
                    Channel::Whiteboard => {
                        tracing::debug!(bytes = plain.len(), "Whiteboard channel message received");
                    }
                    _ => {}
                }
            }
        }
    }

    stop_flag.store(true, Ordering::Release);
    if let Ok(mut curtain) = privacy_curtain.lock() {
        curtain.deactivate();
    }
    if let Some(ref st) = ipc_state {
        st.privacy_curtain_active.store(false, Ordering::Release);
        st.remove_incoming(&session_id);
    }
    drop(out_tx);
    let _ = tokio::time::timeout(Duration::from_secs(2), writer_handle).await;
    if let Some(ch) = cap_handle {
        let _ = ch.await;
    }
    #[cfg(windows)]
    if let Some(ah) = audio_handle {
        let _ = ah.await;
    }

    tracing::info!(session_id = %session_id, "Host session ended");
    Ok(())
}

/// Runs the continuous signaling registration, heartbeat, reconnect backoff (1s..15s),
/// and incoming session dispatcher until `shutdown_rx` signals `true` (or one session
/// finishes when `cfg.once` is enabled).
pub async fn run_host_loop(
    cfg: HostRuntimeConfig,
    mut shutdown_rx: watch::Receiver<bool>,
) -> Result<(), TransportError> {
    let mut backoff = Duration::from_secs(1);
    const MAX_BACKOFF: Duration = Duration::from_secs(15);

    loop {
        if *shutdown_rx.borrow() {
            return Ok(());
        }

        let reg_msg = SignalingMsg::HostRegister {
            device_code: cfg.device_code.clone(),
            device_token: cfg.device_jwt.clone(),
            hostname: cfg.hostname.clone(),
            os: std::env::consts::OS.to_string(),
            arch: std::env::consts::ARCH.to_string(),
            agent_version: env!("CARGO_PKG_VERSION").to_string(),
            is_vip: cfg
                .ipc_state
                .as_ref()
                .map(|st| st.current_policy().vip_locked)
                .unwrap_or(cfg.password_policy.vip_locked),
            lan_ips: Vec::new(),
        };

        let sig_res = if is_ws_endpoint(&cfg.signal_endpoint) {
            HostRelayClient::register_ws(&cfg.signal_endpoint, reg_msg).await
        } else {
            HostRelayClient::register_tcp(&cfg.signal_endpoint, reg_msg).await
        };

        match sig_res {
            Ok(sig_transport) => {
                backoff = Duration::from_secs(1);
                if let Some(ref st) = cfg.ipc_state {
                    st.host_ready.store(true, Ordering::Release);
                }
                tracing::info!(
                    device_code = %cfg.device_code,
                    signal = %cfg.signal_endpoint,
                    "Host registered with relay signaling"
                );
                let (mut sig_tx, mut sig_rx) = sig_transport.into_split();
                let mut hb_interval = tokio::time::interval(Duration::from_secs(20));
                hb_interval.tick().await;

                loop {
                    tokio::select! {
                        _ = shutdown_rx.changed() => {
                            if *shutdown_rx.borrow() {
                                return Ok(());
                            }
                        }
                        _ = hb_interval.tick() => {
                            let hb = Frame::json(
                                Channel::Signaling,
                                &SignalingMsg::HostHeartbeat {
                                    device_code: cfg.device_code.clone(),
                                    lan_ips: Vec::new(),
                                },
                            )?;
                            if sig_tx.send_frame(hb).await.is_err() {
                                break;
                            }
                        }
                        frame_res = sig_rx.recv_frame() => {
                            let Ok(frame) = frame_res else {
                                tracing::warn!("Signaling connection closed; reconnecting");
                                break;
                            };
                            if frame.channel != Channel::Signaling {
                                continue;
                            }
                            let Ok(msg) = frame.parse_json::<SignalingMsg>() else {
                                continue;
                            };
                            match msg {
                                SignalingMsg::SessionIncoming {
                                    session_id,
                                    viewer_id,
                                    actor_name,
                                    mode,
                                    relay_token,
                                    auto_auth_allowed,
                                } => {
                                    let relay_res = if is_ws_endpoint(&cfg.relay_endpoint) {
                                        FrameTransport::connect_ws(&cfg.relay_endpoint).await
                                    } else {
                                        FrameTransport::connect_tcp(&cfg.relay_endpoint).await
                                    };
                                    let caller_hint = Some((actor_name, viewer_id, mode));
                                    match relay_res {
                                        Ok(relay_t) => {
                                            if cfg.once {
                                                return serve_session(
                                                    relay_t,
                                                    session_id,
                                                    relay_token,
                                                    auto_auth_allowed,
                                                    caller_hint,
                                                    cfg,
                                                    shutdown_rx,
                                                )
                                                .await;
                                            }
                                            let sess_cfg = cfg.clone();
                                            let sess_shutdown = shutdown_rx.clone();
                                            tokio::spawn(async move {
                                                if let Err(err) = serve_session(
                                                    relay_t,
                                                    session_id.clone(),
                                                    relay_token,
                                                    auto_auth_allowed,
                                                    caller_hint,
                                                    sess_cfg,
                                                    sess_shutdown,
                                                )
                                                .await
                                                {
                                                    tracing::warn!(%session_id, %err, "Host session failed");
                                                }
                                            });
                                        }
                                        Err(err) => {
                                            tracing::warn!(%session_id, %err, "Failed to connect relay transport");
                                            if cfg.once {
                                                return Err(err);
                                            }
                                        }
                                    }
                                }
                                SignalingMsg::WebRtcOffer { session_id, .. } => {
                                    let reject = SignalingMsg::SessionReject {
                                        session_id,
                                        code: "webrtc_unsupported".to_string(),
                                        message: "Using encrypted WS relay".to_string(),
                                    };
                                    if let Ok(resp) = Frame::json(Channel::Signaling, &reject) {
                                        let _ = sig_tx.send_frame(resp).await;
                                    }
                                }
                                SignalingMsg::SessionClose { session_id, reason } => {
                                    tracing::info!(%session_id, %reason, "Signaling closed session");
                                }
                                _ => {}
                            }
                        }
                    }
                }
                if let Some(ref st) = cfg.ipc_state {
                    st.host_ready.store(false, Ordering::Release);
                }
            }
            Err(err) => {
                if let Some(ref st) = cfg.ipc_state {
                    st.host_ready.store(false, Ordering::Release);
                }
                if cfg.once
                    || matches!(&err, TransportError::Rejected { code, .. } if code == "unauthorized")
                {
                    return Err(err);
                }
                tracing::warn!(%err, backoff_secs = backoff.as_secs(), "Signaling registration failed; retrying");
            }
        }

        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    return Ok(());
                }
            }
            _ = tokio::time::sleep(backoff) => {}
        }
        backoff = (backoff * 2).min(MAX_BACKOFF);
    }
}
