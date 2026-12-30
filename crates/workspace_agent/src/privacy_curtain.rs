//! Clinical Graphite (#0B0F19) Privacy Curtain with OS overlay,
//! WDA_EXCLUDEFROMCAPTURE (Windows 10/11), PIN / F8 / Ctrl+Alt+H unlock,
//! and Windows low-level input lock allowing only injected remote input.

#[cfg(windows)]
use std::sync::Arc;
#[cfg(windows)]
use std::sync::atomic::AtomicBool;

pub const CLINICAL_GRAPHITE_BG_RGB: u32 = 0x0B0F19;
pub const CLINICAL_TEAL_ACCENT_RGB: u32 = 0x0D9488;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PrivacyCurtainState {
    pub active: bool,
    pub reason: String,
    pub unlock_pin_sha256: Option<String>,
}

pub fn hash_unlock_pin(pin: &str) -> String {
    workspace_crypto::hash_secret_pbkdf2(pin)
}

pub fn verify_unlock_pin(pin: &str, expected_hash: &str) -> bool {
    workspace_crypto::verify_secret_hash(pin, expected_hash, Some(b"bvdkkh-curtain-pin-v1:"))
}

#[cfg(windows)]
struct OverlayHandle {
    hwnd: isize,
    thread_id: u32,
    done: Arc<AtomicBool>,
    join: Option<std::thread::JoinHandle<()>>,
}

#[cfg(windows)]
impl OverlayHandle {
    fn shutdown(&mut self) {
        win32_overlay::request_close(self.hwnd, self.thread_id);
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2);
        while !self.done.load(std::sync::atomic::Ordering::Acquire)
            && std::time::Instant::now() < deadline
        {
            std::thread::sleep(std::time::Duration::from_millis(15));
        }
        if self.done.load(std::sync::atomic::Ordering::Acquire)
            && let Some(handle) = self.join.take()
        {
            let _ = handle.join();
        }
    }
}

#[cfg(windows)]
impl Drop for OverlayHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

pub struct PrivacyCurtainController {
    state: PrivacyCurtainState,
    enable_os_overlay: bool,
    #[cfg(windows)]
    overlay: Option<OverlayHandle>,
}

// SAFETY: `OverlayHandle` only stores Send primitives.
#[cfg(windows)]
unsafe impl Send for PrivacyCurtainController {}

impl Default for PrivacyCurtainController {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for PrivacyCurtainController {
    fn drop(&mut self) {
        #[cfg(windows)]
        {
            self.overlay = None;
        }
    }
}

impl PrivacyCurtainController {
    /// Creates a state-only controller (safe for unit tests without creating OS windows).
    pub fn new() -> Self {
        Self {
            state: PrivacyCurtainState::default(),
            enable_os_overlay: false,
            #[cfg(windows)]
            overlay: None,
        }
    }

    /// Creates a controller that spawns the fullscreen Win32 overlay and input lock on activate.
    pub fn with_os_overlay() -> Self {
        Self {
            state: PrivacyCurtainState::default(),
            enable_os_overlay: true,
            #[cfg(windows)]
            overlay: None,
        }
    }

    pub fn set_unlock_pin(&mut self, pin: &str) {
        if pin.trim().is_empty() {
            self.state.unlock_pin_sha256 = None;
        } else {
            self.state.unlock_pin_sha256 = Some(hash_unlock_pin(pin.trim()));
        }
        #[cfg(windows)]
        win32_overlay::set_has_pin(self.state.unlock_pin_sha256.is_some());
    }

    /// Loads a previously persisted PBKDF2 or legacy SHA-256 unlock PIN hash.
    pub fn set_unlock_pin_hash(&mut self, hash: Option<String>) {
        self.state.unlock_pin_sha256 = hash.and_then(|h| {
            let trimmed = h.trim();
            if trimmed.starts_with("pbkdf2$sha256$") && trimmed.len() <= 256 {
                Some(trimmed.to_string())
            } else if trimmed.len() == 64 && trimmed.chars().all(|c| c.is_ascii_hexdigit()) {
                Some(trimmed.to_ascii_lowercase())
            } else {
                None
            }
        });
        #[cfg(windows)]
        win32_overlay::set_has_pin(self.state.unlock_pin_sha256.is_some());
    }

    pub fn activate(&mut self, reason: &str) {
        self.state.active = true;
        self.state.reason = reason.to_string();
        if self.enable_os_overlay {
            let _ = self.activate_overlay(reason);
        }
    }

    /// Spawns the OS fullscreen Clinical Graphite overlay and low-level input lock.
    pub fn activate_overlay(&mut self, reason: &str) -> Result<(), String> {
        self.state.active = true;
        self.state.reason = reason.to_string();
        #[cfg(windows)]
        {
            if self.overlay.is_some() {
                win32_overlay::update_reason(reason);
                return Ok(());
            }
            let has_pin = self.state.unlock_pin_sha256.is_some();
            match win32_overlay::spawn_overlay(reason, has_pin) {
                Ok(handle) => {
                    self.overlay = Some(handle);
                    Ok(())
                }
                Err(err) => {
                    tracing::warn!(%err, "Privacy curtain OS overlay unavailable");
                    Err(err)
                }
            }
        }
        #[cfg(not(windows))]
        {
            let _ = reason;
            Ok(())
        }
    }

    pub fn deactivate(&mut self) {
        self.state.active = false;
        self.state.reason.clear();
        #[cfg(windows)]
        {
            if let Some(mut handle) = self.overlay.take() {
                handle.shutdown();
            }
            win32_overlay::clear_flags();
        }
    }

    /// Returns true once if the user pressed `F8` or `Ctrl+Alt+H` while the curtain is active.
    pub fn take_emergency_unlock_requested(&self) -> bool {
        #[cfg(windows)]
        {
            win32_overlay::take_unlock_requested()
        }
        #[cfg(not(windows))]
        {
            false
        }
    }

    /// Polls whether a PIN-less emergency hotkey closed the OS overlay and syncs state.
    pub fn poll_overlay_unlocked(&mut self) -> bool {
        #[cfg(windows)]
        {
            if self.state.active && win32_overlay::take_closed_by_hotkey() {
                self.deactivate();
                return true;
            }
        }
        false
    }

    pub fn is_os_overlay_active(&self) -> bool {
        #[cfg(windows)]
        {
            self.overlay.is_some()
        }
        #[cfg(not(windows))]
        {
            false
        }
    }

    /// Attempts local emergency unlock using PIN or host-local emergency hotkey (`F8` / `Ctrl+Alt+H`).
    pub fn try_emergency_unlock(&mut self, pin: Option<&str>, hotkey_triggered: bool) -> bool {
        if !self.state.active {
            return true;
        }
        if hotkey_triggered && self.state.unlock_pin_sha256.is_none() {
            self.deactivate();
            return true;
        }
        if let (Some(entered), Some(expected)) = (pin, &self.state.unlock_pin_sha256)
            && verify_unlock_pin(entered, expected)
        {
            self.deactivate();
            return true;
        }
        false
    }

    pub fn state(&self) -> &PrivacyCurtainState {
        &self.state
    }
}

#[cfg(windows)]
mod win32_overlay {
    use super::{CLINICAL_GRAPHITE_BG_RGB, CLINICAL_TEAL_ACCENT_RGB, OverlayHandle};
    use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
    use std::sync::{Arc, Mutex, OnceLock, mpsc};
    use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, RECT, WPARAM};
    use windows::Win32::Graphics::Gdi::{
        BeginPaint, CLEARTYPE_QUALITY, CLIP_DEFAULT_PRECIS, CreateFontW, CreateSolidBrush,
        DEFAULT_CHARSET, DEFAULT_PITCH, DT_CENTER, DT_WORDBREAK, DeleteObject, DrawTextW, EndPaint,
        FF_DONTCARE, FW_BOLD, FW_NORMAL, FillRect, HBRUSH, OUT_DEFAULT_PRECIS, PAINTSTRUCT,
        SelectObject, SetBkMode, SetTextColor, TRANSPARENT,
    };
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::System::Threading::GetCurrentThreadId;
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        VK_CONTROL, VK_F8, VK_LCONTROL, VK_LMENU, VK_MENU, VK_RCONTROL, VK_RMENU,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        CS_HREDRAW, CS_VREDRAW, CallNextHookEx, CreateWindowExW, DefWindowProcW, DestroyWindow,
        DispatchMessageW, GetMessageW, GetSystemMetrics, IDC_ARROW, KBDLLHOOKSTRUCT, LoadCursorW,
        MSG, MSLLHOOKSTRUCT, PostMessageW, PostQuitMessage, PostThreadMessageW, RegisterClassW,
        SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, SW_SHOW,
        SetWindowDisplayAffinity, SetWindowsHookExW, ShowWindow, TranslateMessage,
        UnhookWindowsHookEx, UnregisterClassW, WH_KEYBOARD_LL, WH_MOUSE_LL,
        WINDOW_DISPLAY_AFFINITY, WM_CLOSE, WM_DESTROY, WM_KEYDOWN, WM_KEYUP, WM_PAINT, WM_QUIT,
        WM_SYSKEYDOWN, WM_SYSKEYUP, WNDCLASSW, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
    };
    use windows::core::w;
    use workspace_input::BVDKKH_INPUT_EXTRA_INFO;

    const WDA_EXCLUDEFROMCAPTURE: WINDOW_DISPLAY_AFFINITY = WINDOW_DISPLAY_AFFINITY(0x0000_0011);
    const VK_H: u32 = 0x48;

    static OVERLAY_RUNNING: AtomicBool = AtomicBool::new(false);
    static CURTAIN_HWND: AtomicIsize = AtomicIsize::new(0);
    static CURTAIN_HAS_PIN: AtomicBool = AtomicBool::new(false);
    static CURTAIN_UNLOCK_REQUESTED: AtomicBool = AtomicBool::new(false);
    static CURTAIN_CLOSED_BY_HOTKEY: AtomicBool = AtomicBool::new(false);
    static CURTAIN_CTRL_DOWN: AtomicBool = AtomicBool::new(false);
    static CURTAIN_ALT_DOWN: AtomicBool = AtomicBool::new(false);
    static CURTAIN_REASON: OnceLock<Mutex<String>> = OnceLock::new();

    fn reason_store() -> &'static Mutex<String> {
        CURTAIN_REASON.get_or_init(|| Mutex::new(String::new()))
    }

    pub fn update_reason(reason: &str) {
        if let Ok(mut guard) = reason_store().lock() {
            *guard = reason.to_string();
        }
    }

    pub fn set_has_pin(has_pin: bool) {
        CURTAIN_HAS_PIN.store(has_pin, Ordering::Release);
    }

    pub fn take_unlock_requested() -> bool {
        CURTAIN_UNLOCK_REQUESTED.swap(false, Ordering::AcqRel)
    }

    pub fn take_closed_by_hotkey() -> bool {
        CURTAIN_CLOSED_BY_HOTKEY.swap(false, Ordering::AcqRel)
    }

    pub fn clear_flags() {
        CURTAIN_UNLOCK_REQUESTED.store(false, Ordering::Release);
        CURTAIN_CLOSED_BY_HOTKEY.store(false, Ordering::Release);
        CURTAIN_CTRL_DOWN.store(false, Ordering::Release);
        CURTAIN_ALT_DOWN.store(false, Ordering::Release);
    }

    fn rgb_to_colorref(rgb: u32) -> COLORREF {
        let r = (rgb >> 16) & 0xFF;
        let g = (rgb >> 8) & 0xFF;
        let b = rgb & 0xFF;
        COLORREF((b << 16) | (g << 8) | r)
    }

    pub fn request_close(hwnd_raw: isize, thread_id: u32) {
        unsafe {
            if hwnd_raw != 0 {
                let _ = PostMessageW(HWND(hwnd_raw as *mut _), WM_CLOSE, WPARAM(0), LPARAM(0));
            }
            if thread_id != 0 {
                let _ = PostThreadMessageW(thread_id, WM_QUIT, WPARAM(0), LPARAM(0));
            }
        }
    }

    pub fn spawn_overlay(reason: &str, has_pin: bool) -> Result<OverlayHandle, String> {
        if OVERLAY_RUNNING
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return Err("privacy curtain overlay already running".into());
        }

        update_reason(reason);
        CURTAIN_HAS_PIN.store(has_pin, Ordering::Release);
        clear_flags();

        let (ready_tx, ready_rx) = mpsc::sync_channel::<Result<(isize, u32), String>>(1);
        let done = Arc::new(AtomicBool::new(false));
        let done_thread = done.clone();

        let join = std::thread::Builder::new()
            .name("bvdkkh-privacy-curtain".into())
            .spawn(move || {
                run_overlay_thread(ready_tx);
                done_thread.store(true, Ordering::Release);
                OVERLAY_RUNNING.store(false, Ordering::Release);
            })
            .map_err(|e| {
                OVERLAY_RUNNING.store(false, Ordering::Release);
                format!("spawn privacy curtain thread: {e}")
            })?;

        match ready_rx.recv_timeout(std::time::Duration::from_secs(2)) {
            Ok(Ok((hwnd, thread_id))) => Ok(OverlayHandle {
                hwnd,
                thread_id,
                done,
                join: Some(join),
            }),
            Ok(Err(err)) => {
                let _ = join.join();
                Err(err)
            }
            Err(_) => {
                CURTAIN_HWND.store(0, Ordering::Release);
                Err("timed out creating privacy curtain window".into())
            }
        }
    }

    fn run_overlay_thread(ready_tx: mpsc::SyncSender<Result<(isize, u32), String>>) {
        unsafe {
            let class_name = w!("BVDKKHPrivacyCurtainClass");
            let hinstance = GetModuleHandleW(None).unwrap_or_default();
            let cursor = LoadCursorW(None, IDC_ARROW).unwrap_or_default();
            let wc = WNDCLASSW {
                style: CS_HREDRAW | CS_VREDRAW,
                lpfnWndProc: Some(wnd_proc),
                hInstance: hinstance.into(),
                hCursor: cursor,
                hbrBackground: HBRUSH(std::ptr::null_mut()),
                lpszClassName: class_name,
                ..Default::default()
            };
            let _ = RegisterClassW(&wc);

            let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
            let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
            let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN).max(640);
            let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN).max(480);

            let hwnd = match CreateWindowExW(
                WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
                class_name,
                w!("BVĐKKH Privacy Curtain"),
                WS_POPUP,
                vx,
                vy,
                vw,
                vh,
                None,
                None,
                hinstance,
                None,
            ) {
                Ok(h) => h,
                Err(e) => {
                    let _ = UnregisterClassW(class_name, hinstance);
                    let _ = ready_tx.send(Err(format!("CreateWindowExW failed: {e}")));
                    return;
                }
            };

            let hwnd_val = hwnd.0 as isize;
            CURTAIN_HWND.store(hwnd_val, Ordering::Release);

            // Exclude curtain from screen capture (Windows 10 2004+ / Windows 11).
            if let Err(err) = SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE) {
                tracing::warn!(%err, "WDA_EXCLUDEFROMCAPTURE unavailable on this display driver");
            }

            let _ = ShowWindow(hwnd, SW_SHOW);

            let kb_hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(kb_hook_proc), hinstance, 0).ok();
            let mouse_hook =
                SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_hook_proc), hinstance, 0).ok();

            let thread_id = GetCurrentThreadId();
            let _ = ready_tx.send(Ok((hwnd_val, thread_id)));

            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }

            if let Some(h) = kb_hook {
                let _ = UnhookWindowsHookEx(h);
            }
            if let Some(h) = mouse_hook {
                let _ = UnhookWindowsHookEx(h);
            }

            CURTAIN_HWND.store(0, Ordering::Release);
            let _ = DestroyWindow(hwnd);
            let _ = UnregisterClassW(class_name, hinstance);
        }
    }

    unsafe extern "system" fn kb_hook_proc(
        n_code: i32,
        w_param: WPARAM,
        l_param: LPARAM,
    ) -> LRESULT {
        unsafe {
            if n_code >= 0 && l_param.0 != 0 {
                let kb = &*(l_param.0 as *const KBDLLHOOKSTRUCT);
                if kb.dwExtraInfo == BVDKKH_INPUT_EXTRA_INFO {
                    return CallNextHookEx(None, n_code, w_param, l_param);
                }

                let is_down = w_param.0 as u32 == WM_KEYDOWN || w_param.0 as u32 == WM_SYSKEYDOWN;
                let is_up = w_param.0 as u32 == WM_KEYUP || w_param.0 as u32 == WM_SYSKEYUP;
                let vk = kb.vkCode;

                if vk == VK_CONTROL.0 as u32
                    || vk == VK_LCONTROL.0 as u32
                    || vk == VK_RCONTROL.0 as u32
                {
                    if is_down {
                        CURTAIN_CTRL_DOWN.store(true, Ordering::Release);
                    } else if is_up {
                        CURTAIN_CTRL_DOWN.store(false, Ordering::Release);
                    }
                }
                if vk == VK_MENU.0 as u32 || vk == VK_LMENU.0 as u32 || vk == VK_RMENU.0 as u32 {
                    if is_down {
                        CURTAIN_ALT_DOWN.store(true, Ordering::Release);
                    } else if is_up {
                        CURTAIN_ALT_DOWN.store(false, Ordering::Release);
                    }
                }

                let f8_triggered = is_down && vk == VK_F8.0 as u32;
                let ctrl_alt_h = is_down
                    && vk == VK_H
                    && CURTAIN_CTRL_DOWN.load(Ordering::Acquire)
                    && CURTAIN_ALT_DOWN.load(Ordering::Acquire);

                if f8_triggered || ctrl_alt_h {
                    CURTAIN_UNLOCK_REQUESTED.store(true, Ordering::Release);
                    if !CURTAIN_HAS_PIN.load(Ordering::Acquire) {
                        CURTAIN_CLOSED_BY_HOTKEY.store(true, Ordering::Release);
                        let hwnd_raw = CURTAIN_HWND.load(Ordering::Acquire);
                        if hwnd_raw != 0 {
                            let _ = PostMessageW(
                                HWND(hwnd_raw as *mut _),
                                WM_CLOSE,
                                WPARAM(0),
                                LPARAM(0),
                            );
                        }
                    }
                }

                return LRESULT(1);
            }
            CallNextHookEx(None, n_code, w_param, l_param)
        }
    }

    unsafe extern "system" fn mouse_hook_proc(
        n_code: i32,
        w_param: WPARAM,
        l_param: LPARAM,
    ) -> LRESULT {
        unsafe {
            if n_code >= 0 && l_param.0 != 0 {
                let ms = &*(l_param.0 as *const MSLLHOOKSTRUCT);
                if ms.dwExtraInfo == BVDKKH_INPUT_EXTRA_INFO {
                    return CallNextHookEx(None, n_code, w_param, l_param);
                }
                return LRESULT(1);
            }
            CallNextHookEx(None, n_code, w_param, l_param)
        }
    }

    unsafe extern "system" fn wnd_proc(
        hwnd: HWND,
        msg: u32,
        w_param: WPARAM,
        l_param: LPARAM,
    ) -> LRESULT {
        unsafe {
            match msg {
                WM_PAINT => {
                    paint_curtain(hwnd);
                    LRESULT(0)
                }
                WM_CLOSE => {
                    let _ = DestroyWindow(hwnd);
                    LRESULT(0)
                }
                WM_DESTROY => {
                    PostQuitMessage(0);
                    LRESULT(0)
                }
                _ => DefWindowProcW(hwnd, msg, w_param, l_param),
            }
        }
    }

    unsafe fn paint_curtain(hwnd: HWND) {
        unsafe {
            let mut ps = PAINTSTRUCT::default();
            let hdc = BeginPaint(hwnd, &mut ps);
            if hdc.is_invalid() {
                return;
            }

            let mut rc = RECT::default();
            let _ = windows::Win32::UI::WindowsAndMessaging::GetClientRect(hwnd, &mut rc);

            let bg_brush = CreateSolidBrush(rgb_to_colorref(CLINICAL_GRAPHITE_BG_RGB));
            let _ = FillRect(hdc, &rc, bg_brush);
            let _ = DeleteObject(bg_brush);

            let accent_rect = RECT {
                left: rc.left,
                top: rc.top,
                right: rc.right,
                bottom: (rc.top + 8).min(rc.bottom),
            };
            let accent_brush = CreateSolidBrush(rgb_to_colorref(CLINICAL_TEAL_ACCENT_RGB));
            let _ = FillRect(hdc, &accent_rect, accent_brush);
            let _ = DeleteObject(accent_brush);

            let _ = SetBkMode(hdc, TRANSPARENT);
            let center_y = (rc.top + rc.bottom) / 2;

            let title_font = CreateFontW(
                -30,
                0,
                0,
                0,
                FW_BOLD.0 as i32,
                0,
                0,
                0,
                DEFAULT_CHARSET.0 as u32,
                OUT_DEFAULT_PRECIS.0 as u32,
                CLIP_DEFAULT_PRECIS.0 as u32,
                CLEARTYPE_QUALITY.0 as u32,
                (DEFAULT_PITCH.0 | FF_DONTCARE.0) as u32,
                w!("Segoe UI"),
            );
            let body_font = CreateFontW(
                -18,
                0,
                0,
                0,
                FW_NORMAL.0 as i32,
                0,
                0,
                0,
                DEFAULT_CHARSET.0 as u32,
                OUT_DEFAULT_PRECIS.0 as u32,
                CLIP_DEFAULT_PRECIS.0 as u32,
                CLEARTYPE_QUALITY.0 as u32,
                (DEFAULT_PITCH.0 | FF_DONTCARE.0) as u32,
                w!("Segoe UI"),
            );

            let old_font = SelectObject(hdc, title_font);
            let _ = SetTextColor(hdc, rgb_to_colorref(0xF8FAFC));
            let mut title_wide: Vec<u16> =
                "Máy tính đang được hỗ trợ kỹ thuật — Vui lòng không thao tác"
                    .encode_utf16()
                    .collect();
            let mut title_rc = RECT {
                left: rc.left + 48,
                top: center_y - 60,
                right: rc.right - 48,
                bottom: center_y + 10,
            };
            let _ = DrawTextW(
                hdc,
                &mut title_wide,
                &mut title_rc,
                DT_CENTER | DT_WORDBREAK,
            );

            SelectObject(hdc, body_font);
            let _ = SetTextColor(hdc, rgb_to_colorref(0x94A3B8));
            let reason_text = reason_store().lock().map(|g| g.clone()).unwrap_or_default();
            let subtitle = if reason_text.trim().is_empty() {
                "Phím nóng mở khóa khẩn cấp: F8 / Ctrl+Alt+H".to_string()
            } else {
                format!("{reason_text}\nPhím nóng mở khóa khẩn cấp: F8 / Ctrl+Alt+H")
            };
            let mut sub_wide: Vec<u16> = subtitle.encode_utf16().collect();
            let mut sub_rc = RECT {
                left: rc.left + 48,
                top: center_y + 20,
                right: rc.right - 48,
                bottom: center_y + 130,
            };
            let _ = DrawTextW(hdc, &mut sub_wide, &mut sub_rc, DT_CENTER | DT_WORDBREAK);

            let bar_rc = RECT {
                left: ((rc.left + rc.right) / 2) - 90,
                top: center_y - 90,
                right: ((rc.left + rc.right) / 2) + 90,
                bottom: center_y - 84,
            };
            let bar_brush = CreateSolidBrush(rgb_to_colorref(CLINICAL_TEAL_ACCENT_RGB));
            let _ = FillRect(hdc, &bar_rc, bar_brush);
            let _ = DeleteObject(bar_brush);

            let _ = SelectObject(hdc, old_font);
            let _ = DeleteObject(title_font);
            let _ = DeleteObject(body_font);
            let _ = EndPaint(hwnd, &ps);
        }
    }
}
