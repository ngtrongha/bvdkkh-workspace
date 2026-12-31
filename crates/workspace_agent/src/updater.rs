//! Internal LAN Releases Auto-Updater with active-session
//! deferral, same-origin validation, `BKSFX01` footer check, and
//! constant-time SHA-256 verification.

use crate::AgentError;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::process::Command;
use subtle::ConstantTimeEq;

pub const MAX_UPDATE_BYTES: usize = 150 * 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ReleaseAsset {
    pub name: String,
    pub download_url: String,
    pub size: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ReleaseManifest {
    pub tag_name: String,
    pub assets: Vec<ReleaseAsset>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ServerUpdateManifest {
    pub version: String,
    #[serde(default)]
    pub tag_name: String,
    #[serde(default)]
    pub file_name: String,
    #[serde(default)]
    pub file_size: u64,
    pub sha256: String,
    pub download_url: String,
    #[serde(default)]
    pub notes: String,
    #[serde(default)]
    pub published_at: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UpdateState {
    UpToDate,
    DeferredByActiveSession,
    ReadyToInstall,
}

/// Parses `v2.0.1` or `2.0.1` into `(major, minor, patch)` for comparison.
pub fn parse_semver(version: &str) -> Option<(u32, u32, u32)> {
    let clean = version.trim().trim_start_matches(['v', 'V']);
    let core = clean.split('-').next()?;
    let mut parts = core.split('.');
    let major = parts.next()?.parse().ok()?;
    let minor = parts.next()?.parse().ok()?;
    let patch = parts.next()?.parse().ok()?;
    Some((major, minor, patch))
}

pub fn is_newer_version(current: &str, candidate: &str) -> bool {
    match (parse_semver(current), parse_semver(candidate)) {
        (Some(cur), Some(cand)) => cand > cur,
        _ => false,
    }
}

/// Defers installation whenever a technician remote session is active.
pub fn evaluate_update_readiness(
    current_version: &str,
    candidate_version: &str,
    active_sessions: usize,
) -> UpdateState {
    if !is_newer_version(current_version, candidate_version) {
        return UpdateState::UpToDate;
    }
    if active_sessions > 0 {
        UpdateState::DeferredByActiveSession
    } else {
        UpdateState::ReadyToInstall
    }
}

/// Selects the matching Windows 10/11 x64 release asset.
pub fn select_windows_asset(assets: &[ReleaseAsset]) -> Option<&ReleaseAsset> {
    assets.iter().find(|a| {
        let lower = a.name.to_ascii_lowercase();
        lower.contains("win10-x64") || lower.contains("windows-x64")
    })
}

/// Verifies downloaded bytes against a 64-hex SHA-256 digest in constant time.
pub fn verify_sha256_constant_time(bytes: &[u8], expected_hex: &str) -> Result<(), AgentError> {
    let expected_norm = expected_hex.trim().to_ascii_lowercase();
    if expected_norm.len() != 64 || !expected_norm.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(AgentError::IntegrityFailed(
            "expected sha256 must be 64 hex chars".into(),
        ));
    }
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    let actual_hex = format!("{:x}", hasher.finalize());
    if bool::from(actual_hex.as_bytes().ct_eq(expected_norm.as_bytes())) {
        Ok(())
    } else {
        Err(AgentError::IntegrityFailed(
            "update payload SHA-256 mismatch".into(),
        ))
    }
}

/// Verifies that the downloaded installer carries the `BKSFX01\0` self-extracting footer.
pub fn has_valid_sfx_footer(bytes: &[u8]) -> bool {
    if bytes.len() < 56 {
        return false;
    }
    let magic_start = bytes.len() - 56;
    &bytes[magic_start..magic_start + 8] == b"BKSFX01\0"
}

fn is_safe_exe_basename(name: &str) -> bool {
    let trimmed = name.trim();
    !trimmed.is_empty()
        && !trimmed.contains('/')
        && !trimmed.contains('\\')
        && !trimmed.contains("..")
        && trimmed.to_ascii_lowercase().ends_with(".exe")
}

/// Validates manifest metadata and resolves a strictly same-origin download URL.
pub fn validate_update_manifest(
    api_base: &str,
    manifest: &ServerUpdateManifest,
) -> Result<String, AgentError> {
    if parse_semver(&manifest.version).is_none() {
        return Err(AgentError::InvalidInput(
            "update manifest has invalid semver version".into(),
        ));
    }
    let sha = manifest.sha256.trim();
    if sha.len() != 64 || !sha.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(AgentError::IntegrityFailed(
            "update manifest missing 64-hex sha256".into(),
        ));
    }
    if !is_safe_exe_basename(&manifest.file_name) {
        return Err(AgentError::PolicyBlocked(
            "update manifest file_name must be a clean .exe basename".into(),
        ));
    }
    crate::deployment::resolve_same_origin_deploy_url(api_base, &manifest.download_url)
}

pub fn parse_server_update_manifest_json(raw: &serde_json::Value) -> Option<ServerUpdateManifest> {
    if let Some(data) = raw.get("data") {
        if data.is_null() {
            return None;
        }
        return serde_json::from_value(data.clone()).ok();
    }
    serde_json::from_value(raw.clone()).ok()
}

/// Converts a `/api/v1/releases/latest` manifest JSON (with `artifacts.windows_exe` /
/// `windows_zip`) into a `ServerUpdateManifest` when `/api/agent/update/latest` is absent.
fn parse_v1_releases_manifest(raw: &serde_json::Value) -> Option<ServerUpdateManifest> {
    let version = raw.get("version")?.as_str()?.trim().to_string();
    let tag_name = raw
        .get("tag_name")
        .and_then(|v| v.as_str())
        .unwrap_or(&version)
        .to_string();
    let artifacts = raw.get("artifacts")?.as_object()?;
    let chosen = artifacts
        .get("windows_exe")
        .or_else(|| artifacts.get("windows_msi"))
        .or_else(|| artifacts.get("windows_zip"))?;
    let file_name = chosen.get("filename")?.as_str()?.trim().to_string();
    let sha256 = chosen.get("sha256")?.as_str()?.trim().to_string();
    let download_url = chosen.get("url")?.as_str()?.trim().to_string();
    let file_size = chosen.get("size").and_then(|v| v.as_u64()).unwrap_or(0);
    let notes = raw
        .get("notes")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let published_at = raw
        .get("published_at")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    Some(ServerUpdateManifest {
        version,
        tag_name,
        file_name,
        file_size,
        sha256,
        download_url,
        notes,
        published_at,
    })
}

pub async fn fetch_server_update_manifest(
    client: &reqwest::Client,
    api_base: &str,
) -> Result<Option<ServerUpdateManifest>, AgentError> {
    fetch_server_update_manifest_with_token(client, api_base, None).await
}

pub async fn fetch_server_update_manifest_with_token(
    client: &reqwest::Client,
    api_base: &str,
    device_token: Option<&str>,
) -> Result<Option<ServerUpdateManifest>, AgentError> {
    let base = api_base.trim().trim_end_matches('/');
    let primary_url = format!("{base}/api/agent/update/latest");
    let mut req = client.get(&primary_url);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    if let Ok(token) = std::env::var("DEPLOYMENT_AGENT_TOKEN") {
        let trimmed = token.trim();
        if !trimmed.is_empty() {
            req = req.header("X-Agent-Token", trimmed);
        }
    }
    let resp = req.send().await?;
    let json_val: serde_json::Value = if resp.status() == reqwest::StatusCode::NOT_FOUND {
        let fallback_url = format!("{base}/api/v1/releases/latest");
        let mut fb_req = client.get(&fallback_url);
        if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
            fb_req = fb_req.bearer_auth(tok);
        }
        let fb_resp = fb_req.send().await?.error_for_status()?;
        let fb_json: serde_json::Value = fb_resp.json().await?;
        let Some(manifest) = parse_v1_releases_manifest(&fb_json) else {
            return Ok(None);
        };
        validate_update_manifest(api_base, &manifest)?;
        return Ok(Some(manifest));
    } else {
        resp.error_for_status()?.json().await?
    };

    let Some(manifest) = parse_server_update_manifest_json(&json_val) else {
        return Ok(None);
    };
    validate_update_manifest(api_base, &manifest)?;
    Ok(Some(manifest))
}

pub async fn download_and_stage_update(
    client: &reqwest::Client,
    api_base: &str,
    data_dir: &Path,
    manifest: &ServerUpdateManifest,
) -> Result<PathBuf, AgentError> {
    let resolved_url = validate_update_manifest(api_base, manifest)?;
    let mut req = client.get(&resolved_url);
    if let Ok(token) = std::env::var("DEPLOYMENT_AGENT_TOKEN") {
        let trimmed = token.trim();
        if !trimmed.is_empty() {
            req = req.header("X-Agent-Token", trimmed);
        }
    }
    let resp = req.send().await?.error_for_status()?;
    if let Some(len) = resp.content_length()
        && len > MAX_UPDATE_BYTES as u64
    {
        return Err(AgentError::IntegrityFailed(
            "update download exceeds MAX_UPDATE_BYTES".into(),
        ));
    }
    let bytes = resp.bytes().await?;
    if bytes.len() > MAX_UPDATE_BYTES {
        return Err(AgentError::IntegrityFailed(
            "update download exceeds MAX_UPDATE_BYTES".into(),
        ));
    }
    verify_sha256_constant_time(&bytes, &manifest.sha256)?;
    if !has_valid_sfx_footer(&bytes) {
        return Err(AgentError::IntegrityFailed(
            "update binary missing BKSFX01 footer".into(),
        ));
    }

    let (maj, min, patch) = parse_semver(&manifest.version)
        .ok_or_else(|| AgentError::InvalidInput("invalid semver".into()))?;
    let updates_root = data_dir.join("updates");
    let version_dir = updates_root.join(format!("{maj}.{min}.{patch}"));
    std::fs::create_dir_all(&version_dir)?;
    let _ = crate::win_acl::harden_directory_acl(&updates_root, false);
    let _ = crate::win_acl::harden_directory_acl(&version_dir, false);

    let staged_exe = version_dir.join(manifest.file_name.trim());
    std::fs::write(&staged_exe, &bytes)?;
    Ok(staged_exe)
}

pub fn launch_staged_update(staged_exe: &Path) -> Result<(), AgentError> {
    let mut cmd = Command::new(staged_exe);
    cmd.args(["--update", "--from-job", "auto-update"]);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_BREAKAWAY_FROM_JOB);
    }
    cmd.spawn()?;
    Ok(())
}
