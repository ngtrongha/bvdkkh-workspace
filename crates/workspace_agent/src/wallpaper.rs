//! Hospital wallpaper policy engine: Windows 7 24-bpp BMP generator,
//! native GDI+ hostname + primary IPv4 stamper, GPO lock guard, and
//! active-user `SystemParametersInfoW` applier.

use crate::AgentError;
use crate::deployment::verify_sha256;
use crate::wol::is_virtual_adapter;
use serde::{Deserialize, Serialize};
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::path::{Path, PathBuf};
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WallpaperPolicy {
    pub enabled: bool,
    pub image_url: String,
    pub sha256: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct WallpaperRenderConfig {
    #[serde(default = "default_image_url")]
    pub image_url: String,
    #[serde(default = "default_pos_x")]
    pub pos_x: f64,
    #[serde(default = "default_pos_y")]
    pub pos_y: f64,
    #[serde(default = "default_max_width")]
    pub max_width: f64,
    #[serde(default = "default_font_size")]
    pub font_size: f64,
    #[serde(default = "default_text_color")]
    pub text_color: String,
    #[serde(default)]
    pub file_hash: String,
    #[serde(default)]
    pub updated_at: i64,
}

fn default_image_url() -> String {
    "/api/wallpaper/image".to_string()
}

fn default_pos_x() -> f64 {
    760.0
}

fn default_pos_y() -> f64 {
    101.0
}

fn default_max_width() -> f64 {
    265.0
}

fn default_font_size() -> f64 {
    32.0
}

fn default_text_color() -> String {
    "#296AC4".to_string()
}

impl Default for WallpaperRenderConfig {
    fn default() -> Self {
        Self {
            image_url: default_image_url(),
            pos_x: default_pos_x(),
            pos_y: default_pos_y(),
            max_width: default_max_width(),
            font_size: default_font_size(),
            text_color: default_text_color(),
            file_hash: String::new(),
            updated_at: 0,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PrimaryIpCandidate {
    pub ip: Ipv4Addr,
    pub name: String,
    pub description: String,
    pub has_gateway: bool,
    pub is_ethernet: bool,
    pub is_wifi: bool,
    pub is_virtual: bool,
}

#[derive(Debug, Clone)]
pub struct WallpaperSyncOptions {
    pub data_dir: PathBuf,
    pub bundled_template: Option<PathBuf>,
    pub api_bases: Vec<String>,
    pub lock_wallpaper: bool,
    pub skip_if_unchanged: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct WallpaperSyncResult {
    pub changed: bool,
    pub label: String,
    pub applied_path: PathBuf,
    pub rendered_font_size: f32,
}

/// Returns true if a hospital Group Policy explicitly locks the user's wallpaper.
pub fn is_gpo_wallpaper_locked(policy_wallpaper_reg: Option<&str>) -> bool {
    policy_wallpaper_reg
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false)
}

/// Parses either a flat `wallpaper_config.json` or the wrapped `/api/wallpaper`
/// response (`{"code": 200, "data": { ... }}`).
pub fn parse_wallpaper_config_json(raw: &str) -> Result<WallpaperRenderConfig, AgentError> {
    let val: serde_json::Value = serde_json::from_str(raw)?;
    let target = if let Some(data) = val.get("data").filter(|d| d.is_object()) {
        data.clone()
    } else {
        val
    };
    let mut cfg: WallpaperRenderConfig = serde_json::from_value(target)?;
    if cfg.image_url.trim().is_empty() {
        cfg.image_url = default_image_url();
    }
    if cfg.font_size <= 0.0 {
        cfg.font_size = default_font_size();
    }
    if cfg.text_color.trim().is_empty() {
        cfg.text_color = default_text_color();
    }
    Ok(cfg)
}

/// Parses `#RRGGBB` or `#AARRGGBB` into GDI+ `ARGB` (`0xAARRGGBB`), defaulting
/// to hospital primary blue `0xFF296AC4`.
pub fn parse_hex_color_argb(hex: &str) -> u32 {
    let cleaned = hex.trim().trim_start_matches('#');
    match cleaned.len() {
        6 => u32::from_str_radix(cleaned, 16)
            .map(|rgb| 0xFF00_0000 | rgb)
            .unwrap_or(0xFF29_6AC4),
        8 => u32::from_str_radix(cleaned, 16).unwrap_or(0xFF29_6AC4),
        _ => 0xFF29_6AC4,
    }
}

/// Returns true when an IPv4 address is a usable workstation address (excludes
/// loopback, unspecified `0.0.0.0`, APIPA `169.254.0.0/16`, broadcast, multicast).
pub fn is_usable_primary_ipv4(ip: Ipv4Addr) -> bool {
    !ip.is_loopback()
        && !ip.is_unspecified()
        && !ip.is_link_local()
        && !ip.is_broadcast()
        && !ip.is_multicast()
}

/// Formats `<HOSTNAME> (<IP>)` when a usable IPv4 is available, otherwise `<HOSTNAME>`.
pub fn format_wallpaper_label(hostname: &str, primary_ip: Option<&str>) -> String {
    let clean_host = hostname.trim();
    let host = if clean_host.is_empty() {
        "WORKSTATION"
    } else {
        clean_host
    };
    if let Some(raw_ip) = primary_ip
        && let Ok(ip) = raw_ip.trim().parse::<Ipv4Addr>()
        && is_usable_primary_ipv4(ip)
    {
        return format!("{host} ({ip})");
    }
    host.to_string()
}

/// Checks whether a network adapter is virtual/tunnel/Bluetooth and should not
/// take precedence over physical LAN/Wi-Fi adapters for wallpaper display.
pub fn is_virtual_wallpaper_adapter(name: &str, description: &str) -> bool {
    if is_virtual_adapter(name, description) {
        return true;
    }
    let hay = format!("{name} {description}").to_ascii_lowercase();
    const EXTRA_VIRTUAL_MARKERS: &[&str] = &[
        "bluetooth",
        "npcap",
        "km-test",
        "zerotier",
        "hamachi",
        "radmin",
        "openvpn",
        "ndis",
    ];
    EXTRA_VIRTUAL_MARKERS.iter().any(|m| hay.contains(m))
}

fn score_ip_candidate(c: &PrimaryIpCandidate, route_hint: Option<Ipv4Addr>) -> i32 {
    let mut score = 0i32;
    if route_hint == Some(c.ip) {
        score += 1000;
    }
    if c.has_gateway {
        score += 200;
    }
    let octets = c.ip.octets();
    if octets[0] == 10 && octets[1] == 0 {
        score += 100;
    } else if c.ip.is_private() {
        score += 50;
    }
    if c.is_ethernet {
        score += 20;
    } else if c.is_wifi {
        score += 10;
    }
    score
}

/// Selects the best primary IPv4 address from enumerated NIC candidates,
/// preferring physical LAN/Wi-Fi adapters over virtual/WSL/Hyper-V/APIPA.
pub fn select_primary_ipv4_from_candidates(
    candidates: &[PrimaryIpCandidate],
    route_hint: Option<Ipv4Addr>,
) -> Option<String> {
    let usable_hint = route_hint.filter(|ip| is_usable_primary_ipv4(*ip));
    let physical_best = candidates
        .iter()
        .filter(|c| !c.is_virtual && is_usable_primary_ipv4(c.ip))
        .max_by_key(|c| score_ip_candidate(c, usable_hint));
    if let Some(best) = physical_best {
        return Some(best.ip.to_string());
    }

    if let Some(hint) = usable_hint {
        return Some(hint.to_string());
    }

    candidates
        .iter()
        .filter(|c| is_usable_primary_ipv4(c.ip))
        .max_by_key(|c| score_ip_candidate(c, None))
        .map(|c| c.ip.to_string())
}

/// Resolves the workstation hostname reliably even under LocalSystem or minimal environments.
pub fn detect_computer_name() -> String {
    if let Ok(name) = std::env::var("COMPUTERNAME") {
        let trimmed = name.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    #[cfg(windows)]
    {
        use windows::Win32::System::SystemInformation::{ComputerNameNetBIOS, GetComputerNameExW};
        use windows::core::PWSTR;
        let mut len = 0u32;
        let _ = unsafe { GetComputerNameExW(ComputerNameNetBIOS, PWSTR::null(), &mut len) };
        if len > 0 {
            let mut buf = vec![0u16; len as usize];
            if unsafe { GetComputerNameExW(ComputerNameNetBIOS, PWSTR(buf.as_mut_ptr()), &mut len) }
                .is_ok()
            {
                let name = String::from_utf16_lossy(&buf[..len as usize]);
                let trimmed = name.trim();
                if !trimmed.is_empty() {
                    return trimmed.to_string();
                }
            }
        }
    }
    if let Ok(name) = std::env::var("HOSTNAME") {
        let trimmed = name.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    "WORKSTATION".to_string()
}

fn extract_ipv4_probe_addr(raw: &str) -> Option<SocketAddr> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let without_scheme = trimmed
        .strip_prefix("https://")
        .or_else(|| trimmed.strip_prefix("http://"))
        .unwrap_or(trimmed);
    let host_port = without_scheme.split('/').next().unwrap_or("");
    if host_port.is_empty() {
        return None;
    }
    if let Ok(sock) = host_port.parse::<SocketAddr>() {
        return sock.ip().is_ipv4().then_some(sock);
    }
    let host = host_port.split(':').next().unwrap_or("");
    let ip: Ipv4Addr = host.parse().ok()?;
    let port = host_port
        .split_once(':')
        .and_then(|(_, p)| p.parse::<u16>().ok())
        .unwrap_or(21114);
    Some(SocketAddr::from((ip, port)))
}

/// Probes the OS routing table via an unbound-packet `UdpSocket::connect`
/// to discover which local IPv4 address Windows selects for outbound LAN/WAN traffic.
pub fn probe_udp_route_ipv4(preferred_targets: &[String]) -> Option<Ipv4Addr> {
    let mut targets: Vec<SocketAddr> = preferred_targets
        .iter()
        .filter_map(|s| extract_ipv4_probe_addr(s))
        .collect();
    for fallback in ["172.16.3.28:21114", "10.0.0.1:80", "8.8.8.8:80"] {
        if let Ok(sock) = fallback.parse::<SocketAddr>()
            && !targets.contains(&sock)
        {
            targets.push(sock);
        }
    }

    for target in targets {
        let Ok(sock) = UdpSocket::bind("0.0.0.0:0") else {
            continue;
        };
        if sock.connect(target).is_ok()
            && let Ok(SocketAddr::V4(local)) = sock.local_addr()
        {
            let ip = *local.ip();
            if is_usable_primary_ipv4(ip) {
                return Some(ip);
            }
        }
    }
    None
}

#[cfg(windows)]
fn enumerate_windows_ipv4_candidates() -> Vec<PrimaryIpCandidate> {
    use windows::Win32::Foundation::ERROR_BUFFER_OVERFLOW;
    use windows::Win32::NetworkManagement::IpHelper::{
        GAA_FLAG_INCLUDE_GATEWAYS, GetAdaptersAddresses, IF_TYPE_ETHERNET_CSMACD,
        IF_TYPE_IEEE80211, IF_TYPE_SOFTWARE_LOOPBACK, IF_TYPE_TUNNEL, IP_ADAPTER_ADDRESSES_LH,
    };
    use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
    use windows::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};

    unsafe fn pwstr_to_string(ptr: windows::core::PWSTR) -> String {
        unsafe {
            if ptr.is_null() {
                return String::new();
            }
            let mut len = 0usize;
            while *ptr.0.add(len) != 0 {
                len += 1;
            }
            String::from_utf16_lossy(std::slice::from_raw_parts(ptr.0, len))
        }
    }

    let flags = GAA_FLAG_INCLUDE_GATEWAYS;
    let mut size: u32 = 16 * 1024;
    let mut buf = vec![0u8; size as usize];
    let mut rc = unsafe {
        GetAdaptersAddresses(
            AF_INET.0 as u32,
            flags,
            None,
            Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
            &mut size,
        )
    };
    if rc == ERROR_BUFFER_OVERFLOW.0 && size > 0 {
        buf.resize(size as usize, 0);
        rc = unsafe {
            GetAdaptersAddresses(
                AF_INET.0 as u32,
                flags,
                None,
                Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
                &mut size,
            )
        };
    }
    if rc != 0 {
        return Vec::new();
    }

    let mut out = Vec::new();
    let mut cur = buf.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;
    while !cur.is_null() {
        let adapter = unsafe { &*cur };
        if adapter.OperStatus == IfOperStatusUp
            && adapter.IfType != IF_TYPE_SOFTWARE_LOOPBACK
            && adapter.IfType != IF_TYPE_TUNNEL
        {
            let name = unsafe { pwstr_to_string(adapter.FriendlyName) };
            let description = unsafe { pwstr_to_string(adapter.Description) };
            let is_virtual = is_virtual_wallpaper_adapter(&name, &description);
            let is_ethernet = adapter.IfType == IF_TYPE_ETHERNET_CSMACD;
            let is_wifi = adapter.IfType == IF_TYPE_IEEE80211;

            let mut has_gateway = false;
            let mut gw = adapter.FirstGatewayAddress;
            while !gw.is_null() {
                let gw_ref = unsafe { &*gw };
                let sa = gw_ref.Address.lpSockaddr;
                if !sa.is_null() {
                    let family = unsafe { (*sa).sa_family };
                    if family == AF_INET {
                        let sin = unsafe { &*(sa as *const SOCKADDR_IN) };
                        let gw_ip =
                            Ipv4Addr::from(u32::from_be(unsafe { sin.sin_addr.S_un.S_addr }));
                        if !gw_ip.is_unspecified() {
                            has_gateway = true;
                            break;
                        }
                    }
                }
                gw = gw_ref.Next;
            }

            let mut uni = adapter.FirstUnicastAddress;
            while !uni.is_null() {
                let uni_ref = unsafe { &*uni };
                let sa = uni_ref.Address.lpSockaddr;
                if !sa.is_null() {
                    let family = unsafe { (*sa).sa_family };
                    if family == AF_INET {
                        let sin = unsafe { &*(sa as *const SOCKADDR_IN) };
                        let ip = Ipv4Addr::from(u32::from_be(unsafe { sin.sin_addr.S_un.S_addr }));
                        if is_usable_primary_ipv4(ip) {
                            out.push(PrimaryIpCandidate {
                                ip,
                                name: name.clone(),
                                description: description.clone(),
                                has_gateway,
                                is_ethernet,
                                is_wifi,
                                is_virtual,
                            });
                        }
                    }
                }
                uni = uni_ref.Next;
            }
        }
        cur = adapter.Next;
    }
    out
}

/// Detects the workstation's primary IPv4 address while ignoring virtual/WSL/APIPA NICs.
pub fn detect_primary_ipv4(preferred_targets: &[String]) -> Option<String> {
    let route_hint = probe_udp_route_ipv4(preferred_targets);
    #[cfg(windows)]
    {
        let candidates = enumerate_windows_ipv4_candidates();
        if !candidates.is_empty() {
            return select_primary_ipv4_from_candidates(&candidates, route_hint);
        }
    }
    route_hint
        .filter(|ip| is_usable_primary_ipv4(*ip))
        .map(|ip| ip.to_string())
}

/// Returns true ONLY for hospital LAN IPv4 ranges (`10.0.0.0/16` or `172.16.0.0/12`).
pub fn is_hospital_lan_ipv4(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    (o[0] == 10 && o[1] == 0) || (o[0] == 172 && (16..=31).contains(&o[1]))
}

/// Normalizes a Windows adapter GUID string (with or without `{}`) to uppercase `8-4-4-4-12`.
pub fn normalize_adapter_guid(raw: &str) -> Option<String> {
    let trimmed = raw
        .trim()
        .trim_start_matches('{')
        .trim_end_matches('}')
        .trim();
    if trimmed.len() != 36 {
        return None;
    }
    let bytes = trimmed.as_bytes();
    for (idx, &b) in bytes.iter().enumerate() {
        if matches!(idx, 8 | 13 | 18 | 23) {
            if b != b'-' {
                return None;
            }
        } else if !b.is_ascii_hexdigit() {
            return None;
        }
    }
    Some(trimmed.to_ascii_uppercase())
}

/// Enumerates normalized uppercase GUIDs of active, non-virtual wired Ethernet adapters
/// that carry a hospital LAN IPv4 (`10.0.0.0/16` or `172.16.0.0/12`).
#[cfg_attr(not(windows), allow(unused_mut))]
pub fn hospital_ethernet_adapter_guids() -> std::collections::HashSet<String> {
    let mut guids = std::collections::HashSet::new();
    #[cfg(windows)]
    {
        use std::ffi::CStr;
        use windows::Win32::Foundation::ERROR_BUFFER_OVERFLOW;
        use windows::Win32::NetworkManagement::IpHelper::{
            GAA_FLAG_INCLUDE_GATEWAYS, GetAdaptersAddresses, IF_TYPE_ETHERNET_CSMACD,
            IP_ADAPTER_ADDRESSES_LH,
        };
        use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
        use windows::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};

        unsafe fn pwstr_to_string(ptr: windows::core::PWSTR) -> String {
            unsafe {
                if ptr.is_null() {
                    return String::new();
                }
                let mut len = 0usize;
                while *ptr.0.add(len) != 0 {
                    len += 1;
                }
                String::from_utf16_lossy(std::slice::from_raw_parts(ptr.0, len))
            }
        }

        let flags = GAA_FLAG_INCLUDE_GATEWAYS;
        let mut size: u32 = 16 * 1024;
        let mut buf = vec![0u8; size as usize];
        let mut rc = unsafe {
            GetAdaptersAddresses(
                AF_INET.0 as u32,
                flags,
                None,
                Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
                &mut size,
            )
        };
        if rc == ERROR_BUFFER_OVERFLOW.0 && size > 0 {
            buf.resize(size as usize, 0);
            rc = unsafe {
                GetAdaptersAddresses(
                    AF_INET.0 as u32,
                    flags,
                    None,
                    Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
                    &mut size,
                )
            };
        }
        if rc != 0 {
            return guids;
        }

        let mut cur = buf.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;
        while !cur.is_null() {
            let adapter = unsafe { &*cur };
            if adapter.OperStatus == IfOperStatusUp && adapter.IfType == IF_TYPE_ETHERNET_CSMACD {
                let name = unsafe { pwstr_to_string(adapter.FriendlyName) };
                let description = unsafe { pwstr_to_string(adapter.Description) };
                if !is_virtual_wallpaper_adapter(&name, &description) {
                    let mut has_hospital_ip = false;
                    let mut uni = adapter.FirstUnicastAddress;
                    while !uni.is_null() {
                        let uni_ref = unsafe { &*uni };
                        let sa = uni_ref.Address.lpSockaddr;
                        if !sa.is_null() && unsafe { (*sa).sa_family } == AF_INET {
                            let sin = unsafe { &*(sa as *const SOCKADDR_IN) };
                            let ip =
                                Ipv4Addr::from(u32::from_be(unsafe { sin.sin_addr.S_un.S_addr }));
                            if is_hospital_lan_ipv4(ip) {
                                has_hospital_ip = true;
                                break;
                            }
                        }
                        uni = uni_ref.Next;
                    }

                    if has_hospital_ip && !adapter.AdapterName.is_null() {
                        let raw_name = unsafe {
                            CStr::from_ptr(adapter.AdapterName.0 as *const std::ffi::c_char)
                        }
                        .to_string_lossy();
                        if let Some(guid) = normalize_adapter_guid(&raw_name) {
                            guids.insert(guid);
                        }
                    }
                }
            }
            cur = adapter.Next;
        }
    }
    guids
}

pub fn save_verified_wallpaper(
    cache_dir: &Path,
    filename: &str,
    bytes: &[u8],
    expected_sha256: &str,
) -> Result<PathBuf, AgentError> {
    verify_sha256(bytes, expected_sha256)?;
    std::fs::create_dir_all(cache_dir)?;
    let path = cache_dir.join(filename);
    std::fs::write(&path, bytes)?;
    Ok(path)
}

#[cfg(windows)]
fn to_wide_null(s: &str) -> Vec<u16> {
    use std::os::windows::ffi::OsStrExt;
    std::ffi::OsStr::new(s)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect()
}

/// Renders `label` (e.g. `HA-CNTT-PC (10.0.2.251)`) onto a clean `source_template`
/// using native Windows GDI+ and writes a JPEG (quality 95) for Windows 10/11.
#[cfg(windows)]
pub fn render_stamped_wallpaper(
    source_template: &Path,
    dst_jpg: &Path,
    label: &str,
    cfg: &WallpaperRenderConfig,
) -> Result<f32, AgentError> {
    use std::sync::Mutex;
    use windows::Win32::Graphics::GdiPlus::{
        EncoderParameter, EncoderParameterValueTypeLong, EncoderParameters, EncoderQuality,
        FontStyleBold, GdipCreateBitmapFromFile, GdipCreateBitmapFromScan0, GdipCreateFont,
        GdipCreateFontFamilyFromName, GdipCreateSolidFill, GdipDeleteBrush, GdipDeleteFont,
        GdipDeleteFontFamily, GdipDeleteGraphics, GdipDisposeImage, GdipDrawImageRectI,
        GdipDrawString, GdipGetImageGraphicsContext, GdipGetImageHeight, GdipGetImageWidth,
        GdipMeasureString, GdipSaveImageToFile, GdipSetSmoothingMode, GdipSetTextRenderingHint,
        GdiplusShutdown, GdiplusStartup, GdiplusStartupInput, GpBitmap, GpBrush, GpFont,
        GpFontFamily, GpGraphics, GpImage, GpSolidFill, Ok as GdipOk, RectF,
        SmoothingModeAntiAlias, TextRenderingHintAntiAliasGridFit, UnitPixel,
    };
    use windows::core::{GUID, PCWSTR};

    static GDIPLUS_LOCK: Mutex<()> = Mutex::new(());
    const PIXEL_FORMAT_24BPP_RGB: i32 = 0x0002_1808;
    const CLSID_JPEG: GUID = GUID::from_u128(0x557C_F401_1A04_11D3_9A73_0000_F81E_F32E);

    if !source_template.exists() {
        return Err(AgentError::InvalidInput(format!(
            "Wallpaper template does not exist: {}",
            source_template.display()
        )));
    }
    if let Some(parent) = dst_jpg.parent() {
        std::fs::create_dir_all(parent)?;
    }

    let _guard = GDIPLUS_LOCK
        .lock()
        .map_err(|_| AgentError::Platform("GDI+ mutex poisoned".into()))?;

    struct GdiplusGuard {
        token: usize,
        src_bmp: *mut GpBitmap,
        dst_bmp: *mut GpBitmap,
        graphics: *mut GpGraphics,
        font_family: *mut GpFontFamily,
        font: *mut GpFont,
        brush: *mut GpSolidFill,
    }
    impl Drop for GdiplusGuard {
        fn drop(&mut self) {
            unsafe {
                if !self.font.is_null() {
                    let _ = GdipDeleteFont(self.font);
                }
                if !self.font_family.is_null() {
                    let _ = GdipDeleteFontFamily(self.font_family);
                }
                if !self.brush.is_null() {
                    let _ = GdipDeleteBrush(self.brush as *mut GpBrush);
                }
                if !self.graphics.is_null() {
                    let _ = GdipDeleteGraphics(self.graphics);
                }
                if !self.src_bmp.is_null() {
                    let _ = GdipDisposeImage(self.src_bmp as *mut GpImage);
                }
                if !self.dst_bmp.is_null() {
                    let _ = GdipDisposeImage(self.dst_bmp as *mut GpImage);
                }
                if self.token != 0 {
                    GdiplusShutdown(self.token);
                }
            }
        }
    }

    let tmp_jpg = dst_jpg.with_extension("jpg.tmp");
    let rendered_size;

    {
        let mut gp = GdiplusGuard {
            token: 0,
            src_bmp: std::ptr::null_mut(),
            dst_bmp: std::ptr::null_mut(),
            graphics: std::ptr::null_mut(),
            font_family: std::ptr::null_mut(),
            font: std::ptr::null_mut(),
            brush: std::ptr::null_mut(),
        };

        let startup_input = GdiplusStartupInput {
            GdiplusVersion: 1,
            ..Default::default()
        };
        let st = unsafe { GdiplusStartup(&mut gp.token, &startup_input, std::ptr::null_mut()) };
        if st != GdipOk {
            return Err(AgentError::Platform(format!(
                "GdiplusStartup failed: {:?}",
                st
            )));
        }

        let w_src = to_wide_null(&source_template.to_string_lossy());
        let st = unsafe { GdipCreateBitmapFromFile(PCWSTR(w_src.as_ptr()), &mut gp.src_bmp) };
        if st != GdipOk || gp.src_bmp.is_null() {
            return Err(AgentError::Platform(format!(
                "GdipCreateBitmapFromFile failed: {:?}",
                st
            )));
        }

        let mut img_w = 0u32;
        let mut img_h = 0u32;
        unsafe {
            let _ = GdipGetImageWidth(gp.src_bmp as *mut GpImage, &mut img_w);
            let _ = GdipGetImageHeight(gp.src_bmp as *mut GpImage, &mut img_h);
        }
        if img_w == 0 || img_h == 0 {
            return Err(AgentError::InvalidInput(
                "Wallpaper template has zero dimensions".into(),
            ));
        }

        let st = unsafe {
            GdipCreateBitmapFromScan0(
                img_w as i32,
                img_h as i32,
                0,
                PIXEL_FORMAT_24BPP_RGB,
                None,
                &mut gp.dst_bmp,
            )
        };
        if st != GdipOk || gp.dst_bmp.is_null() {
            return Err(AgentError::Platform(format!(
                "GdipCreateBitmapFromScan0 failed: {:?}",
                st
            )));
        }

        let st =
            unsafe { GdipGetImageGraphicsContext(gp.dst_bmp as *mut GpImage, &mut gp.graphics) };
        if st != GdipOk || gp.graphics.is_null() {
            return Err(AgentError::Platform(format!(
                "GdipGetImageGraphicsContext failed: {:?}",
                st
            )));
        }

        let st = unsafe {
            GdipDrawImageRectI(
                gp.graphics,
                gp.src_bmp as *mut GpImage,
                0,
                0,
                img_w as i32,
                img_h as i32,
            )
        };
        // Dispose template image immediately to release file lock.
        unsafe {
            let _ = GdipDisposeImage(gp.src_bmp as *mut GpImage);
        }
        gp.src_bmp = std::ptr::null_mut();
        if st != GdipOk {
            return Err(AgentError::Platform(format!(
                "GdipDrawImageRectI failed: {:?}",
                st
            )));
        }

        unsafe {
            let _ = GdipSetTextRenderingHint(gp.graphics, TextRenderingHintAntiAliasGridFit);
            let _ = GdipSetSmoothingMode(gp.graphics, SmoothingModeAntiAlias);
        }

        let w_segoe = to_wide_null("Segoe UI");
        let st_segoe = unsafe {
            GdipCreateFontFamilyFromName(
                PCWSTR(w_segoe.as_ptr()),
                std::ptr::null_mut(),
                &mut gp.font_family,
            )
        };
        if st_segoe != GdipOk || gp.font_family.is_null() {
            let w_arial = to_wide_null("Arial");
            let st_arial = unsafe {
                GdipCreateFontFamilyFromName(
                    PCWSTR(w_arial.as_ptr()),
                    std::ptr::null_mut(),
                    &mut gp.font_family,
                )
            };
            if st_arial != GdipOk || gp.font_family.is_null() {
                return Err(AgentError::Platform(format!(
                    "GdipCreateFontFamilyFromName failed: {:?}",
                    st_arial
                )));
            }
        }

        let effective_max_width = if cfg.max_width > 0.0 {
            cfg.max_width as f32
        } else {
            ((img_w as f64) - cfg.pos_x - 16.0).max(64.0) as f32
        };

        let mut cur_size = (cfg.font_size as f32).clamp(11.0, 128.0);
        let w_label = to_wide_null(label);
        let layout_origin = RectF::default();
        let mut bbox = RectF::default();

        loop {
            if !gp.font.is_null() {
                unsafe {
                    let _ = GdipDeleteFont(gp.font);
                }
                gp.font = std::ptr::null_mut();
            }
            let st = unsafe {
                GdipCreateFont(
                    gp.font_family,
                    cur_size,
                    FontStyleBold.0,
                    UnitPixel,
                    &mut gp.font,
                )
            };
            if st != GdipOk || gp.font.is_null() {
                return Err(AgentError::Platform(format!(
                    "GdipCreateFont failed: {:?}",
                    st
                )));
            }

            let st = unsafe {
                GdipMeasureString(
                    gp.graphics,
                    PCWSTR(w_label.as_ptr()),
                    -1,
                    gp.font,
                    &layout_origin,
                    std::ptr::null(),
                    &mut bbox,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            };
            if st != GdipOk {
                return Err(AgentError::Platform(format!(
                    "GdipMeasureString failed: {:?}",
                    st
                )));
            }
            if bbox.Width <= effective_max_width || cur_size <= 11.0 {
                break;
            }
            cur_size -= 1.0;
        }
        rendered_size = cur_size;

        let argb = parse_hex_color_argb(&cfg.text_color);
        let st = unsafe { GdipCreateSolidFill(argb, &mut gp.brush) };
        if st != GdipOk || gp.brush.is_null() {
            return Err(AgentError::Platform(format!(
                "GdipCreateSolidFill failed: {:?}",
                st
            )));
        }

        let draw_rect = RectF {
            X: (cfg.pos_x as f32).max(0.0),
            Y: ((cfg.pos_y as f32) - bbox.Height).max(0.0),
            Width: 0.0,
            Height: 0.0,
        };
        let st = unsafe {
            GdipDrawString(
                gp.graphics,
                PCWSTR(w_label.as_ptr()),
                -1,
                gp.font,
                &draw_rect,
                std::ptr::null(),
                gp.brush as *const GpBrush,
            )
        };
        if st != GdipOk {
            return Err(AgentError::Platform(format!(
                "GdipDrawString failed: {:?}",
                st
            )));
        }

        let mut quality: u32 = 95;
        let enc_params = EncoderParameters {
            Count: 1,
            Parameter: [EncoderParameter {
                Guid: EncoderQuality,
                NumberOfValues: 1,
                Type: EncoderParameterValueTypeLong.0 as u32,
                Value: (&mut quality as *mut u32) as *mut core::ffi::c_void,
            }],
        };

        let w_tmp_jpg = to_wide_null(&tmp_jpg.to_string_lossy());
        let st = unsafe {
            GdipSaveImageToFile(
                gp.dst_bmp as *mut GpImage,
                PCWSTR(w_tmp_jpg.as_ptr()),
                &CLSID_JPEG,
                &enc_params,
            )
        };
        if st != GdipOk {
            return Err(AgentError::Platform(format!(
                "GdipSaveImageToFile(JPEG) failed: {:?}",
                st
            )));
        }
    }

    copy_with_retry(&tmp_jpg, dst_jpg)?;
    let _ = std::fs::remove_file(&tmp_jpg);
    Ok(rendered_size)
}

#[cfg(not(windows))]
pub fn render_stamped_wallpaper(
    _source_template: &Path,
    _dst_jpg: &Path,
    _label: &str,
    cfg: &WallpaperRenderConfig,
) -> Result<f32, AgentError> {
    Ok(cfg.font_size as f32)
}

fn copy_with_retry(src: &Path, dst: &Path) -> Result<(), AgentError> {
    let mut last_err = None;
    for _ in 0..5 {
        match std::fs::copy(src, dst) {
            Ok(_) => return Ok(()),
            Err(e) => {
                last_err = Some(e);
                std::thread::sleep(Duration::from_millis(200));
            }
        }
    }
    Err(AgentError::Io(
        last_err.unwrap_or_else(|| std::io::Error::other("copy failed")),
    ))
}

#[cfg(windows)]
struct ActiveUserImpersonationGuard {
    token: windows::Win32::Foundation::HANDLE,
    impersonated: bool,
}

#[cfg(windows)]
impl ActiveUserImpersonationGuard {
    fn try_impersonate_active_console_user() -> Self {
        use windows::Win32::Foundation::{CloseHandle, HANDLE};
        use windows::Win32::Security::ImpersonateLoggedOnUser;
        use windows::Win32::System::RemoteDesktop::{
            WTSGetActiveConsoleSessionId, WTSQueryUserToken,
        };

        let sid = unsafe { WTSGetActiveConsoleSessionId() };
        if sid == 0 || sid == u32::MAX {
            return Self {
                token: HANDLE::default(),
                impersonated: false,
            };
        }
        let mut tok = HANDLE::default();
        if unsafe { WTSQueryUserToken(sid, &mut tok) }.is_err() || tok.is_invalid() {
            return Self {
                token: HANDLE::default(),
                impersonated: false,
            };
        }
        if unsafe { ImpersonateLoggedOnUser(tok) }.is_ok() {
            Self {
                token: tok,
                impersonated: true,
            }
        } else {
            unsafe {
                let _ = CloseHandle(tok);
            }
            Self {
                token: HANDLE::default(),
                impersonated: false,
            }
        }
    }
}

#[cfg(windows)]
impl Drop for ActiveUserImpersonationGuard {
    fn drop(&mut self) {
        use windows::Win32::Foundation::CloseHandle;
        use windows::Win32::Security::RevertToSelf;
        if self.impersonated {
            unsafe {
                let _ = RevertToSelf();
            }
        }
        if !self.token.is_invalid() {
            unsafe {
                let _ = CloseHandle(self.token);
            }
        }
    }
}

#[cfg(windows)]
fn reg_delete_value(root: windows::Win32::System::Registry::HKEY, subkey: &str, value: &str) {
    use windows::Win32::System::Registry::{
        HKEY, KEY_SET_VALUE, RegCloseKey, RegDeleteValueW, RegOpenKeyExW,
    };
    use windows::core::PCWSTR;
    let w_sub = to_wide_null(subkey);
    let w_val = to_wide_null(value);
    let mut hk = HKEY::default();
    unsafe {
        if RegOpenKeyExW(root, PCWSTR(w_sub.as_ptr()), 0, KEY_SET_VALUE, &mut hk).is_ok() {
            let _ = RegDeleteValueW(hk, PCWSTR(w_val.as_ptr()));
            let _ = RegCloseKey(hk);
        }
    }
}

#[cfg(windows)]
fn reg_set_sz(root: windows::Win32::System::Registry::HKEY, subkey: &str, value: &str, data: &str) {
    use windows::Win32::System::Registry::{
        HKEY, KEY_SET_VALUE, REG_OPTION_NON_VOLATILE, REG_SZ, RegCloseKey, RegCreateKeyExW,
        RegSetValueExW,
    };
    use windows::core::PCWSTR;
    let w_sub = to_wide_null(subkey);
    let w_val = to_wide_null(value);
    let w_data = to_wide_null(data);
    let mut hk = HKEY::default();
    unsafe {
        if RegCreateKeyExW(
            root,
            PCWSTR(w_sub.as_ptr()),
            0,
            None,
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            None,
            &mut hk,
            None,
        )
        .is_ok()
        {
            let bytes = std::slice::from_raw_parts(w_data.as_ptr() as *const u8, w_data.len() * 2);
            let _ = RegSetValueExW(hk, PCWSTR(w_val.as_ptr()), 0, REG_SZ, Some(bytes));
            let _ = RegCloseKey(hk);
        }
    }
}

#[cfg(windows)]
fn reg_set_dword(
    root: windows::Win32::System::Registry::HKEY,
    subkey: &str,
    value: &str,
    data: u32,
) {
    use windows::Win32::System::Registry::{
        HKEY, KEY_SET_VALUE, REG_DWORD, REG_OPTION_NON_VOLATILE, RegCloseKey, RegCreateKeyExW,
        RegSetValueExW,
    };
    use windows::core::PCWSTR;
    let w_sub = to_wide_null(subkey);
    let w_val = to_wide_null(value);
    let mut hk = HKEY::default();
    unsafe {
        if RegCreateKeyExW(
            root,
            PCWSTR(w_sub.as_ptr()),
            0,
            None,
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            None,
            &mut hk,
            None,
        )
        .is_ok()
        {
            let _ = RegSetValueExW(
                hk,
                PCWSTR(w_val.as_ptr()),
                0,
                REG_DWORD,
                Some(&data.to_le_bytes()),
            );
            let _ = RegCloseKey(hk);
        }
    }
}

#[cfg(windows)]
pub fn apply_windows_wallpaper(image_path: &Path) -> Result<(), AgentError> {
    use windows::Win32::UI::WindowsAndMessaging::{
        SPI_SETDESKWALLPAPER, SPIF_SENDCHANGE, SPIF_UPDATEINIFILE, SystemParametersInfoW,
    };

    let wide = to_wide_null(&image_path.to_string_lossy());
    unsafe {
        SystemParametersInfoW(
            SPI_SETDESKWALLPAPER,
            0,
            Some(wide.as_ptr() as *mut _),
            SPIF_UPDATEINIFILE | SPIF_SENDCHANGE,
        )
        .map_err(|e| AgentError::Platform(format!("SystemParametersInfoW failed: {e}")))
    }
}

#[cfg(not(windows))]
pub fn apply_windows_wallpaper(_image_path: &Path) -> Result<(), AgentError> {
    Ok(())
}

/// Applies the hospital wallpaper (JPEG, Windows 10/11) into the
/// active console user's session & registry hive using native Win32 APIs.
#[cfg(windows)]
pub fn apply_hospital_wallpaper_for_active_user(
    jpg_path: &Path,
    lock_wallpaper: bool,
) -> Result<PathBuf, AgentError> {
    use windows::Win32::System::Registry::{
        HKEY, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, KEY_ALL_ACCESS, RegCloseKey,
        RegOpenCurrentUser,
    };

    let chosen = jpg_path.to_path_buf();
    let chosen_str = chosen.to_string_lossy().to_string();

    let _imp = ActiveUserImpersonationGuard::try_impersonate_active_console_user();

    let mut hkcu_opened = HKEY::default();
    let user_hive = if unsafe { RegOpenCurrentUser(KEY_ALL_ACCESS.0, &mut hkcu_opened) }.is_ok() {
        hkcu_opened
    } else {
        HKEY_CURRENT_USER
    };

    const POLICY_ACTIVE_DESKTOP: &str =
        r"SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\ActiveDesktop";
    const POLICY_SYSTEM: &str = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System";
    const CONTROL_DESKTOP: &str = r"Control Panel\Desktop";

    // Clear stale GPO locks first so Explorer applies the new image immediately.
    for root in [HKEY_LOCAL_MACHINE, user_hive] {
        reg_delete_value(root, POLICY_ACTIVE_DESKTOP, "NoChangingWallPaper");
        reg_delete_value(root, POLICY_SYSTEM, "Wallpaper");
    }

    reg_set_sz(user_hive, CONTROL_DESKTOP, "Wallpaper", &chosen_str);
    reg_set_sz(user_hive, CONTROL_DESKTOP, "WallpaperStyle", "2");
    reg_set_sz(user_hive, CONTROL_DESKTOP, "TileWallpaper", "0");

    if !_imp.impersonated
        && let Ok(appdata) = std::env::var("APPDATA")
    {
        let themes_dir = PathBuf::from(appdata).join(r"Microsoft\Windows\Themes");
        if std::fs::create_dir_all(&themes_dir).is_ok() && jpg_path.exists() {
            let _ = std::fs::copy(jpg_path, themes_dir.join("TranscodedWallpaper"));
            let _ = std::fs::copy(jpg_path, themes_dir.join("TranscodedWallpaper.jpg"));
        }
    }

    let apply_res = apply_windows_wallpaper(&chosen);

    if lock_wallpaper {
        for root in [HKEY_LOCAL_MACHINE, user_hive] {
            reg_set_dword(root, POLICY_ACTIVE_DESKTOP, "NoChangingWallPaper", 1);
            reg_set_sz(root, POLICY_SYSTEM, "Wallpaper", &chosen_str);
            reg_set_sz(root, POLICY_SYSTEM, "WallpaperStyle", "2");
        }
    }

    if !hkcu_opened.is_invalid() {
        unsafe {
            let _ = RegCloseKey(hkcu_opened);
        }
    }

    apply_res?;
    Ok(chosen)
}

#[cfg(not(windows))]
pub fn apply_hospital_wallpaper_for_active_user(
    jpg_path: &Path,
    _lock_wallpaper: bool,
) -> Result<PathBuf, AgentError> {
    Ok(jpg_path.to_path_buf())
}

fn has_valid_image_magic(bytes: &[u8]) -> bool {
    (bytes.len() >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8)
        || (bytes.len() >= 8 && &bytes[..8] == b"\x89PNG\r\n\x1a\n")
        || (bytes.len() >= 2 && &bytes[..2] == b"BM")
}

pub fn resolve_remote_image_url(api_base: &str, image_url: &str) -> Option<String> {
    let trimmed = image_url.trim();
    if trimmed.is_empty() {
        return None;
    }
    let base = api_base.trim().trim_end_matches('/');
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        let base_origin = base
            .split_once("://")
            .and_then(|(s, r)| r.split('/').next().map(|a| format!("{s}://{a}")));
        let img_origin = trimmed
            .split_once("://")
            .and_then(|(s, r)| r.split('/').next().map(|a| format!("{s}://{a}")));
        if base_origin.is_some() && base_origin == img_origin {
            Some(trimmed.to_string())
        } else {
            None
        }
    } else if trimmed.starts_with('/') {
        Some(format!("{base}{trimmed}"))
    } else {
        Some(format!("{base}/{trimmed}"))
    }
}

/// Synchronizes `/api/wallpaper` config & template (with local offline fallback),
/// renders `<HOSTNAME> (<PRIMARY_IP>)` onto `wallpaper.jpg` + `wallpaper.bmp`,
/// and applies it to the active user's desktop.
pub async fn sync_and_apply_hospital_wallpaper_async(
    opts: &WallpaperSyncOptions,
) -> Result<WallpaperSyncResult, AgentError> {
    let wp_dir = opts.data_dir.join("wallpaper");
    std::fs::create_dir_all(&wp_dir)?;

    let template_path = wp_dir.join("wallpaper_template.jpg");
    let config_path = wp_dir.join("wallpaper_config.json");
    let state_path = wp_dir.join("wallpaper_state.txt");
    let computer_name_path = wp_dir.join("installed_computer_name.txt");
    let dst_jpg = wp_dir.join("wallpaper.jpg");

    let mut cfg = std::fs::read_to_string(&config_path)
        .ok()
        .and_then(|raw| parse_wallpaper_config_json(&raw).ok())
        .unwrap_or_default();

    let mut synced_base: Option<String> = None;
    let http = reqwest::Client::builder()
        .timeout(Duration::from_millis(2500))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .ok();

    if let Some(ref client) = http {
        for base in &opts.api_bases {
            let trimmed_base = base.trim().trim_end_matches('/');
            if trimmed_base.is_empty() {
                continue;
            }
            let url = format!("{trimmed_base}/api/wallpaper");
            if let Ok(resp) = client.get(&url).send().await
                && resp.status().is_success()
                && let Ok(body) = resp.text().await
                && let Ok(remote_cfg) = parse_wallpaper_config_json(&body)
            {
                let template_changed = !template_path.exists()
                    || (!remote_cfg.file_hash.is_empty() && remote_cfg.file_hash != cfg.file_hash)
                    || (remote_cfg.updated_at > 0 && remote_cfg.updated_at != cfg.updated_at);
                cfg = remote_cfg;
                synced_base = Some(trimmed_base.to_string());
                if let Ok(norm_json) = serde_json::to_string(&cfg) {
                    let _ = std::fs::write(&config_path, norm_json);
                }
                if template_changed
                    && let Some(img_url) = resolve_remote_image_url(trimmed_base, &cfg.image_url)
                    && let Ok(img_resp) = client.get(&img_url).send().await
                    && img_resp.status().is_success()
                    && let Ok(bytes) = img_resp.bytes().await
                {
                    let hash_ok = if cfg.file_hash.trim().len() == 64 {
                        let actual =
                            format!("{:x}", <sha2::Sha256 as sha2::Digest>::digest(&bytes));
                        actual.eq_ignore_ascii_case(cfg.file_hash.trim())
                    } else {
                        true
                    };
                    if bytes.len() <= 10 * 1024 * 1024 && hash_ok && has_valid_image_magic(&bytes) {
                        let tmp_tpl = wp_dir.join("wallpaper_template.jpg.tmp");
                        if std::fs::write(&tmp_tpl, &bytes).is_ok() {
                            let _ = copy_with_retry(&tmp_tpl, &template_path);
                            let _ = std::fs::remove_file(&tmp_tpl);
                        }
                    }
                }
                break;
            }
        }
    }
    let _ = synced_base;

    if !template_path.exists()
        && let Some(ref bundled) = opts.bundled_template
        && bundled.exists()
    {
        copy_with_retry(bundled, &template_path)?;
    }
    if !template_path.exists() {
        return Err(AgentError::InvalidInput(format!(
            "No wallpaper template found in {} or bundled assets",
            template_path.display()
        )));
    }

    let hostname = detect_computer_name();
    let primary_ip = detect_primary_ipv4(&opts.api_bases);
    let label = format_wallpaper_label(&hostname, primary_ip.as_deref());
    let state_sig = format!(
        "{}|{}|{}|{}|{}|{}|{}|{}|{}",
        label,
        cfg.updated_at,
        cfg.file_hash,
        cfg.pos_x,
        cfg.pos_y,
        cfg.max_width,
        cfg.font_size,
        cfg.text_color,
        opts.lock_wallpaper
    );

    if opts.skip_if_unchanged
        && dst_jpg.exists()
        && let Ok(prev_sig) = std::fs::read_to_string(&state_path)
        && prev_sig.trim() == state_sig
    {
        return Ok(WallpaperSyncResult {
            changed: false,
            label,
            applied_path: dst_jpg,
            rendered_font_size: cfg.font_size as f32,
        });
    }

    let tpl_clone = template_path.clone();
    let jpg_clone = dst_jpg.clone();
    let label_clone = label.clone();
    let cfg_clone = cfg.clone();
    let lock_wallpaper = opts.lock_wallpaper;

    let (rendered_font_size, applied_path) = tokio::task::spawn_blocking(move || {
        let sz = render_stamped_wallpaper(&tpl_clone, &jpg_clone, &label_clone, &cfg_clone)?;
        let applied = apply_hospital_wallpaper_for_active_user(&jpg_clone, lock_wallpaper)?;
        Ok::<(f32, PathBuf), AgentError>((sz, applied))
    })
    .await
    .map_err(|e| AgentError::Platform(format!("wallpaper task panicked: {e}")))??;

    let _ = std::fs::write(&computer_name_path, &hostname);
    let _ = std::fs::write(&state_path, &state_sig);

    Ok(WallpaperSyncResult {
        changed: true,
        label,
        applied_path,
        rendered_font_size,
    })
}

/// Blocking wrapper around `sync_and_apply_hospital_wallpaper_async` for installers and IPC threads.
pub fn sync_and_apply_hospital_wallpaper_blocking(
    opts: &WallpaperSyncOptions,
) -> Result<WallpaperSyncResult, AgentError> {
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|e| AgentError::Platform(format!("tokio runtime init failed: {e}")))?;
    rt.block_on(sync_and_apply_hospital_wallpaper_async(opts))
}
