//! Unified `flutter_rust_bridge` v2 API surface for Remote Desktop, File Transfer,
//! WOL, LAN discovery, and Dual-Principal `workspace-host` IPC challenge signing.

use crate::remote;
use flutter_rust_bridge::frb;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteClientConfigDto {
    pub device_code: String,
    pub relay_ws_url: String,
    pub api_internal_url: String,
    pub api_auth_token: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteSessionStatusDto {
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
pub struct RemoteVideoFrameDto {
    pub frame_seq: u64,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteBridgeEventDto {
    pub target: String,
    pub kind: String,
    pub data_json: String,
}

#[frb(sync)]
pub fn remote_init(config: RemoteClientConfigDto) {
    remote::init_config(remote::RemoteConfig {
        device_code: config.device_code,
        relay_ws_url: config.relay_ws_url,
        api_internal_url: config.api_internal_url,
        api_auth_token: config.api_auth_token,
    });
}

#[frb(sync)]
#[allow(clippy::too_many_arguments)]
pub fn remote_connect(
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
    remote::connect(
        target,
        session_token,
        password,
        session_id,
        viewer_name,
        signal_ws_url,
        relay_ws_url,
        mode,
        stop_others,
    )
}

#[frb(sync)]
pub fn remote_disconnect(target: Option<String>) {
    remote::disconnect(target.as_deref());
}

#[frb(sync)]
pub fn remote_disconnect_all() {
    remote::disconnect_all();
}

#[frb(sync)]
pub fn remote_status(target: Option<String>) -> RemoteSessionStatusDto {
    let s = remote::status(target.as_deref());
    RemoteSessionStatusDto {
        protocol_version: s.protocol_version,
        device_code: s.device_code,
        connected: s.connected,
        connecting: s.connecting,
        active_target: s.active_target,
        peer_hostname: s.peer_hostname,
        frame_seq: s.frame_seq,
        width: s.width,
        height: s.height,
        fps: s.fps,
        rtt_ms: s.rtt_ms,
        last_error: s.last_error,
        supported_codecs: s.supported_codecs,
        hw_codecs: s.hw_codecs,
        peer_codecs: s.peer_codecs,
        active_codec: s.active_codec,
        codec_hw: s.codec_hw,
    }
}

#[frb(sync)]
pub fn remote_poll_frame(target: Option<String>) -> Option<RemoteVideoFrameDto> {
    let (frame_seq, width, height, rgba) = remote::poll_frame(target.as_deref())?;
    Some(RemoteVideoFrameDto {
        frame_seq,
        width,
        height,
        rgba,
    })
}

#[frb(sync)]
pub fn remote_poll_events() -> Vec<RemoteBridgeEventDto> {
    remote::poll_events()
        .into_iter()
        .map(|e| RemoteBridgeEventDto {
            target: e.target,
            kind: e.kind,
            data_json: e.data.to_string(),
        })
        .collect()
}

#[frb(sync)]
pub fn remote_send_input_json(target: Option<String>, input_json: String) -> Result<(), String> {
    remote::send_input_json(target.as_deref(), &input_json)
}

#[frb(sync)]
pub fn remote_send_control_json(
    target: Option<String>,
    control_json: String,
) -> Result<(), String> {
    remote::send_control_json(target.as_deref(), &control_json)
}

#[frb(sync)]
pub fn remote_set_audio_muted(target: Option<String>, muted: bool) {
    remote::set_audio_muted(target.as_deref(), muted);
}

#[frb(sync)]
pub fn remote_list_dir(
    target: Option<String>,
    path: String,
    include_hidden: bool,
) -> Result<u32, String> {
    remote::list_dir(target.as_deref(), path, include_hidden)
}

#[frb(sync)]
pub fn remote_upload_file(
    target: Option<String>,
    local_path: String,
    remote_dir: String,
) -> Result<u32, String> {
    remote::upload_file(target.as_deref(), local_path, remote_dir)
}

#[frb(sync)]
pub fn remote_download_file(
    target: Option<String>,
    remote_path: String,
    local_path: String,
) -> Result<u32, String> {
    remote::download_file(target.as_deref(), remote_path, local_path)
}

#[frb(sync)]
pub fn remote_delete_path(target: Option<String>, remote_path: String) -> Result<u32, String> {
    remote::delete_path(target.as_deref(), remote_path)
}

#[frb(sync)]
pub fn remote_mkdir(target: Option<String>, remote_path: String) -> Result<u32, String> {
    remote::mkdir(target.as_deref(), remote_path)
}

#[frb(sync)]
pub fn remote_cancel_transfer(target: Option<String>, transfer_id: u32) -> Result<(), String> {
    remote::cancel_transfer(target.as_deref(), transfer_id)
}

#[frb(sync)]
pub fn remote_send_wol(macs: Vec<String>, subnet: Option<String>) -> Result<u32, String> {
    remote::send_wol(macs, subnet)
}

#[frb(sync)]
pub fn remote_scan_lan_peers_json(timeout_ms: u32) -> String {
    remote::local_ops::scan_lan_json(timeout_ms)
}

#[frb(sync)]
pub fn host_ipc_command(data_dir: Option<String>, req_json: String) -> String {
    remote::local_ops::exec_local_host_cmd(data_dir.as_deref().unwrap_or(""), &req_json)
}

/// Asks local `workspace-host` service over IPC to sign a `User ↔ Device` binding challenge
/// using the Machine Principal Ed25519 key. Returns JSON `SignedDeviceBinding`.
#[frb(sync)]
pub fn host_ipc_sign_device_binding(
    data_dir: Option<String>,
    user_id: String,
    client_device_id: String,
    nonce: String,
) -> Result<String, String> {
    remote::local_ops::sign_device_binding_via_ipc(
        data_dir.as_deref(),
        &user_id,
        &client_device_id,
        &nonce,
    )
}
