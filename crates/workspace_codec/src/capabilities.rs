//! Hardware capability probing and automatic codec / preset negotiation.

use workspace_proto::{DeviceCapabilities, VideoCodec};

/// Probes real host hardware (CPU cores, RAM, OS version, DXGI GPU vendor,
/// and Media Foundation hardware video encoders on Windows).
pub fn probe_host_capabilities() -> DeviceCapabilities {
    let cpu_cores = std::thread::available_parallelism()
        .map(|n| n.get() as u32)
        .unwrap_or(2);
    let ram_mb = probe_total_ram_mb();
    let os_major = probe_os_major();
    let gpu_vendor = probe_gpu_vendor();
    let hw_enum = probe_hw_encoders();
    let hw_codecs: Vec<String> = hw_enum
        .iter()
        .map(|c| c.as_wire_name().to_string())
        .collect();

    let mut supported_codecs = vec!["h264".to_string()];
    for name in &hw_codecs {
        if !supported_codecs.contains(name) {
            supported_codecs.push(name.clone());
        }
    }

    DeviceCapabilities {
        cpu_cores,
        ram_mb,
        os_major,
        gpu_vendor,
        supported_codecs,
        hw_codecs,
    }
}

/// Chooses the default quality preset, FPS, and max encode width from host specs.
pub fn recommend_preset(caps: &DeviceCapabilities) -> (&'static str, u8, u32) {
    if caps.cpu_cores <= 1 || (caps.ram_mb > 0 && caps.ram_mb <= 2048) {
        return ("saver", 15, 960);
    }
    if (caps.os_major > 0 && caps.os_major < 10)
        || caps.cpu_cores <= 2
        || (caps.ram_mb > 0 && caps.ram_mb <= 4096)
    {
        return ("low", 15, 1280);
    }
    if !caps.hw_codecs.is_empty() || (caps.cpu_cores >= 6 && caps.ram_mb >= 12_288) {
        return ("best", 60, 0);
    }
    ("balanced", 30, 0)
}

fn contains_codec(list: &[String], codec: VideoCodec) -> bool {
    let target = codec.as_wire_name();
    list.iter().any(|s| {
        s.trim().eq_ignore_ascii_case(target)
            || (codec == VideoCodec::H265 && s.trim().eq_ignore_ascii_case("hevc"))
    })
}

/// Negotiates `(codec, use_hardware)` from `host ∩ viewer` capabilities.
/// Always falls back safely to `(VideoCodec::H264, false)` (`OpenH264`).
pub fn negotiate_codec(
    preferred: &str,
    host: &DeviceCapabilities,
    viewer_codecs: &[String],
    _viewer_hw_codecs: &[String],
    is_wan: bool,
) -> (VideoCodec, bool) {
    let viewer_allows = |c: VideoCodec| -> bool {
        if viewer_codecs.is_empty() {
            return c == VideoCodec::H264;
        }
        contains_codec(viewer_codecs, c)
    };
    let host_has_hw = |c: VideoCodec| contains_codec(&host.hw_codecs, c);
    let host_supports =
        |c: VideoCodec| c == VideoCodec::H264 || contains_codec(&host.supported_codecs, c);

    let pref = preferred.trim().to_ascii_lowercase();
    if pref != "auto"
        && !pref.is_empty()
        && let Some(explicit) = VideoCodec::from_wire_name(&pref)
        && host_supports(explicit)
        && viewer_allows(explicit)
    {
        return (explicit, host_has_hw(explicit));
    }

    // Automatic selection based on OS, hardware encoders, and network class.
    if host.os_major > 0 && host.os_major < 10 {
        return (VideoCodec::H264, host_has_hw(VideoCodec::H264));
    }

    let order: &[VideoCodec] = if is_wan {
        &[
            VideoCodec::Av1,
            VideoCodec::H265,
            VideoCodec::Vp9,
            VideoCodec::H264,
        ]
    } else {
        &[
            VideoCodec::H264,
            VideoCodec::H265,
            VideoCodec::Av1,
            VideoCodec::Vp9,
        ]
    };

    for &codec in order {
        if host_has_hw(codec) && viewer_allows(codec) {
            return (codec, true);
        }
    }

    (VideoCodec::H264, false)
}

#[cfg(windows)]
fn probe_total_ram_mb() -> u64 {
    use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
    unsafe {
        let mut status = MEMORYSTATUSEX {
            dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32,
            ..Default::default()
        };
        if GlobalMemoryStatusEx(&mut status).is_ok() {
            status.ullTotalPhys / (1024 * 1024)
        } else {
            0
        }
    }
}

#[cfg(not(windows))]
fn probe_total_ram_mb() -> u64 {
    let Ok(meminfo) = std::fs::read_to_string("/proc/meminfo") else {
        return 0;
    };
    for line in meminfo.lines() {
        if let Some(rest) = line.strip_prefix("MemTotal:") {
            if let Some(kb_str) = rest.split_whitespace().next() {
                if let Ok(kb) = kb_str.parse::<u64>() {
                    return kb / 1024;
                }
            }
        }
    }
    0
}

#[cfg(windows)]
fn probe_os_major() -> u32 {
    use windows::Win32::System::LibraryLoader::{GetModuleHandleA, GetProcAddress};
    use windows::core::s;

    #[repr(C)]
    struct OsVersionInfoW {
        dw_os_version_info_size: u32,
        dw_major_version: u32,
        dw_minor_version: u32,
        dw_build_number: u32,
        dw_platform_id: u32,
        sz_csd_version: [u16; 128],
    }

    type RtlGetVersionFn = unsafe extern "system" fn(*mut OsVersionInfoW) -> i32;

    unsafe {
        let Ok(ntdll) = GetModuleHandleA(s!("ntdll.dll")) else {
            return 10;
        };
        let Some(proc) = GetProcAddress(ntdll, s!("RtlGetVersion")) else {
            return 10;
        };
        let rtl_get_version: RtlGetVersionFn = std::mem::transmute(proc);
        let mut info = OsVersionInfoW {
            dw_os_version_info_size: std::mem::size_of::<OsVersionInfoW>() as u32,
            dw_major_version: 0,
            dw_minor_version: 0,
            dw_build_number: 0,
            dw_platform_id: 0,
            sz_csd_version: [0; 128],
        };
        if rtl_get_version(&mut info) == 0 && info.dw_major_version > 0 {
            info.dw_major_version
        } else {
            10
        }
    }
}

#[cfg(not(windows))]
fn probe_os_major() -> u32 {
    10
}

#[cfg(windows)]
fn probe_gpu_vendor() -> String {
    use windows::Win32::Graphics::Dxgi::{CreateDXGIFactory1, IDXGIFactory1};
    unsafe {
        let Ok(factory) = CreateDXGIFactory1::<IDXGIFactory1>() else {
            return "none".to_string();
        };
        let Ok(adapter) = factory.EnumAdapters1(0) else {
            return "none".to_string();
        };
        let Ok(desc) = adapter.GetDesc1() else {
            return "none".to_string();
        };
        match desc.VendorId {
            0x10DE => "nvidia".to_string(),
            0x8086 => "intel".to_string(),
            0x1002 | 0x1022 => "amd".to_string(),
            0x1414 => "software".to_string(),
            _ => "other".to_string(),
        }
    }
}

#[cfg(not(windows))]
fn probe_gpu_vendor() -> String {
    "software".to_string()
}

#[cfg(windows)]
fn probe_hw_encoders() -> Vec<VideoCodec> {
    crate::win_mf::probe_mf_hw_codecs()
}

#[cfg(not(windows))]
fn probe_hw_encoders() -> Vec<VideoCodec> {
    Vec::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recommend_preset_matches_hardware_tiers() {
        let weak = DeviceCapabilities {
            cpu_cores: 2,
            ram_mb: 3072,
            os_major: 6,
            gpu_vendor: "intel".into(),
            supported_codecs: vec!["h264".into()],
            hw_codecs: vec![],
        };
        assert_eq!(recommend_preset(&weak), ("low", 15, 1280));

        let ultra_weak = DeviceCapabilities {
            cpu_cores: 1,
            ram_mb: 2048,
            os_major: 6,
            gpu_vendor: "software".into(),
            supported_codecs: vec!["h264".into()],
            hw_codecs: vec![],
        };
        assert_eq!(recommend_preset(&ultra_weak), ("saver", 15, 960));

        let office = DeviceCapabilities {
            cpu_cores: 4,
            ram_mb: 8192,
            os_major: 10,
            gpu_vendor: "intel".into(),
            supported_codecs: vec!["h264".into()],
            hw_codecs: vec![],
        };
        assert_eq!(recommend_preset(&office), ("balanced", 30, 0));

        let gpu = DeviceCapabilities {
            cpu_cores: 8,
            ram_mb: 16384,
            os_major: 10,
            gpu_vendor: "nvidia".into(),
            supported_codecs: vec!["h264".into(), "h265".into(), "av1".into()],
            hw_codecs: vec!["h264".into(), "h265".into(), "av1".into()],
        };
        assert_eq!(recommend_preset(&gpu), ("best", 60, 0));
    }

    #[test]
    fn negotiate_codec_respects_intersection_and_wan_preference() {
        let host = DeviceCapabilities {
            cpu_cores: 8,
            ram_mb: 16384,
            os_major: 10,
            gpu_vendor: "nvidia".into(),
            supported_codecs: vec!["h264".into(), "h265".into(), "av1".into()],
            hw_codecs: vec!["h264".into(), "h265".into(), "av1".into()],
        };
        let viewer_all = vec!["h264".into(), "h265".into(), "av1".into()];
        let viewer_h264_only = vec!["h264".into()];

        assert_eq!(
            negotiate_codec("auto", &host, &viewer_all, &[], true),
            (VideoCodec::Av1, true)
        );
        assert_eq!(
            negotiate_codec("auto", &host, &viewer_all, &[], false),
            (VideoCodec::H264, true)
        );
        assert_eq!(
            negotiate_codec("h265", &host, &viewer_all, &[], false),
            (VideoCodec::H265, true)
        );
        // Never send unsupported H.265/AV1 to a viewer that only supports H.264.
        assert_eq!(
            negotiate_codec("h265", &host, &viewer_h264_only, &[], true),
            (VideoCodec::H264, true)
        );
        assert_eq!(
            negotiate_codec("auto", &host, &[], &[], true),
            (VideoCodec::H264, true)
        );

        let win7_host = DeviceCapabilities {
            cpu_cores: 4,
            ram_mb: 8192,
            os_major: 6,
            gpu_vendor: "intel".into(),
            supported_codecs: vec!["h264".into()],
            hw_codecs: vec![],
        };
        assert_eq!(
            negotiate_codec("auto", &win7_host, &viewer_all, &[], true),
            (VideoCodec::H264, false)
        );
    }
}
