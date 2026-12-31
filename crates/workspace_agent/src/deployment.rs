//! Remote software deployment agent: SHA-256 verified downloads, variable
//! expansion, execution reporting, HTTP heartbeat WOL polling, and AgentWS loop.

use crate::AgentError;
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{RwLock, mpsc};
use tokio_tungstenite::{
    connect_async,
    tungstenite::{Message, client::IntoClientRequest, http::HeaderValue},
};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum DeployActionKind {
    DownloadAndRun,
    RunCommand,
    SetRegistry,
    Uninstall,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeployCommand {
    pub task_id: String,
    pub kind: DeployActionKind,
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub sha256: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub target_path: String,
    #[serde(default)]
    pub reg_path: String,
    #[serde(default)]
    pub reg_name: String,
    #[serde(default)]
    pub reg_value: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeployReport {
    pub task_id: String,
    pub device_code: String,
    pub success: bool,
    pub exit_code: i32,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct WolJob {
    pub id: i64,
    #[serde(default)]
    pub macs: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HeartbeatRequest {
    pub device_id: String,
    pub uuid: String,
    pub agent_version: String,
    pub os: String,
    pub hostname: String,
}

#[derive(Debug, Clone, Deserialize)]
struct HeartbeatResponse {
    #[serde(default)]
    #[allow(dead_code)]
    status: String,
    #[serde(default)]
    wol_jobs: Option<Vec<WolJob>>,
    #[serde(default)]
    data: Option<HeartbeatData>,
}

#[derive(Debug, Clone, Deserialize)]
struct HeartbeatData {
    #[serde(default)]
    wol_jobs: Option<Vec<WolJob>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct WolResultPayload {
    id: i64,
    sent: usize,
    error: String,
}

#[derive(Debug, Clone, Deserialize)]
struct BackendDeployJob {
    job_id: i64,
    #[serde(default)]
    file_name: String,
    #[serde(default)]
    sha256: String,
    #[serde(default)]
    download_url: String,
    #[serde(default)]
    install_command: String,
}

/// Verifies downloaded payload bytes against an expected hex SHA-256 digest.
pub fn verify_sha256(bytes: &[u8], expected_hex: &str) -> Result<(), AgentError> {
    let expected = expected_hex.trim().to_ascii_lowercase();
    if expected.len() != 64 {
        return Err(AgentError::IntegrityFailed(
            "Expected SHA-256 must be 64 hex chars".into(),
        ));
    }
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    let actual = format!("{:x}", hasher.finalize());
    if actual != expected {
        return Err(AgentError::IntegrityFailed(format!(
            "SHA-256 mismatch: expected {expected}, got {actual}"
        )));
    }
    Ok(())
}

/// Expands hospital deployment tokens (`%DEVICE_CODE%`, `%DATA_DIR%`).
pub fn expand_hospital_vars(input: &str, device_code: &str, data_dir: &Path) -> String {
    input
        .replace("%DEVICE_CODE%", device_code)
        .replace("%DATA_DIR%", &data_dir.to_string_lossy())
}

pub async fn download_verified_payload(
    client: &reqwest::Client,
    url: &str,
    expected_sha256: &str,
    dest_path: &Path,
) -> Result<(), AgentError> {
    download_verified_payload_with_token(client, url, expected_sha256, dest_path, None).await
}

pub async fn download_verified_payload_with_token(
    client: &reqwest::Client,
    url: &str,
    expected_sha256: &str,
    dest_path: &Path,
    device_token: Option<&str>,
) -> Result<(), AgentError> {
    let mut req = client.get(url);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    let resp = req.send().await?.error_for_status()?;
    let bytes = resp.bytes().await?;
    verify_sha256(&bytes, expected_sha256)?;
    if let Some(parent) = dest_path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::write(dest_path, &bytes)?;
    Ok(())
}

pub async fn report_deploy_result(
    client: &reqwest::Client,
    api_base: &str,
    report: &DeployReport,
) -> Result<(), AgentError> {
    let url = format!("{}/api/agent/deploy/report", api_base.trim_end_matches('/'));
    client
        .post(url)
        .json(report)
        .send()
        .await?
        .error_for_status()?;
    Ok(())
}

fn os_label() -> &'static str {
    if cfg!(windows) {
        "windows"
    } else {
        std::env::consts::OS
    }
}

fn optional_agent_token() -> Option<String> {
    std::env::var("DEPLOYMENT_AGENT_TOKEN")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

/// Builds a `HeartbeatRequest` matching `backend/app/controller/api/agent.go`.
pub fn build_heartbeat_request(
    device_code: &str,
    uuid: &str,
    version: &str,
    hostname: &str,
) -> HeartbeatRequest {
    HeartbeatRequest {
        device_id: device_code.to_string(),
        uuid: uuid.to_string(),
        agent_version: version.to_string(),
        os: os_label().to_string(),
        hostname: hostname.to_string(),
    }
}

fn execute_wol_job(job: &WolJob) -> (usize, String) {
    let mut sent_total = 0usize;
    let mut errors: Vec<String> = Vec::new();
    for mac in &job.macs {
        let trimmed = mac.trim();
        if trimmed.is_empty() {
            continue;
        }
        match crate::wol::broadcast_wol(trimmed, None) {
            Ok(n) => sent_total += n,
            Err(err) => errors.push(format!("{trimmed}: {err}")),
        }
    }
    (sent_total, errors.join("; "))
}

/// Sends `POST /api/agent/deployment/heartbeat`, executes any claimed `wol_jobs`
/// via `crate::wol::broadcast_wol`, reports results best-effort, and returns the jobs.
pub async fn send_heartbeat(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    uuid: &str,
    version: &str,
    hostname: &str,
) -> Result<Vec<WolJob>, AgentError> {
    send_heartbeat_with_token(client, api_base, device_code, uuid, version, hostname, None).await
}

pub async fn send_heartbeat_with_token(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    uuid: &str,
    version: &str,
    hostname: &str,
    device_token: Option<&str>,
) -> Result<Vec<WolJob>, AgentError> {
    let base = api_base.trim_end_matches('/');
    let url = format!("{base}/api/agent/deployment/heartbeat");
    let body = build_heartbeat_request(device_code, uuid, version, hostname);

    let mut req = client.post(&url).json(&body);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    let token = optional_agent_token();
    if let Some(ref t) = token {
        req = req.header("X-Agent-Token", t);
    }

    let resp: HeartbeatResponse = req.send().await?.error_for_status()?.json().await?;
    let jobs = resp
        .wol_jobs
        .or_else(|| resp.data.and_then(|d| d.wol_jobs))
        .unwrap_or_default();

    for job in &jobs {
        let (sent, err_msg) = execute_wol_job(job);
        tracing::info!(job_id = job.id, sent, "Executed heartbeat WOL job");
        let mut res_req = client
            .post(format!("{base}/api/agent/deployment/wol/result"))
            .json(&WolResultPayload {
                id: job.id,
                sent,
                error: err_msg,
            });
        if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
            res_req = res_req.bearer_auth(tok);
        }
        if let Some(ref t) = token {
            res_req = res_req.header("X-Agent-Token", t);
        }
        let _ = res_req.send().await;
    }

    Ok(jobs)
}

fn percent_encode(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for byte in input.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b'~') {
            out.push(byte as char);
        } else {
            out.push('%');
            out.push_str(&format!("{byte:02X}"));
        }
    }
    out
}

fn url_origin_host(url: &str) -> Option<(&str, &str)> {
    let (scheme, rest) = url.split_once("://")?;
    let authority = rest.split('/').next()?.split('?').next()?;
    let host = if authority.starts_with('[') {
        authority.split(']').next()?.trim_start_matches('[')
    } else {
        authority.split(':').next()?
    };
    Some((scheme, host))
}

fn is_loopback_host(host: &str) -> bool {
    matches!(
        host.to_ascii_lowercase().as_str(),
        "127.0.0.1" | "localhost" | "::1"
    )
}

fn allow_insecure_ws_deploy() -> bool {
    std::env::var("BVDKKH_ALLOW_INSECURE_WS_DEPLOY")
        .ok()
        .is_some_and(|v| matches!(v.trim(), "1" | "true" | "TRUE"))
}

pub fn resolve_same_origin_deploy_url(api_base: &str, raw_url: &str) -> Result<String, AgentError> {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return Err(AgentError::InvalidInput(
            "empty deployment download_url".into(),
        ));
    }
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        let base_norm = api_base.trim().trim_end_matches('/');
        let base_auth = url_origin_host(base_norm);
        let url_auth = url_origin_host(trimmed);
        let base_origin = base_norm
            .split_once("://")
            .and_then(|(s, r)| r.split('/').next().map(|a| format!("{s}://{a}")));
        let url_origin = trimmed
            .split_once("://")
            .and_then(|(s, r)| r.split('/').next().map(|a| format!("{s}://{a}")));
        if base_auth.is_some() && base_origin == url_origin && url_auth.is_some() {
            Ok(trimmed.to_string())
        } else {
            Err(AgentError::PolicyBlocked(
                "cross-origin deployment download_url rejected".into(),
            ))
        }
    } else if trimmed.starts_with('/') {
        Ok(format!(
            "{}{}",
            api_base.trim().trim_end_matches('/'),
            trimmed
        ))
    } else {
        Ok(format!(
            "{}/{}",
            api_base.trim().trim_end_matches('/'),
            trimmed
        ))
    }
}

/// Converts an HTTP(S) `api_base` into the Go AgentWS endpoint URL.
pub fn build_deployment_ws_url(
    api_base: &str,
    device_code: &str,
    uuid: &str,
    version: &str,
    hostname: &str,
) -> Result<String, AgentError> {
    let trimmed = api_base.trim().trim_end_matches('/');
    let ws_base = if let Some(rest) = trimmed.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("ws://{rest}")
    } else if trimmed.starts_with("ws://") || trimmed.starts_with("wss://") {
        trimmed.to_string()
    } else {
        return Err(AgentError::InvalidInput(format!(
            "Invalid api_base URL scheme: {api_base}"
        )));
    };

    if ws_base.starts_with("ws://") {
        let host = url_origin_host(&ws_base).map(|(_, h)| h).unwrap_or("");
        if !is_loopback_host(host) && !allow_insecure_ws_deploy() {
            return Err(AgentError::PolicyBlocked(
                "cleartext ws:// deployment is blocked for non-loopback hosts".into(),
            ));
        }
    }

    Ok(format!(
        "{ws_base}/api/agent/deployment/ws?device_id={}&uuid={}&hostname={}&os={}&agent_version={}",
        percent_encode(device_code),
        percent_encode(uuid),
        percent_encode(hostname),
        os_label(),
        percent_encode(version),
    ))
}

/// Parses an inbound `wol` / `wol_job` WebSocket JSON message.
pub fn parse_ws_wol_job(val: &serde_json::Value) -> Option<WolJob> {
    let id = val.get("id").and_then(|v| v.as_i64())?;
    let macs: Vec<String> = val
        .get("macs")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|m| m.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();
    Some(WolJob { id, macs })
}

fn split_command_args_safe(cmd: &str) -> Result<Vec<String>, AgentError> {
    const FORBIDDEN: [char; 9] = ['&', '|', ';', '>', '<', '`', '$', '^', '\n'];
    if cmd.chars().any(|c| FORBIDDEN.contains(&c)) {
        return Err(AgentError::PolicyBlocked(
            "install_command contains forbidden shell metacharacters".into(),
        ));
    }
    let mut args = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    for ch in cmd.chars() {
        match ch {
            '"' => in_quotes = !in_quotes,
            c if c.is_whitespace() && !in_quotes => {
                if !cur.is_empty() {
                    args.push(std::mem::take(&mut cur));
                }
            }
            c => cur.push(c),
        }
    }
    if in_quotes {
        return Err(AgentError::InvalidInput(
            "unclosed quote in install_command".into(),
        ));
    }
    if !cur.is_empty() {
        args.push(cur);
    }
    Ok(args)
}

async fn execute_backend_deploy_job(
    http: &reqwest::Client,
    api_base: &str,
    job: &BackendDeployJob,
    device_code: &str,
    data_dir: &Path,
    device_token: Option<&str>,
) -> (bool, i32, String, String) {
    let raw_dl = if !job.download_url.trim().is_empty() {
        job.download_url.as_str()
    } else {
        return (false, -1, "missing download_url".into(), String::new());
    };
    let resolved_url = match resolve_same_origin_deploy_url(api_base, raw_dl) {
        Ok(u) => u,
        Err(err) => {
            return (
                false,
                -1,
                format!("download_url rejected: {err}"),
                String::new(),
            );
        }
    };
    if job.sha256.trim().len() != 64 {
        return (
            false,
            -1,
            "missing or invalid 64-hex sha256".into(),
            String::new(),
        );
    }

    let deploy_root = data_dir.join("deploy");
    let _ = std::fs::create_dir_all(&deploy_root);
    let _ = crate::win_acl::harden_directory_acl(&deploy_root, false);
    let job_dir = deploy_root.join(job.job_id.to_string());
    let file_name = Path::new(&job.file_name)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("payload.exe");
    let dest = job_dir.join(file_name);

    if let Err(err) =
        download_verified_payload_with_token(http, &resolved_url, &job.sha256, &dest, device_token)
            .await
    {
        return (
            false,
            -1,
            format!("download/verify failed: {err}"),
            String::new(),
        );
    }
    let _ = crate::win_acl::harden_directory_acl(&job_dir, false);

    let raw_cmd = job.install_command.trim();
    if raw_cmd.is_empty() {
        let msg = format!("downloaded {}", dest.display());
        return (true, 0, msg.clone(), msg);
    }

    let expanded = expand_hospital_vars(raw_cmd, device_code, data_dir)
        .replace("%FILE%", &dest.to_string_lossy())
        .replace("{FILE}", &dest.to_string_lossy());
    let args = match split_command_args_safe(&expanded) {
        Ok(a) if !a.is_empty() => a,
        Ok(_) => {
            let msg = format!("downloaded {}", dest.display());
            return (true, 0, msg.clone(), msg);
        }
        Err(err) => return (false, -1, err.to_string(), err.to_string()),
    };

    let (program, exec_args): (PathBuf, Vec<String>) =
        if args[0].eq_ignore_ascii_case("msiexec") || args[0].eq_ignore_ascii_case("msiexec.exe") {
            (
                crate::win_acl::system32_exe("msiexec.exe"),
                args[1..].to_vec(),
            )
        } else if args[0].eq_ignore_ascii_case("powershell")
            || args[0].eq_ignore_ascii_case("powershell.exe")
        {
            (
                crate::win_acl::system32_exe(r"WindowsPowerShell\v1.0\powershell.exe"),
                args[1..].to_vec(),
            )
        } else if dest
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| e.eq_ignore_ascii_case("msi"))
        {
            let mut msi_args = vec!["/i".to_string(), dest.to_string_lossy().to_string()];
            msi_args.extend(args.into_iter().skip(1));
            (crate::win_acl::system32_exe("msiexec.exe"), msi_args)
        } else {
            (dest.clone(), args[1..].to_vec())
        };
    let (ok, code, log_out) = run_verified_binary(program, exec_args).await;
    let summary = if ok {
        if log_out.is_empty() {
            "completed".into()
        } else {
            log_out.chars().take(512).collect()
        }
    } else {
        log_out.chars().take(512).collect()
    };
    (ok, code, summary, log_out)
}

fn default_deploy_data_dir() -> PathBuf {
    #[cfg(windows)]
    {
        PathBuf::from(r"C:\ProgramData\BVDKKH-Workspace")
    }
    #[cfg(not(windows))]
    {
        std::env::temp_dir().join("bvdkkh-workspace")
    }
}

fn execute_power_action(action: &str) -> Result<(), AgentError> {
    match action.trim() {
        "restart" => {
            #[cfg(windows)]
            {
                let exe = crate::win_acl::system32_exe("shutdown.exe");
                std::process::Command::new(exe)
                    .args([
                        "/r",
                        "/t",
                        "5",
                        "/f",
                        "/c",
                        "Restart requested by BVDKKH Workspace",
                    ])
                    .spawn()?;
                Ok(())
            }
            #[cfg(not(windows))]
            {
                tracing::info!("Power action 'restart' ignored on non-Windows host");
                Ok(())
            }
        }
        "shutdown" => {
            #[cfg(windows)]
            {
                let exe = crate::win_acl::system32_exe("shutdown.exe");
                std::process::Command::new(exe)
                    .args([
                        "/s",
                        "/t",
                        "5",
                        "/f",
                        "/c",
                        "Shutdown requested by BVDKKH Workspace",
                    ])
                    .spawn()?;
                Ok(())
            }
            #[cfg(not(windows))]
            {
                tracing::info!("Power action 'shutdown' ignored on non-Windows host");
                Ok(())
            }
        }
        "lock" => {
            #[cfg(windows)]
            {
                let exe = crate::win_acl::system32_exe("rundll32.exe");
                std::process::Command::new(exe)
                    .args(["user32.dll,LockWorkStation"])
                    .spawn()?;
                Ok(())
            }
            #[cfg(not(windows))]
            {
                tracing::info!("Power action 'lock' ignored on non-Windows host");
                Ok(())
            }
        }
        other => Err(AgentError::InvalidInput(format!(
            "unsupported power_action: {other}"
        ))),
    }
}

async fn run_verified_binary(program: PathBuf, args: Vec<String>) -> (bool, i32, String) {
    let res = tokio::task::spawn_blocking(move || {
        std::process::Command::new(&program).args(&args).output()
    })
    .await;

    match res {
        Ok(Ok(out)) => {
            let code = out.status.code().unwrap_or(-1);
            let msg = if out.status.success() {
                String::from_utf8_lossy(&out.stdout).trim().to_string()
            } else {
                String::from_utf8_lossy(&out.stderr).trim().to_string()
            };
            (out.status.success(), code, msg)
        }
        Ok(Err(e)) => (false, -1, e.to_string()),
        Err(e) => (false, -1, e.to_string()),
    }
}

async fn poll_pending_jobs(
    http: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    uuid: &str,
    device_token: Option<&str>,
) -> Vec<BackendDeployJob> {
    let url = format!(
        "{}/api/agent/deployment/jobs?device_id={}&uuid={}",
        api_base.trim_end_matches('/'),
        percent_encode(device_code),
        percent_encode(uuid),
    );
    let mut req = http.get(url);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    let Ok(resp) = req.send().await else {
        return Vec::new();
    };
    if !resp.status().is_success() {
        return Vec::new();
    }
    let Ok(val) = resp.json::<serde_json::Value>().await else {
        return Vec::new();
    };
    let arr = val
        .get("data")
        .and_then(|d| d.as_array())
        .or_else(|| val.as_array());
    let Some(items) = arr else {
        return Vec::new();
    };
    items
        .iter()
        .filter_map(|item| {
            if let Ok(job) = serde_json::from_value::<BackendDeployJob>(item.clone())
                && !job.download_url.is_empty()
            {
                return Some(job);
            }
            None
        })
        .collect()
}

/// Optional channels & runtime context for `run_deployment_ws_loop`.
pub struct DeploymentWsOptions {
    pub api_base: String,
    pub device_code: String,
    pub uuid: String,
    pub version: String,
    pub hostname: String,
    pub data_dir: PathBuf,
    pub device_token: Arc<RwLock<String>>,
    pub inventory_trigger_tx: Option<mpsc::UnboundedSender<()>>,
    pub wallpaper_trigger_tx: Option<mpsc::UnboundedSender<()>>,
}

/// Backward-compatible wrapper around `run_deployment_ws_loop_with_options`.
pub async fn run_deployment_ws_loop(
    api_base: String,
    device_code: String,
    uuid: String,
    version: String,
    hostname: String,
    shutdown_rx: tokio::sync::watch::Receiver<bool>,
) {
    run_deployment_ws_loop_with_options(
        DeploymentWsOptions {
            api_base,
            device_code,
            uuid,
            version,
            hostname,
            data_dir: default_deploy_data_dir(),
            device_token: Arc::new(RwLock::new(String::new())),
            inventory_trigger_tx: None,
            wallpaper_trigger_tx: None,
        },
        shutdown_rx,
    )
    .await;
}

/// Connects to `ws(s)://<host>/api/agent/deployment/ws` with `Authorization: Bearer <device_token>`,
/// polls queued jobs on connect, handles ping/pong, WOL jobs, SHA-256 verified deployment jobs
/// (sending `job_log` + `job_status`), `power_action`, `inventory_refresh`, and `wallpaper_refresh`.
pub async fn run_deployment_ws_loop_with_options(
    opts: DeploymentWsOptions,
    mut shutdown_rx: tokio::sync::watch::Receiver<bool>,
) {
    let http = crate::tls::build_http_client(Some(&opts.data_dir), Duration::from_secs(60), false);
    let mut backoff = Duration::from_secs(2);
    const MAX_BACKOFF: Duration = Duration::from_secs(30);
    let mut executed_job_ids: HashSet<i64> = HashSet::new();

    loop {
        if *shutdown_rx.borrow() {
            break;
        }

        let ws_url = match build_deployment_ws_url(
            &opts.api_base,
            &opts.device_code,
            &opts.uuid,
            &opts.version,
            &opts.hostname,
        ) {
            Ok(u) => u,
            Err(err) => {
                tracing::error!(%err, "Cannot build deployment WS URL; stopping loop");
                break;
            }
        };

        let mut ws_req = match ws_url.as_str().into_client_request() {
            Ok(r) => r,
            Err(err) => {
                tracing::error!(%err, "Invalid deployment WS request");
                break;
            }
        };
        let cur_tok = opts.device_token.read().await.clone();
        if !cur_tok.trim().is_empty()
            && let Ok(val) = HeaderValue::from_str(&format!("Bearer {}", cur_tok.trim()))
        {
            ws_req.headers_mut().insert("Authorization", val);
        }
        if let Some(token) = optional_agent_token()
            && let Ok(val) = HeaderValue::from_str(&token)
        {
            ws_req.headers_mut().insert("X-Agent-Token", val);
        }

        match connect_async(ws_req).await {
            Ok((ws, _)) => {
                let sanitized_endpoint = ws_url.split('?').next().unwrap_or(&ws_url);
                tracing::info!(endpoint = %sanitized_endpoint, "Connected to deployment AgentWS");
                backoff = Duration::from_secs(2);
                let (mut sink, mut stream) = ws.split();
                let mut ping_interval = tokio::time::interval(Duration::from_secs(30));
                ping_interval.tick().await;

                // Drain any deployment jobs queued while this device was offline.
                let pending = poll_pending_jobs(
                    &http,
                    &opts.api_base,
                    &opts.device_code,
                    &opts.uuid,
                    (!cur_tok.trim().is_empty()).then_some(cur_tok.as_str()),
                )
                .await;
                for job in pending {
                    if !executed_job_ids.insert(job.job_id) {
                        continue;
                    }
                    let (ok, exit_code, message, full_log) = execute_backend_deploy_job(
                        &http,
                        &opts.api_base,
                        &job,
                        &opts.device_code,
                        &opts.data_dir,
                        (!cur_tok.trim().is_empty()).then_some(cur_tok.as_str()),
                    )
                    .await;
                    if !full_log.is_empty() {
                        let log_msg = serde_json::json!({
                            "type": "job_log",
                            "job_id": job.job_id,
                            "log_type": if ok { "stdout" } else { "stderr" },
                            "content": full_log,
                        });
                        let _ = sink.send(Message::Text(log_msg.to_string().into())).await;
                    }
                    let reply = serde_json::json!({
                        "type": "job_status",
                        "job_id": job.job_id,
                        "status": if ok { "success" } else { "failed" },
                        "exit_code": exit_code,
                        "message": message,
                    });
                    let _ = sink.send(Message::Text(reply.to_string().into())).await;
                }

                loop {
                    tokio::select! {
                        _ = shutdown_rx.changed() => {
                            if *shutdown_rx.borrow() {
                                let _ = sink.close().await;
                                return;
                            }
                        }
                        _ = ping_interval.tick() => {
                            let ping_json = r#"{"type":"ping"}"#.to_string();
                            if sink.send(Message::Text(ping_json.into())).await.is_err() {
                                break;
                            }
                        }
                        incoming = stream.next() => {
                            let Some(Ok(msg)) = incoming else {
                                break;
                            };
                            match msg {
                                Message::Ping(payload) => {
                                    if sink.send(Message::Pong(payload)).await.is_err() {
                                        break;
                                    }
                                }
                                Message::Close(_) => break,
                                Message::Text(text) => {
                                    for line in text.lines() {
                                        let trimmed = line.trim();
                                        if trimmed.is_empty() {
                                            continue;
                                        }
                                        let Ok(val) = serde_json::from_str::<serde_json::Value>(trimmed) else {
                                            continue;
                                        };
                                        let msg_type = val.get("type").and_then(|v| v.as_str()).unwrap_or("");
                                        match msg_type {
                                            "wol_job" | "wol" => {
                                                if let Some(job) = parse_ws_wol_job(&val) {
                                                    let (sent, err_msg) = execute_wol_job(&job);
                                                    let reply = serde_json::json!({
                                                        "type": "wol_result",
                                                        "id": job.id,
                                                        "sent": sent,
                                                        "error": err_msg,
                                                    });
                                                    let _ = sink.send(Message::Text(reply.to_string().into())).await;
                                                }
                                            }
                                            "deployment_job" | "deploy" => {
                                                let job_val = val
                                                    .get("payload")
                                                    .or_else(|| val.get("data"))
                                                    .unwrap_or(&val);
                                                if let Ok(job) = serde_json::from_value::<BackendDeployJob>(job_val.clone()) {
                                                    if !executed_job_ids.insert(job.job_id) {
                                                        tracing::warn!(job_id = job.job_id, "Ignoring replayed deployment_job");
                                                        continue;
                                                    }
                                                    let tok = opts.device_token.read().await.clone();
                                                    let (ok, exit_code, message, full_log) = execute_backend_deploy_job(
                                                        &http,
                                                        &opts.api_base,
                                                        &job,
                                                        &opts.device_code,
                                                        &opts.data_dir,
                                                        (!tok.trim().is_empty()).then_some(tok.as_str()),
                                                    ).await;
                                                    if !full_log.is_empty() {
                                                        let log_msg = serde_json::json!({
                                                            "type": "job_log",
                                                            "job_id": job.job_id,
                                                            "log_type": if ok { "stdout" } else { "stderr" },
                                                            "content": full_log,
                                                        });
                                                        let _ = sink.send(Message::Text(log_msg.to_string().into())).await;
                                                    }
                                                    let reply = serde_json::json!({
                                                        "type": "job_status",
                                                        "job_id": job.job_id,
                                                        "status": if ok { "success" } else { "failed" },
                                                        "exit_code": exit_code,
                                                        "message": message,
                                                    });
                                                    let _ = sink.send(Message::Text(reply.to_string().into())).await;
                                                }
                                            }
                                            "power_action" => {
                                                let action = val.get("action").and_then(|v| v.as_str()).unwrap_or("");
                                                match execute_power_action(action) {
                                                    Ok(()) => tracing::warn!(action = %action, "Executed remote power_action"),
                                                    Err(err) => tracing::warn!(action = %action, %err, "Failed remote power_action"),
                                                }
                                            }
                                            "inventory_refresh" => {
                                                if let Some(ref tx) = opts.inventory_trigger_tx {
                                                    let _ = tx.send(());
                                                }
                                            }
                                            "wallpaper_refresh" => {
                                                if let Some(ref tx) = opts.wallpaper_trigger_tx {
                                                    let _ = tx.send(());
                                                }
                                            }
                                            "pong" => {}
                                            other => {
                                                tracing::debug!(msg_type = %other, "Ignoring unknown AgentWS message");
                                            }
                                        }
                                    }
                                }
                                _ => {}
                            }
                        }
                    }
                }
            }
            Err(err) => {
                tracing::warn!(%err, backoff_secs = backoff.as_secs(), "AgentWS connect failed; retrying");
            }
        }

        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    break;
                }
            }
            _ = tokio::time::sleep(backoff) => {}
        }
        backoff = (backoff * 2).min(MAX_BACKOFF);
    }
}
