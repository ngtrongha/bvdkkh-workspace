//! Hardware inventory collection (Windows 7 PowerShell 2.0 + WMI compatible)
//! with virtual/ghost GPU & serial filtering and SHA-256 delta sync.

use crate::AgentError;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DiskInfo {
    pub model: String,
    pub serial: String,
    pub size_gb: u64,
    pub media_type: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct GpuInfo {
    pub name: String,
    pub vram_mb: u64,
    pub driver_version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct HardwareInventory {
    pub cpu_name: String,
    pub cpu_cores: u32,
    pub ram_total_mb: u64,
    pub motherboard_model: String,
    pub motherboard_serial: String,
    pub bios_serial: String,
    pub disks: Vec<DiskInfo>,
    pub gpus: Vec<GpuInfo>,
}

/// Filters out virtual/basic display adapters that pollute hospital GPU inventory.
pub fn filter_physical_gpus(gpus: Vec<GpuInfo>) -> Vec<GpuInfo> {
    const VIRTUAL_GPU_MARKERS: &[&str] = &[
        "microsoft basic display",
        "microsoft remote display",
        "citrix",
        "vmware svga",
        "virtualbox",
        "hyper-v",
        "iddcx",
        "rdpudd",
        "mirage driver",
    ];
    gpus.into_iter()
        .filter(|g| {
            let low = g.name.to_ascii_lowercase();
            !low.trim().is_empty() && !VIRTUAL_GPU_MARKERS.iter().any(|m| low.contains(m))
        })
        .collect()
}

/// Sanitizes placeholder BIOS/motherboard serial numbers.
pub fn sanitize_hardware_serial(serial: &str) -> String {
    let trimmed = serial.trim();
    let low = trimmed.to_ascii_lowercase();
    if trimmed.is_empty()
        || low == "to be filled by o.e.m."
        || low == "default string"
        || low == "system serial number"
        || low == "none"
        || low == "0"
    {
        String::new()
    } else {
        trimmed.to_string()
    }
}

/// Parses PowerShell 2.0 / WMI JSON output (normalizing single-object vs array).
pub fn parse_wmi_inventory_json(raw_json: &str) -> Result<HardwareInventory, AgentError> {
    let val: serde_json::Value = serde_json::from_str(raw_json)?;

    let cpu_name = val["cpu_name"]
        .as_str()
        .unwrap_or_default()
        .trim()
        .to_string();
    let cpu_cores = val["cpu_cores"].as_u64().unwrap_or(0) as u32;
    let ram_total_mb = val["ram_total_mb"].as_u64().unwrap_or(0);
    let motherboard_model = val["motherboard_model"]
        .as_str()
        .unwrap_or_default()
        .trim()
        .to_string();
    let motherboard_serial =
        sanitize_hardware_serial(val["motherboard_serial"].as_str().unwrap_or_default());
    let bios_serial = sanitize_hardware_serial(val["bios_serial"].as_str().unwrap_or_default());

    let disks = normalize_array(&val["disks"])
        .into_iter()
        .filter_map(|d| serde_json::from_value::<DiskInfo>(d).ok())
        .map(|mut d| {
            d.serial = sanitize_hardware_serial(&d.serial);
            d
        })
        .collect();

    let raw_gpus = normalize_array(&val["gpus"])
        .into_iter()
        .filter_map(|g| serde_json::from_value::<GpuInfo>(g).ok())
        .collect();

    Ok(HardwareInventory {
        cpu_name,
        cpu_cores,
        ram_total_mb,
        motherboard_model,
        motherboard_serial,
        bios_serial,
        disks,
        gpus: filter_physical_gpus(raw_gpus),
    })
}

fn normalize_array(val: &serde_json::Value) -> Vec<serde_json::Value> {
    match val {
        serde_json::Value::Array(arr) => arr.clone(),
        serde_json::Value::Object(_) => vec![val.clone()],
        _ => Vec::new(),
    }
}

/// Computes SHA-256 of the normalized inventory and reports whether it changed.
pub fn should_sync_inventory(
    prev_hash: Option<&str>,
    current: &HardwareInventory,
) -> Result<(bool, String), AgentError> {
    let serialized = serde_json::to_vec(current)?;
    let mut hasher = Sha256::new();
    hasher.update(&serialized);
    let hash = format!("{:x}", hasher.finalize());
    let changed = prev_hash != Some(hash.as_str());
    Ok((changed, hash))
}

/// Collects hardware inventory via PowerShell 2.0-compatible WMI queries
/// (plus optional `nvidia-smi` VRAM lookup for GPUs > 4GB).
#[cfg(windows)]
pub fn collect_wmi_inventory() -> Result<HardwareInventory, AgentError> {
    // Manual JSON assembly keeps compatibility with Windows 7 PowerShell 2.0 (no ConvertTo-Json).
    const PS_SCRIPT: &str = r#"
$ErrorActionPreference = 'SilentlyContinue'
function Esc([string]$s) {
    if ($null -eq $s) { return '' }
    return ($s.Replace('\','\\').Replace('"','\"').Replace("`r",' ').Replace("`n",' ').Trim())
}
$cpu = @(Get-WmiObject Win32_Processor)[0]
$cpuName = ''
$cpuCores = 0
if ($cpu) {
    $cpuName = Esc([string]$cpu.Name)
    $cpuCores = [int]$cpu.NumberOfCores
}
$cs = Get-WmiObject Win32_ComputerSystem
$ramMb = 0
if ($cs -and $cs.TotalPhysicalMemory) {
    $ramMb = [int64]([double]$cs.TotalPhysicalMemory / 1048576.0)
}
$bb = @(Get-WmiObject Win32_BaseBoard)[0]
$bbModel = ''
$bbSerial = ''
if ($bb) {
    $bbModel = Esc([string]$bb.Product)
    $bbSerial = Esc([string]$bb.SerialNumber)
}
$bios = @(Get-WmiObject Win32_BIOS)[0]
$biosSerial = ''
if ($bios) {
    $biosSerial = Esc([string]$bios.SerialNumber)
}
$diskJson = @()
foreach ($d in @(Get-WmiObject Win32_DiskDrive)) {
    if (-not $d) { continue }
    $sizeGb = 0
    if ($d.Size) { $sizeGb = [int64]([double]$d.Size / 1073741824.0) }
    $mt = 'HDD'
    $modelStr = [string]$d.Model
    if ($modelStr -match 'SSD|NVMe|Solid State') { $mt = 'SSD' }
    $diskJson += ('{"model":"' + (Esc $modelStr) + '","serial":"' + (Esc([string]$d.SerialNumber)) + '","size_gb":' + $sizeGb + ',"media_type":"' + $mt + '"}')
}
$nvMap = @{}
try {
    $nvOut = & nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader,nounits 2>$null
    foreach ($line in @($nvOut)) {
        if ($line) {
            $parts = $line.Split(',')
            if ($parts.Length -ge 3) {
                $nvMap[$parts[0].Trim().ToLower()] = @{ vram = [int64]($parts[1].Trim()); drv = $parts[2].Trim() }
            }
        }
    }
} catch {}
$gpuJson = @()
foreach ($g in @(Get-WmiObject Win32_VideoController)) {
    if (-not $g) { continue }
    $gName = [string]$g.Name
    $vramMb = 0
    if ($g.AdapterRAM -and [double]$g.AdapterRAM -gt 0) { $vramMb = [int64]([double]$g.AdapterRAM / 1048576.0) }
    $drv = [string]$g.DriverVersion
    $nvKey = $gName.Trim().ToLower()
    if ($nvMap.ContainsKey($nvKey)) {
        $vramMb = $nvMap[$nvKey].vram
        if ($nvMap[$nvKey].drv) { $drv = $nvMap[$nvKey].drv }
    }
    $gpuJson += ('{"name":"' + (Esc $gName) + '","vram_mb":' + $vramMb + ',"driver_version":"' + (Esc $drv) + '"}')
}
$out = '{"cpu_name":"' + $cpuName + '","cpu_cores":' + $cpuCores + ',"ram_total_mb":' + $ramMb + ',"motherboard_model":"' + $bbModel + '","motherboard_serial":"' + $bbSerial + '","bios_serial":"' + $biosSerial + '","disks":[' + ($diskJson -join ',') + '],"gpus":[' + ($gpuJson -join ',') + ']}'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output $out
"#;

    let output = std::process::Command::new("powershell.exe")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-Command",
            PS_SCRIPT,
        ])
        .output()
        .map_err(|e| AgentError::Platform(format!("failed to invoke powershell.exe: {e}")))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(AgentError::Platform(format!(
            "WMI inventory script failed ({}): {}",
            output.status,
            stderr.trim()
        )));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let trimmed = stdout.trim();
    if trimmed.is_empty() {
        return Err(AgentError::Platform(
            "WMI inventory script produced empty output".into(),
        ));
    }
    parse_wmi_inventory_json(trimmed)
}

#[cfg(not(windows))]
pub fn collect_wmi_inventory() -> Result<HardwareInventory, AgentError> {
    Err(AgentError::Platform(
        "WMI inventory collection is only supported on Windows".into(),
    ))
}

/// Uploads a collected hardware inventory snapshot to `POST /api/sysinfo` only
/// when its SHA-256 differs from `last_hash`. Returns `Ok(Some(new_hash))` if
/// uploaded, or `Ok(None)` when unchanged.
pub async fn upload_inventory_snapshot_if_changed(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    inventory: &HardwareInventory,
    last_hash: Option<&str>,
) -> Result<Option<String>, AgentError> {
    let (changed, new_hash) = should_sync_inventory(last_hash, inventory)?;
    if !changed {
        return Ok(None);
    }

    let hostname = std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_default();
    let ram_label = if inventory.ram_total_mb >= 1024 {
        format!("{} GB", (inventory.ram_total_mb + 512) / 1024)
    } else {
        format!("{} MB", inventory.ram_total_mb)
    };
    let payload = serde_json::json!({
        "id": device_code,
        "uuid": machine_guid,
        "hostname": hostname,
        "cpu": inventory.cpu_name,
        "memory": ram_label,
        "os": std::env::consts::OS,
        "version": env!("CARGO_PKG_VERSION"),
        "hardware_info": serde_json::to_string(inventory)?,
    });

    let url = format!("{}/api/sysinfo", api_base.trim_end_matches('/'));
    client
        .post(url)
        .json(&payload)
        .send()
        .await?
        .error_for_status()?;

    Ok(Some(new_hash))
}

/// Collects current WMI inventory and uploads it to the backend if its SHA-256 changed.
pub async fn upload_inventory_if_changed(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    last_hash: Option<&str>,
) -> Result<Option<String>, AgentError> {
    let inv = tokio::task::spawn_blocking(collect_wmi_inventory)
        .await
        .map_err(|e| AgentError::Platform(format!("inventory task panicked: {e}")))??;
    upload_inventory_snapshot_if_changed(
        client,
        api_base,
        device_code,
        machine_guid,
        &inv,
        last_hash,
    )
    .await
}

/// Periodically collects and delta-syncs hardware inventory until shutdown.
pub async fn run_inventory_loop(
    client: reqwest::Client,
    api_base: String,
    device_code: String,
    machine_guid: String,
    interval: Duration,
    mut shutdown_rx: tokio::sync::watch::Receiver<bool>,
) {
    let mut last_hash: Option<String> = None;
    let period = interval.max(Duration::from_secs(30));

    loop {
        if *shutdown_rx.borrow() {
            break;
        }
        match upload_inventory_if_changed(
            &client,
            &api_base,
            &device_code,
            &machine_guid,
            last_hash.as_deref(),
        )
        .await
        {
            Ok(Some(new_hash)) => {
                tracing::info!(device_code = %device_code, hash = %new_hash, "Inventory delta uploaded");
                last_hash = Some(new_hash);
            }
            Ok(None) => {
                tracing::debug!(device_code = %device_code, "Inventory unchanged; skipping upload");
            }
            Err(err) => {
                tracing::warn!(device_code = %device_code, %err, "Inventory sync failed");
            }
        }

        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    break;
                }
            }
            _ = tokio::time::sleep(period) => {}
        }
    }
}
