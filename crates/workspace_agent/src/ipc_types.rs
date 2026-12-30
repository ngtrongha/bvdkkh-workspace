//! Shared loopback JSON IPC contract between `workspace-host` and UI clients
//! (`bvdkkh-bridge` / `bvdkkh-client` / `workspace-host --ui`).

use crate::identity::HostSettings;
use serde::{Deserialize, Serialize};
use std::io::{BufRead, BufReader, Write};
use std::net::TcpStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const IPC_STATE_FILE: &str = "bvdkkh_ipc.json";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IpcEndpoint {
    pub port: u16,
    pub token: String,
    pub pid: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IpcRequest {
    pub token: String,
    pub cmd: String,
    #[serde(default)]
    pub payload: serde_json::Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IncomingChatItem {
    pub sender: String,
    pub text: String,
    pub timestamp_ms: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IncomingSessionInfo {
    pub session_id: String,
    pub caller_name: String,
    pub peer_ip: String,
    pub state: String, // "pending" | "active"
    pub allow_input: bool,
    pub allow_clipboard: bool,
    pub allow_file_transfer: bool,
    pub allow_audio: bool,
    #[serde(default)]
    pub chat_messages: Vec<IncomingChatItem>,
    #[serde(default)]
    pub caller_hostname: String,
    #[serde(default)]
    pub caller_device_code: String,
    #[serde(default)]
    pub session_mode: String,
    #[serde(default)]
    pub is_priority: bool,
    #[serde(default)]
    pub auth_kind: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IpcStatusPayload {
    pub device_code: String,
    pub hostname: String,
    pub host_ready: bool,
    pub api_route: String,
    pub service_installed: bool,
    pub service_running: bool,
    pub is_portable: bool,
    pub temp_password: String,
    pub has_custom_password: bool,
    pub password_mode: String,
    pub access_mode: String,
    pub privacy_curtain_active: bool,
    pub vip_locked: bool,
    #[serde(default)]
    pub has_unlock_pin: bool,
    pub incoming_sessions: Vec<IncomingSessionInfo>,
    pub settings: HostSettings,
    pub version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IpcResponse {
    pub ok: bool,
    pub device_code: String,
    pub host_ready: bool,
    pub privacy_curtain_active: bool,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub status: Option<IpcStatusPayload>,
    #[serde(default)]
    pub data: serde_json::Value,
}

pub fn ipc_endpoint_path(data_dir: &Path) -> PathBuf {
    data_dir.join(IPC_STATE_FILE)
}

/// Sends a JSON IPC request with optional payload to the local `workspace-host` daemon.
pub fn send_ipc_request(
    data_dir: &Path,
    cmd: &str,
    payload: serde_json::Value,
) -> Result<IpcResponse, String> {
    let ep_file = ipc_endpoint_path(data_dir);
    let raw = std::fs::read_to_string(&ep_file)
        .map_err(|e| format!("read {}: {e}", ep_file.display()))?;
    let ep: IpcEndpoint =
        serde_json::from_str(&raw).map_err(|e| format!("parse ipc endpoint: {e}"))?;
    let mut stream = TcpStream::connect_timeout(
        &format!("127.0.0.1:{}", ep.port)
            .parse()
            .map_err(|e| format!("bad ipc addr: {e}"))?,
        Duration::from_secs(1),
    )
    .map_err(|e| format!("connect ipc: {e}"))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));

    let req = IpcRequest {
        token: ep.token,
        cmd: cmd.to_string(),
        payload,
    };
    let mut bytes = serde_json::to_vec(&req).map_err(|e| e.to_string())?;
    bytes.push(b'\n');
    stream
        .write_all(&bytes)
        .map_err(|e| format!("write ipc: {e}"))?;
    stream.flush().map_err(|e| format!("flush ipc: {e}"))?;

    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("read ipc response: {e}"))?;
    serde_json::from_str::<IpcResponse>(line.trim()).map_err(|e| format!("parse ipc response: {e}"))
}
