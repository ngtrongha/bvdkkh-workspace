use crate::{
    BVDKKH_INPUT_EXTRA_INFO, InputError, InputInjector, control_key_to_vk,
    decode_wts_session_locked, normalize_virtual_coords,
};
use std::ffi::c_void;
use std::mem::size_of;
use windows::Win32::Foundation::{BOOL, FreeLibrary};
use windows::Win32::System::LibraryLoader::{
    GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};
use windows::Win32::System::RemoteDesktop::{
    WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTS_SESSION_INFOW, WTSEnumerateSessionsW,
    WTSFreeMemory, WTSQuerySessionInformationW,
};
use windows::Win32::System::Shutdown::LockWorkStation;
use windows::Win32::System::StationsAndDesktops::{
    CloseDesktop, DESKTOP_ACCESS_FLAGS, DESKTOP_CONTROL_FLAGS, OpenInputDesktop, SetThreadDesktop,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYEVENTF_EXTENDEDKEY,
    KEYEVENTF_KEYUP, KEYEVENTF_UNICODE, MAPVK_VK_TO_VSC, MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL,
    MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP,
    MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK,
    MOUSEEVENTF_WHEEL, MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, MOUSEINPUT, MapVirtualKeyW, SendInput,
    VIRTUAL_KEY, VkKeyScanW,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GetSystemMetrics, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
};
use windows::core::w;
use workspace_proto::{KeyEvent, MouseEvent, RemoteControlKey, WindowsSessionInfo};

#[derive(Default)]
pub struct WindowsInputInjector;

impl WindowsInputInjector {
    pub fn new() -> Self {
        Self
    }

    fn attach_input_desktop() {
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

    fn send_inputs(inputs: &[INPUT]) -> Result<(), InputError> {
        if inputs.is_empty() {
            return Ok(());
        }
        let mut sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
        if sent == 0 {
            Self::attach_input_desktop();
            sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
        }
        if sent == 0 {
            return Err(InputError::Platform("SendInput returned 0".into()));
        }
        Ok(())
    }

    fn make_vk_input(vk: u16, extended: bool, key_up: bool) -> INPUT {
        let mut flags = Default::default();
        if extended {
            flags |= KEYEVENTF_EXTENDEDKEY;
        }
        if key_up {
            flags |= KEYEVENTF_KEYUP;
        }
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: VIRTUAL_KEY(vk),
                    wScan: unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) as u16 },
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: BVDKKH_INPUT_EXTRA_INFO,
                },
            },
        }
    }

    fn make_unicode_input(code_unit: u16, key_up: bool) -> INPUT {
        let mut flags = KEYEVENTF_UNICODE;
        if key_up {
            flags |= KEYEVENTF_KEYUP;
        }
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: VIRTUAL_KEY(0),
                    wScan: code_unit,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: BVDKKH_INPUT_EXTRA_INFO,
                },
            },
        }
    }
}

impl InputInjector for WindowsInputInjector {
    fn inject_mouse(&mut self, evt: &MouseEvent) -> Result<(), InputError> {
        let evt_type = evt.mask & 0x7;
        let button = evt.mask >> 3;

        let vx = unsafe { GetSystemMetrics(SM_XVIRTUALSCREEN) };
        let vy = unsafe { GetSystemMetrics(SM_YVIRTUALSCREEN) };
        let vw = unsafe { GetSystemMetrics(SM_CXVIRTUALSCREEN) };
        let vh = unsafe { GetSystemMetrics(SM_CYVIRTUALSCREEN) };
        let (ax, ay) = normalize_virtual_coords(evt.x, evt.y, vx, vy, vw, vh);

        let mut flags = MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
        let mut mouse_data: u32 = 0;

        match evt_type {
            0 => flags |= MOUSEEVENTF_MOVE,
            1 => {
                flags |= MOUSEEVENTF_MOVE;
                match button {
                    1 => flags |= MOUSEEVENTF_LEFTDOWN,
                    2 => flags |= MOUSEEVENTF_RIGHTDOWN,
                    4 => flags |= MOUSEEVENTF_MIDDLEDOWN,
                    8 => {
                        flags |= MOUSEEVENTF_XDOWN;
                        mouse_data = 1;
                    }
                    16 => {
                        flags |= MOUSEEVENTF_XDOWN;
                        mouse_data = 2;
                    }
                    _ => {}
                }
            }
            2 => {
                flags |= MOUSEEVENTF_MOVE;
                match button {
                    1 => flags |= MOUSEEVENTF_LEFTUP,
                    2 => flags |= MOUSEEVENTF_RIGHTUP,
                    4 => flags |= MOUSEEVENTF_MIDDLEUP,
                    8 => {
                        flags |= MOUSEEVENTF_XUP;
                        mouse_data = 1;
                    }
                    16 => {
                        flags |= MOUSEEVENTF_XUP;
                        mouse_data = 2;
                    }
                    _ => {}
                }
            }
            3 => {
                if evt.y != 0 {
                    flags |= MOUSEEVENTF_WHEEL;
                    mouse_data = (evt.y * 120) as u32;
                } else if evt.x != 0 {
                    flags |= MOUSEEVENTF_HWHEEL;
                    mouse_data = (evt.x * 120) as u32;
                }
            }
            _ => return Ok(()),
        }

        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: ax,
                    dy: ay,
                    mouseData: mouse_data,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: BVDKKH_INPUT_EXTRA_INFO,
                },
            },
        };
        Self::send_inputs(&[input])
    }

    fn inject_key(&mut self, evt: &KeyEvent) -> Result<(), InputError> {
        let mut seq: Vec<INPUT> = Vec::new();
        let mod_vks: Vec<(u16, bool)> = evt
            .modifiers
            .iter()
            .filter_map(|m| control_key_to_vk(*m))
            .collect();

        if evt.down {
            for &(vk, ext) in &mod_vks {
                seq.push(Self::make_vk_input(vk, ext, false));
            }
        }

        if let Some(ck) = evt.control_key {
            match ck {
                RemoteControlKey::CtrlAltDel => return self.send_ctrl_alt_del(),
                RemoteControlKey::LockScreen => return self.lock_workstation(),
                _ => {
                    if let Some((vk, ext)) = control_key_to_vk(ck) {
                        if evt.down {
                            seq.push(Self::make_vk_input(vk, ext, false));
                        }
                        if evt.press || !evt.down {
                            seq.push(Self::make_vk_input(vk, ext, true));
                        }
                    }
                }
            }
        } else if let Some(ch_u32) = evt.chr
            && let Some(ch) = char::from_u32(ch_u32)
        {
            let mut utf16 = [0u16; 2];
            let units = ch.encode_utf16(&mut utf16);
            let scanned = unsafe { VkKeyScanW(units[0]) };
            if units.len() == 1 && crate::should_use_vk_for_char(scanned, &evt.modifiers) {
                let vk = (scanned & 0xFF) as u16;
                if evt.down {
                    seq.push(Self::make_vk_input(vk, false, false));
                }
                if evt.press || !evt.down {
                    seq.push(Self::make_vk_input(vk, false, true));
                }
            } else {
                for &u in units.iter() {
                    if evt.down {
                        seq.push(Self::make_unicode_input(u, false));
                    }
                    if evt.press || !evt.down {
                        seq.push(Self::make_unicode_input(u, true));
                    }
                }
            }
        }

        if evt.down && evt.press {
            for &(vk, ext) in mod_vks.iter().rev() {
                seq.push(Self::make_vk_input(vk, ext, true));
            }
        }

        Self::send_inputs(&seq)
    }

    fn inject_paste_text(&mut self, text: &str) -> Result<(), InputError> {
        let mut seq = Vec::new();
        for u in text.encode_utf16() {
            seq.push(Self::make_unicode_input(u, false));
            seq.push(Self::make_unicode_input(u, true));
        }
        Self::send_inputs(&seq)
    }

    fn send_ctrl_alt_del(&self) -> Result<(), InputError> {
        unsafe {
            let module = LoadLibraryExW(w!("sas.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32)
                .map_err(|e| InputError::Platform(format!("LoadLibraryExW(sas.dll): {e}")))?;
            let proc = GetProcAddress(module, windows::core::s!("SendSAS"));
            if let Some(p) = proc {
                let send_sas: unsafe extern "system" fn(BOOL) = std::mem::transmute(p);
                send_sas(BOOL(0)); // AsUser = FALSE (service context)
            }
            let _ = FreeLibrary(module);
        }
        Ok(())
    }

    fn lock_workstation(&self) -> Result<(), InputError> {
        unsafe {
            LockWorkStation().map_err(|e| InputError::Platform(format!("LockWorkStation: {e}")))
        }
    }

    fn enumerate_sessions(&self) -> Result<Vec<WindowsSessionInfo>, InputError> {
        unsafe {
            let mut ptr: *mut WTS_SESSION_INFOW = std::ptr::null_mut();
            let mut count: u32 = 0;
            WTSEnumerateSessionsW(WTS_CURRENT_SERVER_HANDLE, 0, 1, &mut ptr, &mut count)
                .map_err(|e| InputError::Platform(format!("WTSEnumerateSessionsW: {e}")))?;
            let slice = std::slice::from_raw_parts(ptr, count as usize);
            let mut out = Vec::with_capacity(slice.len());
            for item in slice {
                let name = item.pWinStationName.to_string().unwrap_or_default();
                out.push(WindowsSessionInfo {
                    sid: item.SessionId,
                    name,
                });
            }
            WTSFreeMemory(ptr as *mut c_void);
            Ok(out)
        }
    }

    fn is_session_locked(&self) -> bool {
        use windows::Win32::System::RemoteDesktop::{WTSINFOEXW, WTSSessionInfoEx};
        unsafe {
            let mut buf: *mut u16 = std::ptr::null_mut();
            let mut bytes: u32 = 0;
            let ok = WTSQuerySessionInformationW(
                WTS_CURRENT_SERVER_HANDLE,
                WTS_CURRENT_SESSION,
                WTSSessionInfoEx,
                &mut buf as *mut _ as *mut _,
                &mut bytes,
            )
            .is_ok();
            if !ok || buf.is_null() {
                return false;
            }
            let info = &*(buf as *const WTSINFOEXW);
            let flags = info.Data.WTSInfoExLevel1.SessionFlags;
            WTSFreeMemory(buf as *mut c_void);
            decode_wts_session_locked(flags as u32, is_win8_or_greater())
        }
    }
}

fn is_win8_or_greater() -> bool {
    use windows::Win32::System::SystemInformation::{GetVersionExW, OSVERSIONINFOW};
    unsafe {
        let mut info = OSVERSIONINFOW {
            dwOSVersionInfoSize: size_of::<OSVERSIONINFOW>() as u32,
            ..Default::default()
        };
        if GetVersionExW(&mut info).is_ok() {
            (info.dwMajorVersion > 6) || (info.dwMajorVersion == 6 && info.dwMinorVersion >= 2)
        } else {
            true
        }
    }
}
