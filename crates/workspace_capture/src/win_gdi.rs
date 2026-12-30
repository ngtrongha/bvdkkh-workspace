use crate::{
    CaptureError, CapturedFrame, DisplayMonitor, ScreenCapturer, fnv1a_frame_hash,
    normalize_display_modes, now_timestamp_us,
};
use std::mem::size_of;
use windows::Win32::Foundation::{BOOL, LPARAM, RECT};
use windows::Win32::Graphics::Gdi::{
    BI_RGB, BITMAPINFO, BITMAPINFOHEADER, BitBlt, CAPTUREBLT, CDS_TEST, CDS_TYPE,
    ChangeDisplaySettingsExW, CreateCompatibleBitmap, CreateCompatibleDC, DEVMODEW, DIB_RGB_COLORS,
    DISP_CHANGE_SUCCESSFUL, DeleteDC, DeleteObject, ENUM_CURRENT_SETTINGS,
    ENUM_DISPLAY_SETTINGS_MODE, EnumDisplayMonitors, EnumDisplaySettingsW, GetDC, GetDIBits,
    GetMonitorInfoW, HDC, HMONITOR, MONITORINFOEXW, ReleaseDC, SRCCOPY, SelectObject,
};
use windows::Win32::System::StationsAndDesktops::{
    CloseDesktop, DESKTOP_ACCESS_FLAGS, DESKTOP_CONTROL_FLAGS, OpenInputDesktop, SetThreadDesktop,
};
use windows::core::PCWSTR;

unsafe extern "system" fn enum_monitor_cb(
    hmon: HMONITOR,
    _hdc: HDC,
    _rect: *mut RECT,
    lparam: LPARAM,
) -> BOOL {
    unsafe {
        let list = &mut *(lparam.0 as *mut Vec<DisplayMonitor>);
        let mut info = MONITORINFOEXW::default();
        info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
        if GetMonitorInfoW(hmon, &mut info as *mut _ as *mut _).as_bool() {
            let rc = info.monitorInfo.rcMonitor;
            let width = (rc.right - rc.left).max(0) as u32;
            let height = (rc.bottom - rc.top).max(0) as u32;
            let name_len = info
                .szDevice
                .iter()
                .position(|&c| c == 0)
                .unwrap_or(info.szDevice.len());
            let name = String::from_utf16_lossy(&info.szDevice[..name_len]);
            let idx = list.len() as u32;
            list.push(DisplayMonitor {
                index: idx,
                x: rc.left,
                y: rc.top,
                width,
                height,
                name,
                is_primary: (info.monitorInfo.dwFlags & 1) != 0,
                scale_percent: 100,
                supported_modes: Vec::new(),
            });
        }
        BOOL(1)
    }
}

/// Attaches the calling thread to the current interactive input desktop
/// (e.g. Default, Winlogon, or UAC secure desktop) when running as a Session 1 SYSTEM host.
pub fn attach_thread_to_input_desktop() {
    unsafe {
        if let Ok(desk) = OpenInputDesktop(
            DESKTOP_CONTROL_FLAGS(0),
            false,
            DESKTOP_ACCESS_FLAGS(0x0200_0000),
        ) {
            let _ = SetThreadDesktop(desk);
            let _ = CloseDesktop(desk);
        }
    }
}

fn device_name_wide(device_name: &str) -> Option<Vec<u16>> {
    let trimmed = device_name.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(trimmed.encode_utf16().chain(std::iter::once(0)).collect())
}

pub fn enumerate_windows_display_modes(device_name: &str, current: (u32, u32)) -> Vec<(u32, u32)> {
    let wide = device_name_wide(device_name);
    let dev_ptr = wide
        .as_ref()
        .map(|w| PCWSTR(w.as_ptr()))
        .unwrap_or_else(PCWSTR::null);
    let mut raw: Vec<(u32, u32, u32)> = Vec::new();
    let mut idx = 0u32;
    loop {
        let mut dm = DEVMODEW {
            dmSize: size_of::<DEVMODEW>() as u16,
            ..Default::default()
        };
        let ok = unsafe {
            EnumDisplaySettingsW(dev_ptr, ENUM_DISPLAY_SETTINGS_MODE(idx), &mut dm).as_bool()
        };
        if !ok {
            break;
        }
        raw.push((dm.dmPelsWidth, dm.dmPelsHeight, dm.dmBitsPerPel));
        idx = idx.saturating_add(1);
        if idx > 4096 {
            break;
        }
    }
    normalize_display_modes(&raw, current)
}

pub fn change_windows_display_resolution(
    device_name: &str,
    width: u32,
    height: u32,
) -> Result<(u32, u32), CaptureError> {
    if !(640..=7680).contains(&width) || !(480..=4320).contains(&height) {
        return Err(CaptureError::Platform(format!(
            "invalid display dimensions {width}x{height}"
        )));
    }
    attach_thread_to_input_desktop();
    let wide = device_name_wide(device_name);
    let dev_ptr = wide
        .as_ref()
        .map(|w| PCWSTR(w.as_ptr()))
        .unwrap_or_else(PCWSTR::null);

    let mut current_dm = DEVMODEW {
        dmSize: size_of::<DEVMODEW>() as u16,
        ..Default::default()
    };
    let has_current =
        unsafe { EnumDisplaySettingsW(dev_ptr, ENUM_CURRENT_SETTINGS, &mut current_dm).as_bool() };
    if !has_current {
        return Err(CaptureError::Platform(
            "failed to query current display settings".into(),
        ));
    }
    let prev = (current_dm.dmPelsWidth, current_dm.dmPelsHeight);
    let current_freq = current_dm.dmDisplayFrequency;

    let mut best_dm: Option<DEVMODEW> = None;
    let mut best_rank: (u8, u8, u32) = (0, 0, 0);
    let mut idx = 0u32;
    loop {
        let mut dm = DEVMODEW {
            dmSize: size_of::<DEVMODEW>() as u16,
            ..Default::default()
        };
        let ok = unsafe {
            EnumDisplaySettingsW(dev_ptr, ENUM_DISPLAY_SETTINGS_MODE(idx), &mut dm).as_bool()
        };
        if !ok {
            break;
        }
        if dm.dmPelsWidth == width && dm.dmPelsHeight == height {
            let bpp_score = if dm.dmBitsPerPel == 32 { 1 } else { 0 };
            let freq_match = if current_freq > 0 && dm.dmDisplayFrequency == current_freq {
                1
            } else {
                0
            };
            let rank = (bpp_score, freq_match, dm.dmDisplayFrequency);
            if best_dm.is_none() || rank > best_rank {
                best_rank = rank;
                best_dm = Some(dm);
            }
        }
        idx = idx.saturating_add(1);
        if idx > 4096 {
            break;
        }
    }

    let Some(dm) = best_dm else {
        return Err(CaptureError::Platform(format!(
            "unsupported display mode {width}x{height}"
        )));
    };

    let test_rc = unsafe { ChangeDisplaySettingsExW(dev_ptr, Some(&dm), None, CDS_TEST, None) };
    if test_rc != DISP_CHANGE_SUCCESSFUL {
        return Err(CaptureError::Platform(format!(
            "display mode {width}x{height} rejected by driver (code {})",
            test_rc.0
        )));
    }
    let apply_rc = unsafe { ChangeDisplaySettingsExW(dev_ptr, Some(&dm), None, CDS_TYPE(0), None) };
    if apply_rc != DISP_CHANGE_SUCCESSFUL {
        return Err(CaptureError::Platform(format!(
            "failed to apply display mode {width}x{height} (code {})",
            apply_rc.0
        )));
    }
    Ok(prev)
}

pub fn enumerate_windows_displays() -> Result<Vec<DisplayMonitor>, CaptureError> {
    let mut list: Vec<DisplayMonitor> = Vec::new();
    let ptr = &mut list as *mut Vec<DisplayMonitor> as isize;
    unsafe {
        let _ = EnumDisplayMonitors(HDC::default(), None, Some(enum_monitor_cb), LPARAM(ptr));
    }
    if list.is_empty() {
        attach_thread_to_input_desktop();
        let ptr2 = &mut list as *mut Vec<DisplayMonitor> as isize;
        unsafe {
            let _ = EnumDisplayMonitors(HDC::default(), None, Some(enum_monitor_cb), LPARAM(ptr2));
        }
    }
    if list.is_empty() {
        return Err(CaptureError::NoDisplays);
    }
    for mon in &mut list {
        mon.supported_modes = enumerate_windows_display_modes(&mon.name, (mon.width, mon.height));
    }
    Ok(list)
}

pub struct GdiCapturer {
    display_index: u32,
    last_hash: Option<u64>,
}

impl GdiCapturer {
    pub fn new(display_index: u32) -> Self {
        Self {
            display_index,
            last_hash: None,
        }
    }
}

impl ScreenCapturer for GdiCapturer {
    fn enumerate_displays(&self) -> Result<Vec<DisplayMonitor>, CaptureError> {
        enumerate_windows_displays()
    }

    fn select_display(&mut self, index: u32) -> Result<(), CaptureError> {
        let displays = enumerate_windows_displays()?;
        if index as usize >= displays.len() {
            return Err(CaptureError::InvalidDisplay(index));
        }
        self.display_index = index;
        self.last_hash = None;
        Ok(())
    }

    fn capture_next(&mut self, _timeout_ms: u32) -> Result<CapturedFrame, CaptureError> {
        attach_thread_to_input_desktop();
        let displays = enumerate_windows_displays()?;
        let mon = displays
            .get(self.display_index as usize)
            .ok_or(CaptureError::InvalidDisplay(self.display_index))?;
        if mon.width == 0 || mon.height == 0 {
            return Err(CaptureError::Platform("display has zero dimensions".into()));
        }

        let width = mon.width;
        let height = mon.height;
        let stride = width * 4;
        let mut bgra = vec![0u8; (stride * height) as usize];

        unsafe {
            let screen_dc = GetDC(None);
            if screen_dc.is_invalid() {
                return Err(CaptureError::Platform("GetDC failed".into()));
            }
            let mem_dc = CreateCompatibleDC(screen_dc);
            if mem_dc.is_invalid() {
                ReleaseDC(None, screen_dc);
                return Err(CaptureError::Platform("CreateCompatibleDC failed".into()));
            }
            let bmp = CreateCompatibleBitmap(screen_dc, width as i32, height as i32);
            if bmp.is_invalid() {
                let _ = DeleteDC(mem_dc);
                ReleaseDC(None, screen_dc);
                return Err(CaptureError::Platform(
                    "CreateCompatibleBitmap failed".into(),
                ));
            }

            let old = SelectObject(mem_dc, bmp);
            let ok = BitBlt(
                mem_dc,
                0,
                0,
                width as i32,
                height as i32,
                screen_dc,
                mon.x,
                mon.y,
                SRCCOPY | CAPTUREBLT,
            )
            .is_ok();

            if ok {
                let mut bi = BITMAPINFO {
                    bmiHeader: BITMAPINFOHEADER {
                        biSize: size_of::<BITMAPINFOHEADER>() as u32,
                        biWidth: width as i32,
                        biHeight: -(height as i32), // top-down BGRA
                        biPlanes: 1,
                        biBitCount: 32,
                        biCompression: BI_RGB.0,
                        ..Default::default()
                    },
                    ..Default::default()
                };
                let scanlines = GetDIBits(
                    mem_dc,
                    bmp,
                    0,
                    height,
                    Some(bgra.as_mut_ptr() as *mut _),
                    &mut bi,
                    DIB_RGB_COLORS,
                );
                if scanlines == 0 {
                    SelectObject(mem_dc, old);
                    let _ = DeleteObject(bmp);
                    let _ = DeleteDC(mem_dc);
                    ReleaseDC(None, screen_dc);
                    return Err(CaptureError::Platform("GetDIBits failed".into()));
                }
            }

            SelectObject(mem_dc, old);
            let _ = DeleteObject(bmp);
            let _ = DeleteDC(mem_dc);
            ReleaseDC(None, screen_dc);

            if !ok {
                return Err(CaptureError::Platform("BitBlt failed".into()));
            }
        }

        let hash = fnv1a_frame_hash(&bgra);
        let changed = self.last_hash != Some(hash);
        self.last_hash = Some(hash);

        Ok(CapturedFrame {
            width,
            height,
            stride,
            bgra,
            timestamp_us: now_timestamp_us(),
            display_index: self.display_index,
            changed,
        })
    }

    fn backend_name(&self) -> &'static str {
        "win_gdi"
    }

    fn set_resolution(
        &mut self,
        width: u32,
        height: u32,
    ) -> Result<Option<(u32, u32)>, CaptureError> {
        let displays = enumerate_windows_displays()?;
        let mon = displays
            .get(self.display_index as usize)
            .ok_or(CaptureError::InvalidDisplay(self.display_index))?;
        let prev = change_windows_display_resolution(&mon.name, width, height)?;
        self.last_hash = None;
        Ok(Some(prev))
    }
}
