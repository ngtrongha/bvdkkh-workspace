//! Zero-outage v1.5.x -> v2.0.0 upgrade orchestration:
//! - Pre-flight `--get-id` + `/api/agent/migrate-lookup` identity preservation
//! - Detached upgrade runner (`CREATE_BREAKAWAY_FROM_JOB`)
//! - `rollback-v1\` backup & 45-second automatic rollback guard

use serde::{Deserialize, Serialize};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

pub const DEFAULT_ROLLBACK_TIMEOUT_SECS: u64 = 45;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct MigrateLookupRequest<'a> {
    machine_guid: &'a str,
    hostname: &'a str,
}

#[derive(Debug, Clone, Deserialize)]
struct MigrateLookupResponse {
    device_code: String,
}

/// Validates that a string is a clean 9-digit hospital device code.
pub fn parse_9_digit_id(raw: &str) -> Option<String> {
    let digits: String = raw.trim().chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.len() == 9 {
        Some(digits)
    } else {
        None
    }
}

fn has_v2_sfx_footer(path: &Path) -> bool {
    let Ok(mut f) = std::fs::File::open(path) else {
        return false;
    };
    let Ok(meta) = f.metadata() else {
        return false;
    };
    if meta.len() < 56 {
        return false;
    }
    if f.seek(SeekFrom::End(-56)).is_err() {
        return false;
    }
    let mut magic = [0u8; 8];
    f.read_exact(&mut magic).is_ok() && magic == *b"BKSFX01\0"
}

/// Pre-flight step 1: invoke legacy `BVDKKH-Remote.exe --get-id` if present.
pub fn probe_legacy_exe_id(legacy_exe: &Path) -> Option<String> {
    if !legacy_exe.exists() || has_v2_sfx_footer(legacy_exe) {
        return None;
    }
    let mut cmd = Command::new(legacy_exe);
    cmd.arg("--get-id")
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    let mut child = cmd.spawn().ok()?;
    let deadline = Instant::now() + Duration::from_secs(3);
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                if !status.success() {
                    return None;
                }
                let mut stdout = String::new();
                if let Some(mut out) = child.stdout.take() {
                    let _ = out.read_to_string(&mut stdout);
                }
                return parse_9_digit_id(&stdout);
            }
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return None;
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(_) => return None,
        }
    }
}

/// Pre-flight step 2: fallback lookup via Go Backend `POST /api/agent/migrate-lookup`.
pub async fn lookup_id_from_backend(
    client: &reqwest::Client,
    api_base: &str,
    machine_guid: &str,
    hostname: &str,
) -> Option<String> {
    if machine_guid.trim().is_empty() && hostname.trim().is_empty() {
        return None;
    }
    let url = format!(
        "{}/api/agent/migrate-lookup",
        api_base.trim_end_matches('/')
    );
    let resp = client
        .post(url)
        .json(&MigrateLookupRequest {
            machine_guid,
            hostname,
        })
        .send()
        .await
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let body: MigrateLookupResponse = resp.json().await.ok()?;
    parse_9_digit_id(&body.device_code)
}

/// Backs up v1 files from `install_dir` into `rollback_dir` before overwriting.
pub fn backup_v1_files(install_dir: &Path, rollback_dir: &Path) -> std::io::Result<usize> {
    std::fs::create_dir_all(rollback_dir)?;
    let mut copied = 0usize;
    if !install_dir.exists() {
        return Ok(0);
    }
    for entry in std::fs::read_dir(install_dir)? {
        let entry = entry?;
        let path = entry.path();
        if path.is_file()
            && let Some(name) = path.file_name()
        {
            std::fs::copy(&path, rollback_dir.join(name))?;
            copied += 1;
        }
    }
    Ok(copied)
}

/// Restores backed-up v1 files from `rollback_dir` back to `install_dir`.
pub fn restore_v1_files(rollback_dir: &Path, install_dir: &Path) -> std::io::Result<usize> {
    if !rollback_dir.exists() {
        return Ok(0);
    }
    std::fs::create_dir_all(install_dir)?;
    let mut restored = 0usize;
    for entry in std::fs::read_dir(rollback_dir)? {
        let entry = entry?;
        let path = entry.path();
        if path.is_file()
            && let Some(name) = path.file_name()
        {
            std::fs::copy(&path, install_dir.join(name))?;
            restored += 1;
        }
    }
    Ok(restored)
}

/// Waits up to `timeout` for `health_check()` to return true; if it never
/// succeeds, restores `rollback_dir` -> `install_dir` and returns `Ok(false)`.
pub fn verify_or_rollback<F>(
    rollback_dir: &Path,
    install_dir: &Path,
    timeout: Duration,
    poll_interval: Duration,
    mut health_check: F,
) -> std::io::Result<bool>
where
    F: FnMut() -> bool,
{
    let start = std::time::Instant::now();
    while start.elapsed() <= timeout {
        if health_check() {
            return Ok(true);
        }
        std::thread::sleep(poll_interval);
    }
    restore_v1_files(rollback_dir, install_dir)?;
    Ok(false)
}

/// Spawns a detached upgrader process outside the current Windows Job Object
/// (`CREATE_BREAKAWAY_FROM_JOB | DETACHED_PROCESS`) so stopping the v1 service
/// cannot kill the upgrader.
pub fn spawn_detached_upgrader(upgrader_exe: &Path, payload_dir: &Path) -> std::io::Result<()> {
    let mut cmd = Command::new(upgrader_exe);
    cmd.arg("--update").arg(payload_dir).arg("--from-job");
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

pub fn default_rollback_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("rollback-v1")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn probe_legacy_exe_id_skips_v2_sfx_footer() {
        let dir = std::env::temp_dir().join(format!("bvdkkh_upg_test_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let exe = dir.join("BVDKKH-Remote.exe");
        let mut f = std::fs::File::create(&exe).unwrap();
        f.write_all(&[0u8; 64]).unwrap();
        f.write_all(b"BKSFX01\0").unwrap();
        f.write_all(&[0u8; 48]).unwrap();
        drop(f);
        assert_eq!(probe_legacy_exe_id(&exe), None);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
