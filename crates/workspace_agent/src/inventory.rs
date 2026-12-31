//! Full Windows 10/11 hardware & network inventory collection (PowerShell 5.1+ / WMI)
//! with virtual/ghost GPU & placeholder serial filtering, logical disks, active
//! username, network adapters (MAC/IP/Gateway/DNS/DHCP/Subnet), Bearer auth, and
//! SHA-256 delta sync.

use crate::AgentError;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{RwLock, mpsc};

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

/// Complete workstation telemetry payload matching `workspace_server` `/api/sysinfo`
/// and WebAdmin `DeviceModel` / `DeviceDetailDialog` (all 17 hardware & network sections).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct FullDeviceTelemetry {
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub os: String,
    #[serde(default)]
    pub cpu: String,
    #[serde(default)]
    pub memory: String,
    #[serde(default)]
    pub ip_address: String,
    #[serde(default)]
    pub hardware_info: serde_json::Value,
    #[serde(default)]
    pub network_info: serde_json::Value,
}

fn is_virtual_gpu_name(name: &str) -> bool {
    let low = name.to_ascii_lowercase();
    low.trim().is_empty() || VIRTUAL_GPU_MARKERS.iter().any(|m| low.contains(m))
}

/// Filters out virtual/basic display adapters that pollute hospital GPU inventory.
pub fn filter_physical_gpus(gpus: Vec<GpuInfo>) -> Vec<GpuInfo> {
    gpus.into_iter()
        .filter(|g| !is_virtual_gpu_name(&g.name))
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

/// Computes SHA-256 of the normalized telemetry payload and reports whether it changed.
pub fn should_sync_telemetry(
    prev_hash: Option<&str>,
    current: &FullDeviceTelemetry,
) -> Result<(bool, String), AgentError> {
    let serialized = serde_json::to_vec(current)?;
    let mut hasher = Sha256::new();
    hasher.update(&serialized);
    let hash = format!("{:x}", hasher.finalize());
    let changed = prev_hash != Some(hash.as_str());
    Ok((changed, hash))
}

fn clean_username(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let user = trimmed
        .rsplit_once('\\')
        .map(|(_, u)| u)
        .unwrap_or(trimmed)
        .trim();
    let lower = user.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "" | "system" | "local service" | "network service" | "defaultaccount"
    ) {
        String::new()
    } else {
        user.to_string()
    }
}

fn select_primary_ip_from_networks(networks: &serde_json::Value) -> String {
    let Some(arr) = networks.as_array() else {
        return String::new();
    };
    for iface in arr {
        if let Some(ips) = iface.get("ips").and_then(|v| v.as_array()) {
            for ip in ips {
                let Some(s) = ip.as_str().map(str::trim) else {
                    continue;
                };
                if !s.is_empty()
                    && !s.contains(':')
                    && !s.starts_with("127.")
                    && !s.starts_with("169.254.")
                {
                    return s.to_string();
                }
            }
        }
    }
    String::new()
}

/// Parses the full 17-section PowerShell telemetry JSON into `FullDeviceTelemetry`,
/// sanitizing placeholder serials and filtering virtual/ghost display adapters.
pub fn parse_full_device_telemetry_json(raw_json: &str) -> Result<FullDeviceTelemetry, AgentError> {
    let mut val: serde_json::Value = serde_json::from_str(raw_json.trim())?;
    let mut hw = val
        .get("hardware_info")
        .cloned()
        .filter(|v| v.is_object())
        .unwrap_or_else(|| val.clone());

    if let Some(hw_obj) = hw.as_object_mut() {
        hw_obj.remove("networks");
        hw_obj.remove("network_info");
        hw_obj.remove("hostname");
        hw_obj.remove("username");
        hw_obj.remove("os");
        hw_obj.remove("cpu");
        hw_obj.remove("memory");
        hw_obj.remove("ip_address");

        if let Some(mb) = hw_obj
            .get_mut("motherboard")
            .and_then(|v| v.as_object_mut())
            && let Some(sn) = mb.get("SerialNumber").and_then(|v| v.as_str())
        {
            mb.insert(
                "SerialNumber".into(),
                serde_json::Value::String(sanitize_hardware_serial(sn)),
            );
        }
        if let Some(bios) = hw_obj.get_mut("bios").and_then(|v| v.as_object_mut())
            && let Some(sn) = bios.get("SerialNumber").and_then(|v| v.as_str())
        {
            bios.insert(
                "SerialNumber".into(),
                serde_json::Value::String(sanitize_hardware_serial(sn)),
            );
        }
        if let Some(gpus_val) = hw_obj.get("gpus") {
            let normalized = normalize_array(gpus_val)
                .into_iter()
                .filter(|g| {
                    let name = g
                        .get("Name")
                        .or_else(|| g.get("name"))
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    !is_virtual_gpu_name(name)
                })
                .collect::<Vec<_>>();
            hw_obj.insert("gpus".into(), serde_json::Value::Array(normalized));
        }
        for key in [
            "ram_modules",
            "storage_drives",
            "disks",
            "monitors",
            "printers",
            "usb_devices",
            "sound_devices",
            "com_ports",
            "battery",
            "antivirus",
            "peripherals",
        ] {
            if let Some(existing) = hw_obj.get(key) {
                let norm = normalize_array(existing);
                hw_obj.insert(key.into(), serde_json::Value::Array(norm));
            }
        }
        if let Some(drives) = hw_obj
            .get_mut("storage_drives")
            .and_then(|v| v.as_array_mut())
        {
            for d in drives {
                if let Some(obj) = d.as_object_mut()
                    && let Some(sn) = obj.get("SerialNumber").and_then(|v| v.as_str())
                {
                    obj.insert(
                        "SerialNumber".into(),
                        serde_json::Value::String(sanitize_hardware_serial(sn)),
                    );
                }
            }
        }
    }

    let raw_networks = val
        .get("network_info")
        .or_else(|| val.get("networks"))
        .cloned()
        .unwrap_or(serde_json::Value::Array(Vec::new()));
    let network_info = serde_json::Value::Array(normalize_array(&raw_networks));

    let hostname = val
        .get("hostname")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| {
            std::env::var("COMPUTERNAME")
                .or_else(|_| std::env::var("HOSTNAME"))
                .ok()
        })
        .unwrap_or_default();

    let username = val
        .get("username")
        .and_then(|v| v.as_str())
        .map(clean_username)
        .unwrap_or_default();

    let os = val
        .get("os")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| {
            let cap = hw
                .get("os_detail")
                .and_then(|o| o.get("Caption"))
                .and_then(|v| v.as_str())
                .map(str::trim)
                .unwrap_or("");
            (!cap.is_empty()).then(|| cap.to_string())
        })
        .unwrap_or_else(|| std::env::consts::OS.to_string());

    let cpu = val
        .get("cpu")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| {
            let name = hw
                .get("cpu_details")
                .and_then(|c| c.get("Name"))
                .and_then(|v| v.as_str())
                .map(str::trim)
                .unwrap_or("");
            (!name.is_empty()).then(|| name.to_string())
        })
        .unwrap_or_default();

    let memory = val
        .get("memory")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .unwrap_or_default();

    let ip_address = val
        .get("ip_address")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .unwrap_or_else(|| select_primary_ip_from_networks(&network_info));

    let _ = val.take();
    Ok(FullDeviceTelemetry {
        hostname,
        username,
        os,
        cpu,
        memory,
        ip_address,
        hardware_info: hw,
        network_info,
    })
}

/// Collects the complete 17-section Windows 10/11 hardware & network telemetry
/// payload matching WebAdmin `DeviceModel` / `DeviceDetailDialog` (uses absolute
/// `System32\WindowsPowerShell\v1.0\powershell.exe` and `nvidia-smi.exe` paths).
#[cfg(windows)]
pub fn collect_full_device_telemetry() -> Result<FullDeviceTelemetry, AgentError> {
    const PS_SCRIPT: &str = r#"
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

function Get-WmiCompat([string]$className, [string]$namespace = 'root\cimv2') {
    if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
        Get-CimInstance -ClassName $className -Namespace $namespace -ErrorAction SilentlyContinue
    } else {
        Get-WmiObject -Class $className -Namespace $namespace -ErrorAction SilentlyContinue
    }
}

function Decode-Ascii([object]$bytes) {
    if (-not $bytes) { return '' }
    ($bytes | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join ''
}

function Format-WmiDate($val) {
    if (-not $val) { return '' }
    try {
        $dt = if ($val -is [datetime]) { $val } else { [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$val) }
        return $dt.ToString('yyyy-MM-dd HH:mm:ss')
    } catch {
        return [string]$val
    }
}

# 1. Mainboard
$mbRaw = Get-WmiCompat 'Win32_BaseBoard' | Select-Object -First 1
$motherboard = [pscustomobject]@{
    Manufacturer = [string]$mbRaw.Manufacturer
    Product = [string]$mbRaw.Product
    SerialNumber = [string]$mbRaw.SerialNumber
    Version = [string]$mbRaw.Version
    AssetTag = [string]$mbRaw.AssetTag
}

# 2. BIOS
$biosRaw = Get-WmiCompat 'Win32_BIOS' | Select-Object -First 1
$biosVer = [string]$biosRaw.SMBIOSBIOSVersion
if (-not $biosVer) { $biosVer = [string]$biosRaw.Version }
$bios = [pscustomobject]@{
    Manufacturer = [string]$biosRaw.Manufacturer
    Version = $biosVer
    SerialNumber = [string]$biosRaw.SerialNumber
    ReleaseDate = Format-WmiDate $biosRaw.ReleaseDate
}

# 3. System & Chassis
$csRaw = Get-WmiCompat 'Win32_ComputerSystem' | Select-Object -First 1
$cspRaw = Get-WmiCompat 'Win32_ComputerSystemProduct' | Select-Object -First 1
$chassisRaw = Get-WmiCompat 'Win32_SystemEnclosure' | Select-Object -First 1
$chassisMap = @{
    1='Other'; 2='Unknown'; 3='Desktop'; 4='Low Profile Desktop';
    5='Pizza Box'; 6='Mini Tower'; 7='Tower'; 8='Portable';
    9='Laptop'; 10='Notebook / Laptop'; 11='Hand Held'; 12='Docking Station';
    13='All-in-One'; 14='Sub Notebook'; 15='Space-Saving'; 16='Lunch Box';
    17='Main System Chassis'; 18='Expansion Chassis'; 19='SubChassis';
    20='Bus Expansion Chassis'; 21='Peripheral Chassis'; 22='Storage Chassis';
    23='Rack Mount Chassis'; 24='Sealed-Case PC'
}
$chassisTypeName = 'Desktop / PC'
if ($chassisRaw -and $chassisRaw.ChassisTypes) {
    $firstType = [int]($chassisRaw.ChassisTypes[0])
    if ($chassisMap.ContainsKey($firstType)) {
        $chassisTypeName = $chassisMap[$firstType]
    }
}
$system = [pscustomobject]@{
    Manufacturer = [string]$csRaw.Manufacturer
    Model = [string]$csRaw.Model
    SystemType = [string]$csRaw.SystemType
    UUID = [string]$cspRaw.UUID
    Domain = [string]$csRaw.Domain
    PartOfDomain = [bool]$csRaw.PartOfDomain
    ChassisType = $chassisTypeName
    AssetTag = ([string]$chassisRaw.SMBIOSAssetTag).Trim()
}

$activeUser = ([string]$csRaw.UserName).Trim()
if (-not $activeUser) {
    $exp = @(Get-WmiCompat 'Win32_Process' | Where-Object { $_.Name -eq 'explorer.exe' }) | Select-Object -First 1
    if ($exp -and $exp.PSObject.Methods['GetOwner']) {
        $owner = $exp.GetOwner()
        if ($owner -and $owner.User) { $activeUser = [string]$owner.User }
    }
}

$ramLabel = ''
if ($csRaw -and $csRaw.TotalPhysicalMemory) {
    $ramGb = [math]::Round([double]$csRaw.TotalPhysicalMemory / 1073741824.0, 0)
    $ramLabel = '{0} GB' -f $ramGb
}

# 4. OS Details
$osRaw = Get-WmiCompat 'Win32_OperatingSystem' | Select-Object -First 1
$uptimeStr = ''
try {
    $bootDate = if ($osRaw.LastBootUpTime -is [datetime]) { $osRaw.LastBootUpTime } else { [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$osRaw.LastBootUpTime) }
    $diff = (Get-Date) - $bootDate
    $uptimeStr = '{0} ngày, {1} giờ {2} phút' -f $diff.Days, $diff.Hours, $diff.Minutes
} catch {}
$osDetails = [pscustomobject]@{
    Caption = [string]$osRaw.Caption
    Version = [string]$osRaw.Version
    BuildNumber = [string]$osRaw.BuildNumber
    OSArchitecture = [string]$osRaw.OSArchitecture
    InstallDate = Format-WmiDate $osRaw.InstallDate
    LastBootUpTime = Format-WmiDate $osRaw.LastBootUpTime
    Uptime = $uptimeStr
    WindowsSerial = [string]$osRaw.SerialNumber
}

# 5. CPU Details
$cpuRaw = Get-WmiCompat 'Win32_Processor' | Select-Object -First 1
$cpuDetails = [pscustomobject]@{
    Name = ([string]$cpuRaw.Name).Trim()
    Manufacturer = [string]$cpuRaw.Manufacturer
    ProcessorId = [string]$cpuRaw.ProcessorId
    SerialNumber = ([string]$cpuRaw.SerialNumber).Trim()
    PartNumber = ([string]$cpuRaw.PartNumber).Trim()
    AssetTag = ([string]$cpuRaw.AssetTag).Trim()
    Cores = [int]$cpuRaw.NumberOfCores
    Threads = [int]$cpuRaw.NumberOfLogicalProcessors
    MaxClockSpeed = [int]$cpuRaw.MaxClockSpeed
    Socket = [string]$cpuRaw.SocketDesignation
}

# 6. RAM Modules
$ramModules = @(Get-WmiCompat 'Win32_PhysicalMemory' | ForEach-Object {
    $cap = 0
    if ($_.Capacity) { $cap = [math]::Round([double]$_.Capacity / 1GB, 2) }
    [pscustomobject]@{
        BankLabel = [string]$_.BankLabel
        DeviceLocator = [string]$_.DeviceLocator
        CapacityGB = $cap
        Speed = [int]$_.Speed
        Manufacturer = [string]$_.Manufacturer
        PartNumber = ([string]$_.PartNumber).Trim()
        SerialNumber = ([string]$_.SerialNumber).Trim()
    }
})

# 7. Physical Disks (SSD / HDD)
$physicalMedia = @(Get-WmiCompat 'Win32_PhysicalMedia')
$storageMedia = @(Get-WmiCompat 'MSFT_PhysicalDisk' 'root\Microsoft\Windows\Storage')
$physDisks = @(Get-WmiCompat 'Win32_DiskDrive' | ForEach-Object {
    $size = 0
    if ($_.Size) { $size = [math]::Round([double]$_.Size / 1GB, 2) }
    $mType = [string]$_.MediaType
    $model = [string]$_.Model
    $bus = [string]$_.InterfaceType
    $serial = ([string]$_.SerialNumber).Trim()
    if (-not $serial) {
        $diskId = [string]$_.DeviceID
        $media = @($physicalMedia | Where-Object { $_.Tag -eq $diskId })
        if ($media.Count -eq 1) { $serial = ([string]$media[0].SerialNumber).Trim() }
    }
    $storageMatch = @($storageMedia | Where-Object {
        $serial -and ([string]$_.SerialNumber).Trim() -eq $serial
    })
    if ($storageMatch.Count -eq 1) {
        if ($storageMatch[0].MediaType -eq 3) { $mType = 'HDD' }
        if ($storageMatch[0].MediaType -eq 4) { $mType = 'SSD' }
    }
    if ($model -match '(?i)(nvme|ssd|solid state)') {
        $mType = 'SSD'
    }
    [pscustomobject]@{
        Model = $model
        SerialNumber = $serial
        SizeGB = $size
        InterfaceType = $bus
        MediaType = $mType
        Partitions = [int]$_.Partitions
        Status = [string]$_.Status
    }
})

# 7b. Logical Disks (C:, D:, ...)
$logicalDisks = @(Get-WmiCompat 'Win32_LogicalDisk' | Where-Object { $_.DriveType -eq 3 -and $_.Size -gt 0 } | ForEach-Object {
    $totalGb = [math]::Round([double]$_.Size / 1GB, 2)
    $availGb = [math]::Round([double]$_.FreeSpace / 1GB, 2)
    $label = ([string]$_.VolumeName).Trim()
    $name = if ($label) { "$($_.DeviceID) ($label)" } else { [string]$_.DeviceID }
    [pscustomobject]@{
        name = $name
        mount_point = [string]$_.DeviceID
        total_gb = $totalGb
        available_gb = $availGb
    }
})

# 8. Monitors
$pnpMons = @(Get-WmiCompat 'Win32_PnPEntity' | Where-Object { $_.PNPClass -eq 'Monitor' -and $_.Present -ne $false })
$wmiMons = @(Get-WmiCompat 'WmiMonitorID' 'root\wmi')
$monitors = @(
    if ($wmiMons.Count -gt 0) {
        $idx = 0
        foreach ($wm in $wmiMons) {
            $mfg = Decode-Ascii $wm.ManufacturerName
            $name = Decode-Ascii $wm.UserFriendlyName
            $ser = Decode-Ascii $wm.SerialNumberID
            if (-not $name -and $idx -lt $pnpMons.Count) {
                $name = [string]$pnpMons[$idx].Name
            }
            if (-not $name) { $name = $mfg }
            $idx++
            [pscustomobject]@{
                Name = $name
                Manufacturer = $mfg
                SerialNumber = $ser
                Year = [int]$wm.YearOfManufacture
                Week = [int]$wm.WeekOfManufacture
            }
        }
    } else {
        $pnpMons | ForEach-Object {
            [pscustomobject]@{
                Name = [string]$_.Name
                Manufacturer = [string]$_.Manufacturer
                SerialNumber = ([string]$_.PNPDeviceID -split '\\', 3)[-1]
                Year = 0
                Week = 0
            }
        }
    }
)

# 9. GPUs (with absolute nvidia-smi.exe lookup for >4GB VRAM, Serial, UUID, DriverVersion)
$nvidiaInfo = @()
$nvidiaSmi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (-not (Test-Path -LiteralPath $nvidiaSmi)) {
    $nvidiaSmi = Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'
}
if (Test-Path -LiteralPath $nvidiaSmi) {
    $nvProcess = New-Object System.Diagnostics.Process
    try {
        $nvProcess.StartInfo.FileName = $nvidiaSmi
        $nvProcess.StartInfo.Arguments = '--query-gpu=name,serial,uuid,memory.total,driver_version --format=csv,noheader,nounits'
        $nvProcess.StartInfo.UseShellExecute = $false
        $nvProcess.StartInfo.CreateNoWindow = $true
        $nvProcess.StartInfo.RedirectStandardOutput = $true
        if ($nvProcess.Start()) {
            if ($nvProcess.WaitForExit(5000)) {
                $nvOutput = $nvProcess.StandardOutput.ReadToEnd()
                if ($nvProcess.ExitCode -eq 0) {
                    $nvidiaInfo = @($nvOutput -split "`r?`n" | Where-Object { $_.Trim() } |
                        ConvertFrom-Csv -Header Name,SerialNumber,UUID,MemoryTotalMB,DriverVersion)
                }
            } else { $nvProcess.Kill() }
        }
    } catch {} finally { $nvProcess.Dispose() }
}
$gpuControllers = @(Get-WmiCompat 'Win32_VideoController')
$gpus = @($gpuControllers | ForEach-Object {
    $gpuName = [string]$_.Name
    $serial = ''
    $gpuUuid = ''
    $drv = [string]$_.DriverVersion
    $vram = 0
    if ($_.AdapterRAM -and [double]$_.AdapterRAM -gt 0) { $vram = [math]::Round([double]$_.AdapterRAM / 1MB, 0) }
    $vendorMatch = @($nvidiaInfo | Where-Object { $_.Name.Trim() -eq $gpuName.Trim() })
    $controllerMatch = @($gpuControllers | Where-Object { $_.Name -eq $gpuName })
    if ($vendorMatch.Count -eq 1 -and $controllerMatch.Count -eq 1) {
        $vendorSerial = ([string]$vendorMatch[0].SerialNumber).Trim()
        if ($vendorSerial -and $vendorSerial -notmatch '(?i)^(n/a|unknown|not supported|\[.*\]|0+)$') {
            $serial = $vendorSerial
        }
        $vendorUuid = ([string]$vendorMatch[0].UUID).Trim()
        if ($vendorUuid -match '^GPU-') { $gpuUuid = $vendorUuid }
        $nvMem = 0
        if ([double]::TryParse(([string]$vendorMatch[0].MemoryTotalMB).Trim(), [ref]$nvMem) -and $nvMem -gt 0) {
            $vram = [math]::Round($nvMem, 0)
        }
        $nvDrv = ([string]$vendorMatch[0].DriverVersion).Trim()
        if ($nvDrv) { $drv = $nvDrv }
    }
    $res = ''
    if ($_.CurrentHorizontalResolution) {
        $res = ('{0}x{1}@{2}Hz' -f $_.CurrentHorizontalResolution, $_.CurrentVerticalResolution, $_.CurrentRefreshRate)
    }
    [pscustomobject]@{
        Name = $gpuName
        SerialNumber = $serial
        UUID = $gpuUuid
        PNPDeviceID = [string]$_.PNPDeviceID
        DriverVersion = $drv
        AdapterRAM_MB = $vram
        Resolution = $res
    }
})

# 10. Printers
$printers = @(Get-WmiCompat 'Win32_Printer' | ForEach-Object {
    [pscustomobject]@{
        Name = [string]$_.Name
        PortName = [string]$_.PortName
        DriverName = [string]$_.DriverName
        Default = [bool]$_.Default
        Network = [bool]$_.Network
        WorkOffline = [bool]$_.WorkOffline
        Shared = [bool]$_.Shared
    }
})

# 11. USB Devices
$usbHubPattern = '(?i)(root hub|host controller|generic usb hub|composite device)'
$usbDevices = @(
    Get-WmiCompat 'Win32_PnPEntity' | Where-Object {
        ($_.PNPDeviceID -like 'USB\*' -or $_.PNPDeviceID -like 'USBPRINT\*') -and
        ($_.Name -notmatch $usbHubPattern) -and
        ($_.Present -ne $false)
    } | ForEach-Object {
        $idParts = [string]$_.PNPDeviceID -split '\\'
        $ser = if ($idParts.Length -ge 3 -and $idParts[2] -notmatch '&') { $idParts[2] } else { '' }
        [pscustomobject]@{
            Name = [string]$_.Name
            Description = [string]$_.Description
            Class = [string]$_.PNPClass
            Manufacturer = [string]$_.Manufacturer
            DeviceID = [string]$_.DeviceID
            SerialNumber = $ser
            Status = [string]$_.Status
        }
    }
)

# 12. Audio Devices
$soundDevices = @(Get-WmiCompat 'Win32_SoundDevice' | Where-Object { $_.Status -eq 'OK' } | ForEach-Object {
    [pscustomobject]@{
        Name = [string]$_.Name
        Manufacturer = [string]$_.Manufacturer
        Status = [string]$_.Status
    }
})

# 13. COM / Serial Ports
$comPorts = @(Get-WmiCompat 'Win32_SerialPort' | ForEach-Object {
    [pscustomobject]@{
        DeviceID = [string]$_.DeviceID
        Name = [string]$_.Name
        Description = [string]$_.Description
    }
})

# 14. Battery
$battery = @(Get-WmiCompat 'Win32_Battery' | ForEach-Object {
    [pscustomobject]@{
        Name = [string]$_.Name
        EstimatedChargeRemaining = [int]$_.EstimatedChargeRemaining
        BatteryStatus = [int]$_.BatteryStatus
    }
})

# 15. Antivirus Products
$antivirus = @(
    Get-WmiCompat 'AntiVirusProduct' 'root\SecurityCenter2' | ForEach-Object {
        [pscustomobject]@{
            Name = [string]$_.displayName
            Path = [string]$_.pathToSignedProductExe
        }
    }
)

# Backward-compatible peripherals
$peripherals = @(
    $usbDevices | ForEach-Object {
        [pscustomobject]@{
            Name = $_.Name
            Class = if ($_.Class) { $_.Class } else { 'USB' }
            Manufacturer = $_.Manufacturer
            Connection = 'USB'
        }
    }
    $printers | ForEach-Object {
        [pscustomobject]@{
            Name = $_.Name
            Class = 'Printer'
            Manufacturer = $_.DriverName
            Connection = $_.PortName
        }
    }
    $monitors | ForEach-Object {
        [pscustomobject]@{
            Name = $_.Name
            Class = 'Monitor'
            Manufacturer = $_.Manufacturer
            Connection = 'Display'
        }
    }
) | Sort-Object Class, Name

# 16. Networks with Gateway, DNS, DHCP, Subnet
$excludedAdapterPattern = '(?i)(anyconnect|bluetooth|container|docker|fortinet|hamachi|hyper-v|loopback|npcap|openvpn|parallels|qemu|tailscale|tunnel|virtual|virtio|vbox|vethernet|vmware|vpn|wireguard|wsl|xen|zerotier)'
$adapterConfigs = @(Get-WmiCompat 'Win32_NetworkAdapterConfiguration' | Where-Object { $_.IPEnabled -eq $true })
$networks = @(
    [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {
        $_.NetworkInterfaceType -notin @(24, 53) -and
        $_.OperationalStatus -eq 'Up' -and
        (($_.Name + ' ' + $_.Description) -notmatch $excludedAdapterPattern)
    } | ForEach-Object {
        $rawMac = $_.GetPhysicalAddress().GetAddressBytes()
        $mac = if ($rawMac.Length -eq 6) { ($rawMac | ForEach-Object { $_.ToString('X2') }) -join ':' } else { '' }
        $ips = @($_.GetIPProperties().UnicastAddresses | Where-Object {
            $addr = $_.Address.IPAddressToString
            $addr -notmatch '^(127\.|169\.254\.|fe80:)' -and $_.Address.AddressFamily -eq 'InterNetwork'
        } | ForEach-Object { $_.Address.IPAddressToString })
        $cfg = $adapterConfigs | Where-Object { [string]$_.MACAddress -replace '[:-]', '' -eq ($mac -replace '[:-]', '') } | Select-Object -First 1
        $gateway = if ($cfg -and $cfg.DefaultIPGateway) { [string]$cfg.DefaultIPGateway[0] } else { '' }
        $dns = if ($cfg -and $cfg.DNSServerSearchOrder) { @($cfg.DNSServerSearchOrder) } else { @() }
        $dhcp = if ($cfg -and $cfg.DHCPServer) { [string]$cfg.DHCPServer } else { '' }
        $subnet = if ($cfg -and $cfg.IPSubnet) { [string]$cfg.IPSubnet[0] } else { '' }
        [pscustomobject]@{
            name = [string]$_.Name
            description = [string]$_.Description
            mac = $mac
            ips = @($ips)
            gateway = $gateway
            dns = @($dns)
            dhcp = $dhcp
            subnet = $subnet
        }
    } | Where-Object { $_.ips.Count -gt 0 -or ($_.mac -and $_.mac -ne '00:00:00:00:00:00') }
) | Sort-Object name

$hardwareObj = [pscustomobject]@{
    motherboard = $motherboard
    bios = $bios
    system = $system
    os_detail = $osDetails
    cpu_details = $cpuDetails
    ram_modules = @($ramModules)
    storage_drives = @($physDisks)
    disks = @($logicalDisks)
    monitors = @($monitors)
    gpus = @($gpus)
    printers = @($printers)
    usb_devices = @($usbDevices)
    sound_devices = @($soundDevices)
    com_ports = @($comPorts)
    battery = @($battery)
    antivirus = @($antivirus)
    peripherals = @($peripherals)
}

$out = [pscustomobject]@{
    hostname = [string]$csRaw.Name
    username = $activeUser
    os = [string]$osRaw.Caption
    cpu = [string]$cpuDetails.Name
    memory = $ramLabel
    hardware_info = $hardwareObj
    network_info = @($networks)
}
$out | ConvertTo-Json -Compress -Depth 6
"#;

    let ps_exe = crate::win_acl::system32_exe(r"WindowsPowerShell\v1.0\powershell.exe");
    let output = std::process::Command::new(ps_exe)
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-Command",
            PS_SCRIPT,
        ])
        .output()
        .map_err(|e| {
            AgentError::Platform(format!("failed to invoke System32 powershell.exe: {e}"))
        })?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(AgentError::Platform(format!(
            "WMI telemetry script failed ({}): {}",
            output.status,
            stderr.trim()
        )));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let trimmed = stdout.trim();
    if trimmed.is_empty() {
        return Err(AgentError::Platform(
            "WMI telemetry script produced empty output".into(),
        ));
    }
    parse_full_device_telemetry_json(trimmed)
}

#[cfg(not(windows))]
pub fn collect_full_device_telemetry() -> Result<FullDeviceTelemetry, AgentError> {
    Err(AgentError::Platform(
        "Full WMI telemetry collection is only supported on Windows".into(),
    ))
}

/// Legacy minimal WMI collector retained for callers expecting `HardwareInventory`.
pub fn collect_wmi_inventory() -> Result<HardwareInventory, AgentError> {
    let full = collect_full_device_telemetry()?;
    let cpu_name = full.cpu;
    let cpu_cores = full.hardware_info["cpu_details"]["Cores"]
        .as_u64()
        .unwrap_or(0) as u32;
    let ram_total_mb = full.hardware_info["ram_modules"]
        .as_array()
        .map(|mods| {
            mods.iter()
                .map(|m| (m["CapacityGB"].as_f64().unwrap_or(0.0) * 1024.0) as u64)
                .sum()
        })
        .unwrap_or(0);
    let motherboard_model = full.hardware_info["motherboard"]["Product"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let motherboard_serial = full.hardware_info["motherboard"]["SerialNumber"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let bios_serial = full.hardware_info["bios"]["SerialNumber"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let disks = full.hardware_info["storage_drives"]
        .as_array()
        .map(|arr| {
            arr.iter()
                .map(|d| DiskInfo {
                    model: d["Model"].as_str().unwrap_or_default().to_string(),
                    serial: d["SerialNumber"].as_str().unwrap_or_default().to_string(),
                    size_gb: d["SizeGB"].as_f64().unwrap_or(0.0) as u64,
                    media_type: d["MediaType"].as_str().unwrap_or_default().to_string(),
                })
                .collect()
        })
        .unwrap_or_default();
    let gpus = full.hardware_info["gpus"]
        .as_array()
        .map(|arr| {
            arr.iter()
                .map(|g| GpuInfo {
                    name: g["Name"].as_str().unwrap_or_default().to_string(),
                    vram_mb: g["AdapterRAM_MB"].as_u64().unwrap_or(0),
                    driver_version: g["DriverVersion"].as_str().unwrap_or_default().to_string(),
                })
                .collect()
        })
        .unwrap_or_default();
    Ok(HardwareInventory {
        cpu_name,
        cpu_cores,
        ram_total_mb,
        motherboard_model,
        motherboard_serial,
        bios_serial,
        disks,
        gpus,
    })
}

/// Uploads a collected `FullDeviceTelemetry` snapshot to `POST /api/sysinfo` with
/// Machine Principal Bearer authentication when its SHA-256 differs from `last_hash`.
pub async fn upload_telemetry_snapshot_if_changed(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    device_token: Option<&str>,
    telemetry: &FullDeviceTelemetry,
    last_hash: Option<&str>,
) -> Result<Option<String>, AgentError> {
    let (changed, new_hash) = should_sync_telemetry(last_hash, telemetry)?;
    if !changed {
        return Ok(None);
    }

    let payload = serde_json::json!({
        "device_code": device_code,
        "id": device_code,
        "uuid": machine_guid,
        "hostname": telemetry.hostname,
        "username": telemetry.username,
        "os": telemetry.os,
        "cpu": telemetry.cpu,
        "memory": telemetry.memory,
        "version": env!("CARGO_PKG_VERSION"),
        "ip_address": telemetry.ip_address,
        "hardware_info": telemetry.hardware_info,
        "network_info": telemetry.network_info,
    });

    let url = format!("{}/api/sysinfo", api_base.trim_end_matches('/'));
    let mut req = client.post(url).json(&payload);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    req.send().await?.error_for_status()?;

    Ok(Some(new_hash))
}

/// Uploads a legacy `HardwareInventory` snapshot to `POST /api/sysinfo` only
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
    upload_inventory_snapshot_if_changed_with_token(
        client,
        api_base,
        device_code,
        machine_guid,
        None,
        inventory,
        last_hash,
    )
    .await
}

pub async fn upload_inventory_snapshot_if_changed_with_token(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    device_token: Option<&str>,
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
        "device_code": device_code,
        "id": device_code,
        "uuid": machine_guid,
        "hostname": hostname,
        "cpu": inventory.cpu_name,
        "memory": ram_label,
        "os": std::env::consts::OS,
        "version": env!("CARGO_PKG_VERSION"),
        "hardware_info": serde_json::to_value(inventory)?,
    });

    let url = format!("{}/api/sysinfo", api_base.trim_end_matches('/'));
    let mut req = client.post(url).json(&payload);
    if let Some(tok) = device_token.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.bearer_auth(tok);
    }
    req.send().await?.error_for_status()?;

    Ok(Some(new_hash))
}

/// Collects current full telemetry and uploads it to the backend if its SHA-256 changed.
pub async fn upload_inventory_if_changed(
    client: &reqwest::Client,
    api_base: &str,
    device_code: &str,
    machine_guid: &str,
    device_token: Option<&str>,
    last_hash: Option<&str>,
) -> Result<Option<String>, AgentError> {
    let telemetry = tokio::task::spawn_blocking(collect_full_device_telemetry)
        .await
        .map_err(|e| AgentError::Platform(format!("inventory task panicked: {e}")))??;
    upload_telemetry_snapshot_if_changed(
        client,
        api_base,
        device_code,
        machine_guid,
        device_token,
        &telemetry,
        last_hash,
    )
    .await
}

/// Periodically collects and delta-syncs full hardware & network telemetry until shutdown.
/// Retries quickly (60s) on failure and supports on-demand refreshes via `trigger_rx`.
#[allow(clippy::too_many_arguments)]
pub async fn run_inventory_loop(
    client: reqwest::Client,
    api_base: String,
    device_code: String,
    machine_guid: String,
    device_token: Arc<RwLock<String>>,
    interval: Duration,
    mut trigger_rx: mpsc::UnboundedReceiver<()>,
    mut shutdown_rx: tokio::sync::watch::Receiver<bool>,
) {
    let mut last_hash: Option<String> = None;
    let period = interval.max(Duration::from_secs(30));

    loop {
        if *shutdown_rx.borrow() {
            break;
        }
        let token = device_token.read().await.clone();
        let next_wait = match upload_inventory_if_changed(
            &client,
            &api_base,
            &device_code,
            &machine_guid,
            (!token.trim().is_empty()).then_some(token.as_str()),
            last_hash.as_deref(),
        )
        .await
        {
            Ok(Some(new_hash)) => {
                tracing::info!(device_code = %device_code, hash = %new_hash, "Full hardware & network inventory uploaded");
                last_hash = Some(new_hash);
                period
            }
            Ok(None) => {
                tracing::debug!(device_code = %device_code, "Inventory unchanged; skipping upload");
                period
            }
            Err(err) => {
                tracing::warn!(device_code = %device_code, %err, "Inventory sync failed; retrying in 60s");
                Duration::from_secs(60)
            }
        };

        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    break;
                }
            }
            triggered = trigger_rx.recv() => {
                if triggered.is_some() {
                    tracing::info!(device_code = %device_code, "On-demand inventory refresh requested");
                    last_hash = None;
                }
            }
            _ = tokio::time::sleep(next_wait) => {}
        }
    }
}
