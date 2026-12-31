//! Local host IPC commands, Dual-Principal binding challenge signing, and UDP LAN discovery.

use serde::Deserialize;
use std::path::PathBuf;
use std::time::Duration;
use workspace_agent::ipc_types::send_ipc_request;
use workspace_transport::lan_direct::scan_lan_peers;

pub fn resolve_data_dir(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if !trimmed.is_empty() {
        return PathBuf::from(trimmed);
    }
    #[cfg(windows)]
    {
        use workspace_agent::ipc_types::IPC_STATE_FILE;
        let workspace_dir = PathBuf::from(r"C:\ProgramData\BVDKKH-Workspace");
        if workspace_dir.join(IPC_STATE_FILE).exists() {
            return workspace_dir;
        }
        let legacy_dir = PathBuf::from(r"C:\ProgramData\BVDKKH-Remote");
        if legacy_dir.join(IPC_STATE_FILE).exists() {
            return legacy_dir;
        }
        workspace_dir
    }
    #[cfg(not(windows))]
    {
        std::env::temp_dir().join("bvdkkh-workspace")
    }
}

#[derive(Deserialize)]
struct LocalCmdInput {
    cmd: String,
    #[serde(default)]
    payload: serde_json::Value,
}

pub fn exec_local_host_cmd(data_dir: &str, req_json: &str) -> String {
    let parsed: LocalCmdInput = match serde_json::from_str(req_json) {
        Ok(v) => v,
        Err(e) => {
            return serde_json::json!({
                "ok": false,
                "message": format!("invalid request json: {e}")
            })
            .to_string();
        }
    };
    let resolved = resolve_data_dir(data_dir);
    match send_ipc_request(&resolved, &parsed.cmd, parsed.payload) {
        Ok(resp) => serde_json::to_string(&resp).unwrap_or_else(|_| "{}".into()),
        Err(e) => serde_json::json!({
            "ok": false,
            "message": e
        })
        .to_string(),
    }
}

/// Requests `workspace-host` over local IPC to sign a `User ↔ Device` binding challenge
/// using the machine's Ed25519 private key. Returns JSON `SignedDeviceBinding`.
pub fn sign_device_binding_via_ipc(
    data_dir: Option<&str>,
    user_id: &str,
    client_device_id: &str,
    nonce: &str,
) -> Result<String, String> {
    let resolved = resolve_data_dir(data_dir.unwrap_or(""));
    let resp = send_ipc_request(
        &resolved,
        "sign_device_binding",
        serde_json::json!({
            "user_id": user_id,
            "client_device_id": client_device_id,
            "nonce": nonce,
        }),
    )?;
    if !resp.ok {
        return Err(resp.message);
    }
    serde_json::to_string(&resp.data).map_err(|e| format!("serialize signed binding: {e}"))
}

pub fn scan_lan_json(timeout_ms: u32) -> String {
    let ms = (timeout_ms as u64).clamp(150, 5000);
    let peers = scan_lan_peers(Duration::from_millis(ms));
    serde_json::to_string(&peers).unwrap_or_else(|_| "[]".into())
}
