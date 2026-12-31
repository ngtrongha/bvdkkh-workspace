//! Device identity, ghost MachineGuid deduplication, and VIP Lock password policy.

use crate::AgentError;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::path::Path;
use subtle::ConstantTimeEq;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeviceIdentity {
    pub device_code: String,
    pub machine_guid: String,
    pub hostname: String,
    pub os_version: String,
    pub protocol_version: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PasswordMode {
    OneTime,
    Permanent,
    #[default]
    Both,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum AccessMode {
    ClickOnly,
    PasswordOnly,
    #[default]
    Both,
}

fn default_false() -> bool {
    false
}

fn default_true() -> bool {
    true
}

fn default_temp_password_len() -> usize {
    6
}

fn default_internal_api() -> String {
    "https://172.16.3.28".to_string()
}

fn default_relay_host() -> String {
    "172.16.3.28".to_string()
}

fn default_tcp_signal_port() -> u16 {
    21126
}

fn default_tcp_relay_port() -> u16 {
    21127
}

fn default_ws_relay_port() -> u16 {
    21128
}

fn default_direct_access_port() -> u16 {
    21129
}

fn default_permission_profile() -> String {
    "custom".to_string()
}

fn default_auto_disconnect_minutes() -> u32 {
    10
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct HostSettings {
    #[serde(default = "default_internal_api")]
    pub api_internal: String,
    #[serde(default = "default_relay_host")]
    pub relay_host: String,
    #[serde(default = "default_tcp_signal_port")]
    pub tcp_signal_port: u16,
    #[serde(default = "default_tcp_relay_port")]
    pub tcp_relay_port: u16,
    #[serde(default = "default_ws_relay_port")]
    pub ws_relay_port: u16,
    #[serde(default)]
    pub password_mode: PasswordMode,
    #[serde(default)]
    pub access_mode: AccessMode,
    #[serde(default = "default_temp_password_len")]
    pub temp_password_len: usize,
    #[serde(default = "default_false")]
    pub numeric_temp_password: bool,
    #[serde(default = "default_false")]
    pub allow_direct_lan: bool,
    #[serde(default = "default_direct_access_port")]
    pub direct_access_port: u16,
    #[serde(default = "default_true")]
    pub ui_locked: bool,
    #[serde(default)]
    pub tech_pin_sha256: Option<String>,
    #[serde(default = "default_permission_profile")]
    pub permission_profile: String,
    #[serde(default = "default_true")]
    pub allow_keyboard: bool,
    #[serde(default = "default_true")]
    pub allow_clipboard: bool,
    #[serde(default = "default_true")]
    pub allow_file_transfer: bool,
    #[serde(default = "default_true")]
    pub allow_audio: bool,
    #[serde(default = "default_true")]
    pub allow_remote_restart: bool,
    #[serde(default = "default_true")]
    pub allow_record_session: bool,
    #[serde(default = "default_true")]
    pub allow_block_input: bool,
    #[serde(default = "default_true")]
    pub allow_privacy_mode: bool,
    #[serde(default = "default_true")]
    pub allow_remote_printer: bool,
    #[serde(default = "default_false")]
    pub allow_remote_config: bool,
    #[serde(default = "default_true")]
    pub allow_lan_discovery: bool,
    #[serde(default)]
    pub ip_whitelist: Vec<String>,
    #[serde(default)]
    pub id_whitelist: Vec<String>,
    #[serde(default = "default_false")]
    pub auto_disconnect_enabled: bool,
    #[serde(default = "default_auto_disconnect_minutes")]
    pub auto_disconnect_minutes: u32,
    #[serde(default = "default_true")]
    pub keep_awake_incoming: bool,
    #[serde(default = "default_true")]
    pub start_on_boot: bool,
    #[serde(default = "default_true")]
    pub enable_hwcodec: bool,
    #[serde(default = "default_true")]
    pub directx_capture: bool,
    #[serde(default = "default_true")]
    pub adaptive_bitrate: bool,
    #[serde(default = "default_false")]
    pub remove_wallpaper_on_session: bool,
    #[serde(default = "default_true")]
    pub wallpaper_update_on_startup: bool,
    #[serde(default = "default_false")]
    pub wallpaper_lock: bool,
    #[serde(default = "default_false")]
    pub auto_record_incoming: bool,
    #[serde(default = "default_true")]
    pub auto_update: bool,
    #[serde(default = "default_true")]
    pub close_to_tray: bool,
    #[serde(default = "default_true")]
    pub use_websocket: bool,
    #[serde(default = "default_false")]
    pub allow_insecure_tls: bool,
    #[serde(default = "default_false")]
    pub disable_udp: bool,
    #[serde(default)]
    pub proxy_server: String,
    #[serde(default)]
    pub proxy_username: String,
    #[serde(default)]
    pub proxy_password: String,
}

impl Default for HostSettings {
    fn default() -> Self {
        Self {
            api_internal: default_internal_api(),
            relay_host: default_relay_host(),
            tcp_signal_port: default_tcp_signal_port(),
            tcp_relay_port: default_tcp_relay_port(),
            ws_relay_port: default_ws_relay_port(),
            password_mode: PasswordMode::Both,
            access_mode: AccessMode::Both,
            temp_password_len: default_temp_password_len(),
            numeric_temp_password: false,
            allow_direct_lan: false,
            direct_access_port: default_direct_access_port(),
            ui_locked: true,
            tech_pin_sha256: None,
            permission_profile: default_permission_profile(),
            allow_keyboard: true,
            allow_clipboard: true,
            allow_file_transfer: true,
            allow_audio: true,
            allow_remote_restart: true,
            allow_record_session: true,
            allow_block_input: true,
            allow_privacy_mode: true,
            allow_remote_printer: true,
            allow_remote_config: false,
            allow_lan_discovery: true,
            ip_whitelist: Vec::new(),
            id_whitelist: Vec::new(),
            auto_disconnect_enabled: false,
            auto_disconnect_minutes: default_auto_disconnect_minutes(),
            keep_awake_incoming: true,
            start_on_boot: true,
            enable_hwcodec: true,
            directx_capture: true,
            adaptive_bitrate: true,
            remove_wallpaper_on_session: false,
            wallpaper_update_on_startup: true,
            wallpaper_lock: false,
            auto_record_incoming: false,
            auto_update: true,
            close_to_tray: true,
            use_websocket: true,
            allow_insecure_tls: false,
            disable_udp: false,
            proxy_server: String::new(),
            proxy_username: String::new(),
            proxy_password: String::new(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct PasswordPolicy {
    /// When true, all static/derived/custom passwords are blocked; only
    /// authorized JWT WebAdmin/IT sessions are allowed.
    pub vip_locked: bool,
    pub custom_password_sha256: Option<String>,
    #[serde(default)]
    pub managed_password_hash: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PasswordVerifyResult {
    ValidCustom,
    ValidManaged,
    ValidOneTime,
    Invalid,
    BlockedByVipLock,
}

pub fn hash_password_sha256(password: &str) -> String {
    workspace_crypto::hash_secret_pbkdf2(password)
}

/// Verifies a session password against custom and per-machine managed hashes, strictly enforcing VIP Lock.
pub fn verify_session_password(
    _device_code: &str,
    provided_password: &str,
    policy: &PasswordPolicy,
) -> PasswordVerifyResult {
    if policy.vip_locked {
        return PasswordVerifyResult::BlockedByVipLock;
    }

    if let Some(ref custom_hash) = policy.custom_password_sha256
        && workspace_crypto::verify_secret_hash(provided_password, custom_hash, None)
    {
        return PasswordVerifyResult::ValidCustom;
    }

    if let Some(ref managed_hash) = policy.managed_password_hash
        && workspace_crypto::verify_secret_hash(provided_password, managed_hash, None)
    {
        return PasswordVerifyResult::ValidManaged;
    }

    PasswordVerifyResult::Invalid
}

/// Generates a random one-time session password using OS CSPRNG.
/// When `numeric_only` is true, draws digits `0-9`; otherwise uses the
/// unambiguous 56-character hospital alphabet (omitting `I`, `O`, `l`, `0`, `1`).
pub fn generate_temp_password_with_options(len: usize, numeric_only: bool) -> String {
    use rand::Rng;
    const ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
    const DIGITS: &[u8] = b"0123456789";
    let charset = if numeric_only { DIGITS } else { ALPHABET };
    let target_len = len.clamp(6, 16);
    let mut rng = rand::thread_rng();
    let mut out = String::with_capacity(target_len);
    for _ in 0..target_len {
        let idx = rng.gen_range(0..charset.len());
        out.push(charset[idx] as char);
    }
    out
}

/// Generates a random one-time session password using OS CSPRNG and the
/// unambiguous 56-character hospital alphabet (omitting `I`, `O`, `l`, `0`, `1`).
pub fn generate_temp_password(len: usize) -> String {
    generate_temp_password_with_options(len, false)
}

/// Verifies a session password against one-time temp password, custom permanent
/// password, or hospital derived password according to `PasswordMode`, while
/// strictly enforcing `vip_locked`.
pub fn verify_session_password_with_temp(
    device_code: &str,
    provided_password: &str,
    temp_password: Option<&str>,
    policy: &PasswordPolicy,
    mode: PasswordMode,
) -> PasswordVerifyResult {
    if policy.vip_locked {
        return PasswordVerifyResult::BlockedByVipLock;
    }

    if matches!(mode, PasswordMode::OneTime | PasswordMode::Both)
        && let Some(temp) = temp_password.filter(|s| !s.is_empty())
        && provided_password.as_bytes().ct_eq(temp.as_bytes()).into()
    {
        return PasswordVerifyResult::ValidOneTime;
    }

    if matches!(mode, PasswordMode::Permanent | PasswordMode::Both) {
        return verify_session_password(device_code, provided_password, policy);
    }

    PasswordVerifyResult::Invalid
}

pub fn load_host_settings(config_dir: &Path) -> HostSettings {
    let settings_path = config_dir.join("bvdkkh_settings.json");
    let settings_meta = std::fs::metadata(&settings_path).ok();
    let mut settings = std::fs::read_to_string(&settings_path)
        .ok()
        .and_then(|raw| serde_json::from_str::<HostSettings>(&raw).ok())
        .unwrap_or_default();
    if !settings.proxy_password.is_empty() {
        settings.proxy_password =
            crate::win_acl::unprotect_secret_dpapi(&settings.proxy_password).unwrap_or_default();
    }

    // Sync installer-written workspace_config.json when bvdkkh_settings.json is absent or older.
    let ws_cfg_path = config_dir.join("workspace_config.json");
    if let (Ok(ws_raw), Ok(ws_meta)) = (
        std::fs::read_to_string(&ws_cfg_path),
        std::fs::metadata(&ws_cfg_path),
    ) {
        let should_sync = match (
            settings_meta.and_then(|m| m.modified().ok()),
            ws_meta.modified().ok(),
        ) {
            (None, _) => true,
            (Some(s_mtime), Some(w_mtime)) => w_mtime > s_mtime,
            (Some(_), None) => false,
        };
        if should_sync && let Ok(val) = serde_json::from_str::<serde_json::Value>(&ws_raw) {
            if let Some(api) = val.get("internal_api").and_then(|v| v.as_str()) {
                let trimmed = api.trim().trim_end_matches('/');
                if trimmed.starts_with("https://") {
                    settings.api_internal = trimmed.to_string();
                }
            }
            if let Some(relay_host) = val.get("relay_host").and_then(|v| v.as_str()) {
                let trimmed = relay_host.trim();
                if !trimmed.is_empty() {
                    settings.relay_host = trimmed.to_string();
                }
            }
        }
    }

    settings
}

pub fn save_host_settings(config_dir: &Path, settings: &HostSettings) -> Result<(), AgentError> {
    std::fs::create_dir_all(config_dir)?;
    let mut persisted = settings.clone();
    if !persisted.proxy_password.is_empty() {
        persisted.proxy_password = crate::win_acl::protect_secret_dpapi(&persisted.proxy_password)
            .map_err(|e| AgentError::InvalidInput(format!("DPAPI protect failed: {e}")))?;
    }
    let path = config_dir.join("bvdkkh_settings.json");
    std::fs::write(&path, serde_json::to_string_pretty(&persisted)?)?;
    let _ = crate::win_acl::harden_file_acl(&path, true);
    Ok(())
}

/// Merges a partial JSON object patch into an existing `HostSettings` without
/// resetting untouched fields, supporting legacy/sidebar key aliases and clamping bounds.
pub fn merge_host_settings_patch(
    base: &HostSettings,
    patch: &serde_json::Value,
) -> Result<HostSettings, String> {
    let patch_obj = patch
        .as_object()
        .ok_or_else(|| "settings patch must be a json object".to_string())?;
    let mut base_val = serde_json::to_value(base).map_err(|e| e.to_string())?;
    let base_map = base_val
        .as_object_mut()
        .ok_or_else(|| "failed to serialize base settings".to_string())?;

    for (raw_key, val) in patch_obj {
        let canonical = match raw_key.as_str() {
            "allow_input" => "allow_keyboard",
            "clipboard_enabled" => "allow_clipboard",
            "auto_record_session" => "auto_record_incoming",
            "direct_ip" => "allow_direct_lan",
            "autostart" => "start_on_boot",
            "api_origin" => "api_internal",
            other => other,
        };
        base_map.insert(canonical.to_string(), val.clone());
    }

    let mut merged: HostSettings =
        serde_json::from_value(base_val).map_err(|e| format!("invalid settings patch: {e}"))?;
    merged.temp_password_len = merged.temp_password_len.clamp(6, 16);
    merged.auto_disconnect_minutes = merged.auto_disconnect_minutes.clamp(1, 1440);
    if merged.direct_access_port == 0 {
        merged.direct_access_port = default_direct_access_port();
    }
    merged.permission_profile = match merged
        .permission_profile
        .trim()
        .to_ascii_lowercase()
        .as_str()
    {
        "full" => "full".to_string(),
        "view" | "view_only" => "view".to_string(),
        _ => "custom".to_string(),
    };
    Ok(merged)
}

/// Deduplicates ghost device entries sharing the same MachineGuid, keeping the
/// entry with the highest protocol_version or most recent last_seen timestamp.
pub fn dedup_ghost_machine_guids(
    records: Vec<(String, String, u64)>, // (device_code, machine_guid, last_seen_unix)
) -> Vec<(String, String, u64)> {
    let mut by_guid: std::collections::HashMap<String, (String, String, u64)> =
        std::collections::HashMap::new();
    let mut seen_codes = HashSet::new();

    for rec in records {
        if rec.1.trim().is_empty() {
            if seen_codes.insert(rec.0.clone()) {
                by_guid.insert(format!("no-guid:{}", rec.0), rec);
            }
            continue;
        }
        let guid_key = rec.1.to_ascii_lowercase();
        match by_guid.get(&guid_key) {
            Some(existing) if existing.2 >= rec.2 => {}
            _ => {
                by_guid.insert(guid_key, rec);
            }
        }
    }

    by_guid.into_values().collect()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct StoredIdentity {
    device_code: String,
    #[serde(default)]
    machine_guid: String,
}

pub fn load_password_policy(config_dir: &Path) -> PasswordPolicy {
    let path = config_dir.join("bvdkkh_policy.json");
    std::fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<PasswordPolicy>(&raw).ok())
        .unwrap_or_default()
}

pub fn save_password_policy(config_dir: &Path, policy: &PasswordPolicy) -> Result<(), AgentError> {
    std::fs::create_dir_all(config_dir)?;
    let path = config_dir.join("bvdkkh_policy.json");
    std::fs::write(path, serde_json::to_string_pretty(policy)?)?;
    Ok(())
}

/// Loads or creates a clean-room `bvdkkh_identity.json` without legacy `enc_id`.
/// When `portable` is true and `config_dir` does not yet contain an identity,
/// attempts a read-only peek at `C:\ProgramData\BVDKKH-Remote\bvdkkh_identity.json`
/// (or `system_data_dir`) so portable runs reuse the workstation's 9-digit code
/// without requiring Administrator write access.
pub fn resolve_portable_or_installed_identity(
    config_dir: &Path,
    system_data_dir: Option<&Path>,
    portable: bool,
    preferred_code: Option<&str>,
    machine_guid: &str,
) -> Result<DeviceIdentity, AgentError> {
    let mut effective_pref = preferred_code
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned);

    if effective_pref.is_none()
        && portable
        && !config_dir.join("bvdkkh_identity.json").exists()
        && let Some(sys_dir) = system_data_dir
    {
        let sys_id = sys_dir.join("bvdkkh_identity.json");
        if let Ok(raw) = std::fs::read_to_string(&sys_id)
            && let Ok(parsed) = serde_json::from_str::<StoredIdentity>(&raw)
            && !parsed.device_code.trim().is_empty()
        {
            effective_pref = Some(parsed.device_code);
        }
    }

    load_or_create_identity(config_dir, effective_pref.as_deref(), machine_guid)
}

/// Loads or creates a clean-room `bvdkkh_identity.json` without legacy `enc_id`.
pub fn load_or_create_identity(
    config_dir: &Path,
    preferred_code: Option<&str>,
    machine_guid: &str,
) -> Result<DeviceIdentity, AgentError> {
    std::fs::create_dir_all(config_dir)?;
    let path = config_dir.join("bvdkkh_identity.json");

    let code = if let Some(pref) = preferred_code.filter(|s| !s.trim().is_empty()) {
        pref.trim().to_string()
    } else if path.exists() {
        let raw = std::fs::read_to_string(&path)?;
        let parsed: StoredIdentity = serde_json::from_str(&raw)?;
        parsed.device_code
    } else {
        generate_9_digit_code(machine_guid)
    };

    let stored = StoredIdentity {
        device_code: code.clone(),
        machine_guid: machine_guid.to_string(),
    };
    std::fs::write(&path, serde_json::to_string_pretty(&stored)?)?;

    Ok(DeviceIdentity {
        device_code: code,
        machine_guid: machine_guid.to_string(),
        hostname: hostname_fallback(),
        os_version: std::env::consts::OS.to_string(),
        protocol_version: "v2-cleanroom".to_string(),
    })
}

fn generate_9_digit_code(seed: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(seed.as_bytes());
    hasher.update(
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
            .to_le_bytes(),
    );
    let digest = hasher.finalize();
    let num = u32::from_le_bytes([digest[0], digest[1], digest[2], digest[3]]);
    let code = 100_000_000 + (num % 900_000_000);
    code.to_string()
}

fn hostname_fallback() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "bvdkkh-workstation".to_string())
}

#[cfg(windows)]
pub fn read_windows_machine_guid() -> String {
    use windows::Win32::System::Registry::{
        HKEY, HKEY_LOCAL_MACHINE, KEY_READ, REG_SZ, RegCloseKey, RegOpenKeyExW, RegQueryValueExW,
    };
    use windows::core::w;

    unsafe {
        let mut hkey = HKEY::default();
        if RegOpenKeyExW(
            HKEY_LOCAL_MACHINE,
            w!("SOFTWARE\\Microsoft\\Cryptography"),
            0,
            KEY_READ,
            &mut hkey,
        )
        .is_err()
        {
            return String::new();
        }
        let mut buf = [0u16; 128];
        let mut len = (buf.len() * 2) as u32;
        let mut kind = REG_SZ;
        let status = RegQueryValueExW(
            hkey,
            w!("MachineGuid"),
            None,
            Some(&mut kind),
            Some(buf.as_mut_ptr() as *mut u8),
            Some(&mut len),
        );
        let _ = RegCloseKey(hkey);
        if status.is_err() || len < 2 {
            return String::new();
        }
        let wchar_len = (len as usize / 2).saturating_sub(1);
        String::from_utf16_lossy(&buf[..wchar_len])
    }
}

#[cfg(not(windows))]
pub fn read_windows_machine_guid() -> String {
    String::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn host_settings_deserializes_legacy_minimal_json() {
        let raw = r#"{"api_internal":"http://172.16.3.28:21114","allow_keyboard":false}"#;
        let parsed: HostSettings = serde_json::from_str(raw).expect("parse minimal HostSettings");
        assert_eq!(parsed.api_internal, "http://172.16.3.28:21114");
        assert!(!parsed.allow_keyboard);
        assert!(parsed.allow_clipboard);
        assert_eq!(parsed.permission_profile, "custom");
        assert_eq!(parsed.direct_access_port, 21129);
        assert!(parsed.use_websocket);
    }

    #[test]
    fn merge_host_settings_patch_preserves_untouched_fields_and_clamps() {
        let base = HostSettings {
            api_internal: "http://10.0.0.5:21114".into(),
            allow_clipboard: false,
            ..Default::default()
        };
        let patch = serde_json::json!({
            "allow_input": false,
            "temp_password_len": 2,
            "auto_disconnect_minutes": 99999,
            "permission_profile": "FULL"
        });
        let merged = merge_host_settings_patch(&base, &patch).expect("merge patch");
        assert_eq!(merged.api_internal, "http://10.0.0.5:21114");
        assert!(!merged.allow_clipboard);
        assert!(!merged.allow_keyboard);
        assert_eq!(merged.temp_password_len, 6);
        assert_eq!(merged.auto_disconnect_minutes, 1440);
        assert_eq!(merged.permission_profile, "full");
    }

    #[test]
    fn generate_temp_password_numeric_only_produces_digits() {
        let pw = generate_temp_password_with_options(8, true);
        assert_eq!(pw.len(), 8);
        assert!(pw.chars().all(|c| c.is_ascii_digit()));
    }

    #[test]
    fn managed_password_verifies_and_respects_vip_lock() {
        let pw = workspace_crypto::derive_machine_password("190313878", "GUID-1", &[0x55u8; 32]);
        let mut policy = PasswordPolicy {
            vip_locked: false,
            custom_password_sha256: None,
            managed_password_hash: Some(hash_password_sha256(&pw)),
        };
        assert_eq!(
            verify_session_password("190313878", &pw, &policy),
            PasswordVerifyResult::ValidManaged
        );
        assert_eq!(
            verify_session_password("190313878", "WrongPass999", &policy),
            PasswordVerifyResult::Invalid
        );
        assert_eq!(
            verify_session_password_with_temp("190313878", &pw, None, &policy, PasswordMode::Both),
            PasswordVerifyResult::ValidManaged
        );
        policy.vip_locked = true;
        assert_eq!(
            verify_session_password("190313878", &pw, &policy),
            PasswordVerifyResult::BlockedByVipLock
        );
    }

    #[test]
    fn load_host_settings_syncs_newer_workspace_config_and_rejects_http() {
        let nonce = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("bvdkkh_ws_cfg_{nonce}"));
        std::fs::create_dir_all(&dir).unwrap();

        let settings_path = dir.join("bvdkkh_settings.json");
        std::fs::write(
            &settings_path,
            r#"{"api_internal":"https://10.0.2.251:8443","relay_host":"10.0.2.251","allow_keyboard":false}"#,
        )
        .unwrap();
        // Ensure workspace_config.json has a strictly newer mtime.
        std::thread::sleep(std::time::Duration::from_millis(25));
        let ws_cfg_path = dir.join("workspace_config.json");
        std::fs::write(
            &ws_cfg_path,
            r#"{"internal_api":"https://10.0.2.209","relay_host":"10.0.2.209"}"#,
        )
        .unwrap();

        let loaded = load_host_settings(&dir);
        assert_eq!(loaded.api_internal, "https://10.0.2.209");
        assert_eq!(loaded.relay_host, "10.0.2.209");
        assert!(!loaded.allow_keyboard);

        // Cleartext HTTP in workspace_config.json must be ignored (fail-closed).
        std::fs::write(
            &ws_cfg_path,
            r#"{"internal_api":"http://10.0.2.209","relay_host":"10.0.2.210"}"#,
        )
        .unwrap();
        let loaded_http = load_host_settings(&dir);
        assert_eq!(loaded_http.api_internal, "https://10.0.2.251:8443");
        assert_eq!(loaded_http.relay_host, "10.0.2.210");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
