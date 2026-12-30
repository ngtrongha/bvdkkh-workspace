//! Native Win32 compact non-blocking status banner for active remote sessions.
//! Forced manual click-to-accept confirmation popups are removed by design.
//! Every active session displays caller information plus an emergency `Ngắt phiên` button.

use crate::ipc::HostIpcState;
use std::sync::Arc;
use tokio::sync::watch;
use workspace_agent::ipc_types::IncomingSessionInfo;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PopupMode {
    ActiveBanner,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PopupRect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl PopupRect {
    pub const fn contains(&self, x: i32, y: i32) -> bool {
        x >= self.left && x < self.right && y >= self.top && y < self.bottom
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PopupLayout {
    pub width: i32,
    pub height: i32,
    pub accept_rect: Option<PopupRect>,
    pub reject_rect: Option<PopupRect>,
    pub disconnect_rect: Option<PopupRect>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PopupViewModel {
    pub session_id: String,
    pub mode: PopupMode,
    pub title: String,
    pub badge: String,
    pub caller_primary: String,
    pub caller_meta: String,
    pub mode_line: String,
    pub extra_count: usize,
}

pub fn compute_popup_layout(mode: PopupMode) -> PopupLayout {
    match mode {
        PopupMode::ActiveBanner => PopupLayout {
            width: 368,
            height: 152,
            accept_rect: None,
            reject_rect: None,
            disconnect_rect: Some(PopupRect {
                left: 220,
                top: 112,
                right: 352,
                bottom: 142,
            }),
        },
    }
}

pub const ACTIVE_POPUP_AUTO_HIDE: std::time::Duration = std::time::Duration::from_secs(5);

pub fn should_auto_hide_popup(_mode: PopupMode, shown_elapsed: std::time::Duration) -> bool {
    shown_elapsed >= ACTIVE_POPUP_AUTO_HIDE
}

pub fn filter_visible_popup_sessions(
    sessions: &[IncomingSessionInfo],
    dismissed_active_ids: &std::collections::HashSet<String>,
) -> Vec<IncomingSessionInfo> {
    sessions
        .iter()
        .filter(|s| s.state == "pending" || !dismissed_active_ids.contains(&s.session_id))
        .cloned()
        .collect()
}

pub fn prune_dismissed_session_ids(
    dismissed_active_ids: &mut std::collections::HashSet<String>,
    sessions: &[IncomingSessionInfo],
) {
    dismissed_active_ids.retain(|id| sessions.iter().any(|s| s.session_id == *id));
}

pub fn compute_bottom_right_origin(
    work_left: i32,
    work_top: i32,
    work_right: i32,
    work_bottom: i32,
    width: i32,
    height: i32,
) -> (i32, i32) {
    let x = (work_right - width - 16).max(work_left + 8);
    let y = (work_bottom - height - 16).max(work_top + 8);
    (x, y)
}

pub fn build_popup_view_model(
    sessions: &[IncomingSessionInfo],
    _remaining_secs: Option<u32>,
) -> Option<PopupViewModel> {
    if sessions.is_empty() {
        return None;
    }
    let chosen = &sessions[0];
    let extra_count = sessions.len().saturating_sub(1);
    let mode = PopupMode::ActiveBanner;

    let name = chosen.caller_name.trim();
    let host = chosen.caller_hostname.trim();
    let display_actor = if !name.is_empty() {
        name
    } else if !host.is_empty() {
        host
    } else {
        "KTV"
    };
    let title = format!("Đang được CNTT {display_actor} hỗ trợ");
    let badge = if chosen.is_priority {
        "Ủy quyền".to_string()
    } else {
        "Đang hỗ trợ".to_string()
    };
    let caller_primary = match (name.is_empty(), host.is_empty()) {
        (false, false) if !name.eq_ignore_ascii_case(host) => format!("{name}  ·  {host}"),
        (false, _) => name.to_string(),
        (true, false) => host.to_string(),
        (true, true) => "Người dùng từ xa".to_string(),
    };

    let mut meta_parts = Vec::new();
    let ip = chosen.peer_ip.trim();
    if !ip.is_empty() {
        meta_parts.push(format!("IP: {ip}"));
    }
    let dev_id = chosen.caller_device_code.trim();
    if !dev_id.is_empty() {
        meta_parts.push(format!("ID: {dev_id}"));
    }
    if meta_parts.is_empty() {
        meta_parts.push("Kết nối qua máy chủ trung tâm".to_string());
    }
    let caller_meta = meta_parts.join("  ·  ");

    let mode_label = if chosen.session_mode == "file_transfer" {
        "Chế độ: Truyền tệp tin"
    } else {
        "Chế độ: Điều khiển màn hình"
    };
    let auth_suffix = match chosen.auth_kind.as_str() {
        "technician" => " · Kỹ thuật viên",
        "admin_auto" => " · Quản trị viên",
        "password" => " · Mật khẩu",
        _ => "",
    };
    let mode_line = if extra_count > 0 {
        format!("{mode_label}{auth_suffix} (+{extra_count})")
    } else {
        format!("{mode_label}{auth_suffix}")
    };

    Some(PopupViewModel {
        session_id: chosen.session_id.clone(),
        mode,
        title,
        badge,
        caller_primary,
        caller_meta,
        mode_line,
        extra_count,
    })
}

#[cfg(windows)]
pub fn spawn_incoming_popup_monitor(
    ipc_state: Arc<HostIpcState>,
    shutdown_rx: watch::Receiver<bool>,
) -> std::io::Result<std::thread::JoinHandle<()>> {
    std::thread::Builder::new()
        .name("bvdkkh-incoming-popup".into())
        .spawn(move || {
            let mut dismissed_active_ids = std::collections::HashSet::new();
            while !*shutdown_rx.borrow() {
                let sessions = ipc_state.snapshot_incoming_sessions();
                prune_dismissed_session_ids(&mut dismissed_active_ids, &sessions);
                if !filter_visible_popup_sessions(&sessions, &dismissed_active_ids).is_empty() {
                    run_popup_window_until_empty(
                        &ipc_state,
                        &shutdown_rx,
                        &mut dismissed_active_ids,
                    );
                }
                std::thread::sleep(std::time::Duration::from_millis(100));
            }
        })
}

#[cfg(not(windows))]
pub fn spawn_incoming_popup_monitor(
    _ipc_state: Arc<HostIpcState>,
    _shutdown_rx: watch::Receiver<bool>,
) -> std::io::Result<std::thread::JoinHandle<()>> {
    std::thread::Builder::new()
        .name("bvdkkh-incoming-popup".into())
        .spawn(|| {})
}

#[cfg(windows)]
fn run_popup_window_until_empty(
    ipc_state: &Arc<HostIpcState>,
    shutdown_rx: &watch::Receiver<bool>,
    dismissed_active_ids: &mut std::collections::HashSet<String>,
) {
    use std::cell::RefCell;
    use std::os::windows::ffi::OsStrExt;
    use std::time::Instant;
    use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
    use windows::Win32::Graphics::Gdi::{
        BeginPaint, BitBlt, CLEARTYPE_QUALITY, CLIP_DEFAULT_PRECIS, CreateCompatibleBitmap,
        CreateCompatibleDC, CreateFontW, CreatePen, CreateRoundRectRgn, CreateSolidBrush,
        DEFAULT_CHARSET, DEFAULT_PITCH, DT_CENTER, DT_END_ELLIPSIS, DT_LEFT, DT_SINGLELINE,
        DT_VCENTER, DeleteDC, DeleteObject, DrawTextW, EndPaint, FF_DONTCARE, FW_BOLD, FW_NORMAL,
        FW_SEMIBOLD, FillRect, HBRUSH, InvalidateRect, OUT_DEFAULT_PRECIS, PAINTSTRUCT, PS_SOLID,
        RoundRect, SRCCOPY, ScreenToClient, SelectObject, SetBkMode, SetTextColor, SetWindowRgn,
        TRANSPARENT,
    };
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        TME_LEAVE, TRACKMOUSEEVENT, TrackMouseEvent,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        CS_HREDRAW, CS_VREDRAW, CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW,
        GetClientRect, GetMessageW, HTCAPTION, HTCLIENT, HWND_TOPMOST, IDC_ARROW, KillTimer,
        LoadCursorW, MSG, PostQuitMessage, RegisterClassW, SPI_GETWORKAREA, SW_SHOWNOACTIVATE,
        SWP_NOACTIVATE, SWP_SHOWWINDOW, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SetTimer,
        SetWindowPos, ShowWindow, SystemParametersInfoW, TranslateMessage, WM_DESTROY,
        WM_ERASEBKGND, WM_LBUTTONUP, WM_MOUSEMOVE, WM_NCHITTEST, WM_PAINT, WM_TIMER, WNDCLASSW,
        WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
    };
    use windows::core::w;

    const TIMER_ID: usize = 1;
    const WM_MOUSELEAVE: u32 = 0x02A3;

    #[derive(Clone, Copy, PartialEq, Eq)]
    enum HoverTarget {
        None,
        Accept,
        Reject,
        Disconnect,
    }

    struct PopupRuntime {
        ipc: Arc<HostIpcState>,
        shutdown_rx: watch::Receiver<bool>,
        vm: PopupViewModel,
        layout: PopupLayout,
        hover: HoverTarget,
        dismissed_active_ids: std::collections::HashSet<String>,
        active_shown_session_id: Option<String>,
        active_shown_at: Option<Instant>,
        tracking_leave: bool,
    }

    thread_local! {
        static POPUP_STATE: RefCell<Option<PopupRuntime>> = const { RefCell::new(None) };
    }

    const fn rgb(r: u32, g: u32, b: u32) -> COLORREF {
        COLORREF((b << 16) | (g << 8) | r)
    }

    fn to_wide(s: &str) -> Vec<u16> {
        std::ffi::OsStr::new(s).encode_wide().collect()
    }

    fn query_work_area() -> RECT {
        let mut rc = RECT {
            left: 0,
            top: 0,
            right: 1280,
            bottom: 720,
        };
        unsafe {
            let _ = SystemParametersInfoW(
                SPI_GETWORKAREA,
                0,
                Some(&mut rc as *mut RECT as *mut _),
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
            );
        }
        rc
    }

    fn hit_hover(layout: &PopupLayout, x: i32, y: i32) -> HoverTarget {
        if layout.accept_rect.is_some_and(|r| r.contains(x, y)) {
            HoverTarget::Accept
        } else if layout.reject_rect.is_some_and(|r| r.contains(x, y)) {
            HoverTarget::Reject
        } else if layout.disconnect_rect.is_some_and(|r| r.contains(x, y)) {
            HoverTarget::Disconnect
        } else {
            HoverTarget::None
        }
    }

    unsafe fn paint_popup(hwnd: HWND, rt: &PopupRuntime) {
        unsafe {
            let mut ps = PAINTSTRUCT::default();
            let hdc = BeginPaint(hwnd, &mut ps);
            if hdc.is_invalid() {
                return;
            }
            let mut rc = RECT::default();
            let _ = GetClientRect(hwnd, &mut rc);
            let w = (rc.right - rc.left).max(1);
            let h = (rc.bottom - rc.top).max(1);

            let mem_dc = CreateCompatibleDC(hdc);
            let mem_bmp = CreateCompatibleBitmap(hdc, w, h);
            let old_bmp = SelectObject(mem_dc, mem_bmp);

            // Background + border (Clinical Graphite #0F172A + #334155)
            let bg_brush = CreateSolidBrush(rgb(15, 23, 42));
            let border_pen = CreatePen(PS_SOLID, 1, rgb(51, 65, 85));
            let old_brush = SelectObject(mem_dc, bg_brush);
            let old_pen = SelectObject(mem_dc, border_pen);
            let _ = RoundRect(mem_dc, 0, 0, w, h, 14, 14);

            // Top semantic accent bar (Hospital Teal #0D9488)
            let accent_color = rgb(13, 148, 136);
            let accent_brush = CreateSolidBrush(accent_color);
            let accent_rc = RECT {
                left: 1,
                top: 1,
                right: w - 1,
                bottom: 4,
            };
            let _ = FillRect(mem_dc, &accent_rc, accent_brush);
            let _ = DeleteObject(accent_brush);

            let _ = SetBkMode(mem_dc, TRANSPARENT);
            let f_title = CreateFontW(
                -15,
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
            let f_body = CreateFontW(
                -14,
                0,
                0,
                0,
                FW_SEMIBOLD.0 as i32,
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
            let f_sub = CreateFontW(
                -12,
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

            let old_font = SelectObject(mem_dc, f_title);
            let _ = SetTextColor(mem_dc, rgb(248, 250, 252));
            let mut title_w = to_wide(&rt.vm.title);
            let mut title_rc = RECT {
                left: 16,
                top: 14,
                right: w - 118,
                bottom: 36,
            };
            let _ = DrawTextW(
                mem_dc,
                &mut title_w,
                &mut title_rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS,
            );

            // Status pill on top-right
            let pill_fill = rgb(15, 52, 54);
            let pill_brush = CreateSolidBrush(pill_fill);
            let pill_pen = CreatePen(PS_SOLID, 1, accent_color);
            SelectObject(mem_dc, pill_brush);
            SelectObject(mem_dc, pill_pen);
            let _ = RoundRect(mem_dc, w - 110, 14, w - 14, 36, 10, 10);
            SelectObject(mem_dc, f_sub);
            let _ = SetTextColor(mem_dc, accent_color);
            let mut badge_w = to_wide(&rt.vm.badge);
            let mut badge_rc = RECT {
                left: w - 110,
                top: 14,
                right: w - 14,
                bottom: 36,
            };
            let _ = DrawTextW(
                mem_dc,
                &mut badge_w,
                &mut badge_rc,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE,
            );
            SelectObject(mem_dc, bg_brush);
            SelectObject(mem_dc, border_pen);
            let _ = DeleteObject(pill_brush);
            let _ = DeleteObject(pill_pen);

            // Caller primary line
            SelectObject(mem_dc, f_body);
            let _ = SetTextColor(mem_dc, rgb(241, 245, 249));
            let mut primary_w = to_wide(&rt.vm.caller_primary);
            let mut primary_rc = RECT {
                left: 16,
                top: 46,
                right: w - 16,
                bottom: 68,
            };
            let _ = DrawTextW(
                mem_dc,
                &mut primary_w,
                &mut primary_rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS,
            );

            // Caller IP / ID meta line
            SelectObject(mem_dc, f_sub);
            let _ = SetTextColor(mem_dc, rgb(148, 163, 184));
            let mut meta_w = to_wide(&rt.vm.caller_meta);
            let mut meta_rc = RECT {
                left: 16,
                top: 72,
                right: w - 16,
                bottom: 92,
            };
            let _ = DrawTextW(
                mem_dc,
                &mut meta_w,
                &mut meta_rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS,
            );

            // Mode line
            let _ = SetTextColor(mem_dc, rgb(100, 116, 139));
            let mut mode_w = to_wide(&rt.vm.mode_line);
            let mut mode_rc = RECT {
                left: 16,
                top: 94,
                right: w - 16,
                bottom: 112,
            };
            let _ = DrawTextW(
                mem_dc,
                &mut mode_w,
                &mut mode_rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS,
            );

            // Buttons (ONLY rendered for non-priority PendingConfirm or StandardActive)
            let draw_btn =
                |r: PopupRect, label: &str, fill: COLORREF, border: COLORREF, fg: COLORREF| {
                    let b_brush = CreateSolidBrush(fill);
                    let b_pen = CreatePen(PS_SOLID, 1, border);
                    SelectObject(mem_dc, b_brush);
                    SelectObject(mem_dc, b_pen);
                    let _ = RoundRect(mem_dc, r.left, r.top, r.right, r.bottom, 8, 8);
                    SelectObject(mem_dc, f_body);
                    let _ = SetTextColor(mem_dc, fg);
                    let mut lw = to_wide(label);
                    let mut lrc = RECT {
                        left: r.left,
                        top: r.top,
                        right: r.right,
                        bottom: r.bottom,
                    };
                    let _ = DrawTextW(
                        mem_dc,
                        &mut lw,
                        &mut lrc,
                        DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                    );
                    SelectObject(mem_dc, bg_brush);
                    SelectObject(mem_dc, border_pen);
                    let _ = DeleteObject(b_brush);
                    let _ = DeleteObject(b_pen);
                };

            if let Some(r) = rt.layout.accept_rect {
                let fill = if rt.hover == HoverTarget::Accept {
                    rgb(15, 168, 154)
                } else {
                    rgb(13, 148, 136)
                };
                draw_btn(r, "Chấp nhận", fill, rgb(20, 184, 166), rgb(255, 255, 255));
            }
            if let Some(r) = rt.layout.reject_rect {
                let fill = if rt.hover == HoverTarget::Reject {
                    rgb(51, 65, 85)
                } else {
                    rgb(30, 41, 59)
                };
                draw_btn(r, "Từ chối", fill, rgb(71, 85, 105), rgb(248, 113, 113));
            }
            if let Some(r) = rt.layout.disconnect_rect {
                let fill = if rt.hover == HoverTarget::Disconnect {
                    rgb(127, 29, 29)
                } else {
                    rgb(69, 26, 26)
                };
                draw_btn(
                    r,
                    "Ngắt kết nối",
                    fill,
                    rgb(220, 38, 38),
                    rgb(254, 202, 202),
                );
            }

            let _ = BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);

            SelectObject(mem_dc, old_font);
            SelectObject(mem_dc, old_brush);
            SelectObject(mem_dc, old_pen);
            SelectObject(mem_dc, old_bmp);
            let _ = DeleteObject(f_title);
            let _ = DeleteObject(f_body);
            let _ = DeleteObject(f_sub);
            let _ = DeleteObject(bg_brush);
            let _ = DeleteObject(border_pen);
            let _ = DeleteObject(mem_bmp);
            let _ = DeleteDC(mem_dc);
            let _ = EndPaint(hwnd, &ps);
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
                WM_ERASEBKGND => LRESULT(1),
                WM_NCHITTEST => {
                    let mut pt = POINT {
                        x: (l_param.0 & 0xFFFF) as i16 as i32,
                        y: ((l_param.0 >> 16) & 0xFFFF) as i16 as i32,
                    };
                    let _ = ScreenToClient(hwnd, &mut pt);
                    let over_btn = POPUP_STATE.with(|cell| {
                        cell.borrow().as_ref().is_some_and(|rt| {
                            hit_hover(&rt.layout, pt.x, pt.y) != HoverTarget::None
                        })
                    });
                    if over_btn {
                        LRESULT(HTCLIENT as isize)
                    } else {
                        LRESULT(HTCAPTION as isize)
                    }
                }
                WM_MOUSEMOVE => {
                    let x = (l_param.0 & 0xFFFF) as i16 as i32;
                    let y = ((l_param.0 >> 16) & 0xFFFF) as i16 as i32;
                    let changed = POPUP_STATE.with(|cell| {
                        let mut borrow = cell.borrow_mut();
                        let Some(rt) = borrow.as_mut() else {
                            return false;
                        };
                        if !rt.tracking_leave {
                            let mut tme = TRACKMOUSEEVENT {
                                cbSize: std::mem::size_of::<TRACKMOUSEEVENT>() as u32,
                                dwFlags: TME_LEAVE,
                                hwndTrack: hwnd,
                                dwHoverTime: 0,
                            };
                            let _ = TrackMouseEvent(&mut tme);
                            rt.tracking_leave = true;
                        }
                        let next = hit_hover(&rt.layout, x, y);
                        if next != rt.hover {
                            rt.hover = next;
                            true
                        } else {
                            false
                        }
                    });
                    if changed {
                        let _ = InvalidateRect(hwnd, None, false);
                    }
                    LRESULT(0)
                }
                WM_MOUSELEAVE => {
                    let changed = POPUP_STATE.with(|cell| {
                        let mut borrow = cell.borrow_mut();
                        if let Some(rt) = borrow.as_mut() {
                            rt.tracking_leave = false;
                            if rt.hover != HoverTarget::None {
                                rt.hover = HoverTarget::None;
                                return true;
                            }
                        }
                        false
                    });
                    if changed {
                        let _ = InvalidateRect(hwnd, None, false);
                    }
                    LRESULT(0)
                }
                WM_LBUTTONUP => {
                    let x = (l_param.0 & 0xFFFF) as i16 as i32;
                    let y = ((l_param.0 >> 16) & 0xFFFF) as i16 as i32;
                    let action = POPUP_STATE.with(|cell| {
                        cell.borrow().as_ref().map(|rt| {
                            (
                                rt.ipc.clone(),
                                rt.vm.session_id.clone(),
                                hit_hover(&rt.layout, x, y),
                            )
                        })
                    });
                    if let Some((ipc, sid, target)) = action {
                        match target {
                            HoverTarget::Accept => {
                                let _ = ipc.decide_incoming(&sid, true);
                            }
                            HoverTarget::Reject => {
                                let _ = ipc.decide_incoming(&sid, false);
                            }
                            HoverTarget::Disconnect => {
                                let _ = ipc.disconnect_incoming(&sid);
                            }
                            HoverTarget::None => {}
                        }
                    }
                    LRESULT(0)
                }
                WM_TIMER => {
                    enum Step {
                        Close,
                        Resize(i32, i32),
                        Redraw,
                        Noop,
                    }
                    let step = POPUP_STATE.with(|cell| {
                        let mut borrow = cell.borrow_mut();
                        let Some(rt) = borrow.as_mut() else {
                            return Step::Close;
                        };
                        if *rt.shutdown_rx.borrow() {
                            return Step::Close;
                        }
                        let sessions = rt.ipc.snapshot_incoming_sessions();
                        prune_dismissed_session_ids(&mut rt.dismissed_active_ids, &sessions);
                        if rt.hover == HoverTarget::None
                            && rt
                                .active_shown_at
                                .is_some_and(|t| should_auto_hide_popup(rt.vm.mode, t.elapsed()))
                        {
                            rt.dismissed_active_ids.insert(rt.vm.session_id.clone());
                        }
                        let visible =
                            filter_visible_popup_sessions(&sessions, &rt.dismissed_active_ids);
                        if visible.is_empty() {
                            return Step::Close;
                        }
                        let Some(next_vm) = build_popup_view_model(&visible, None) else {
                            return Step::Close;
                        };
                        if rt.active_shown_session_id.as_deref()
                            != Some(next_vm.session_id.as_str())
                        {
                            rt.active_shown_session_id = Some(next_vm.session_id.clone());
                            rt.active_shown_at = Some(Instant::now());
                        }
                        let next_layout = compute_popup_layout(next_vm.mode);
                        let size_changed = next_layout.width != rt.layout.width
                            || next_layout.height != rt.layout.height;
                        let vm_changed = next_vm != rt.vm;
                        rt.vm = next_vm;
                        rt.layout = next_layout;
                        if size_changed {
                            Step::Resize(rt.layout.width, rt.layout.height)
                        } else if vm_changed {
                            Step::Redraw
                        } else {
                            Step::Noop
                        }
                    });
                    match step {
                        Step::Close => {
                            let _ = KillTimer(hwnd, TIMER_ID);
                            let _ = DestroyWindow(hwnd);
                        }
                        Step::Resize(w, h) => {
                            let wa = query_work_area();
                            let (x, y) = compute_bottom_right_origin(
                                wa.left, wa.top, wa.right, wa.bottom, w, h,
                            );
                            let _ = SetWindowPos(
                                hwnd,
                                HWND_TOPMOST,
                                x,
                                y,
                                w,
                                h,
                                SWP_NOACTIVATE | SWP_SHOWWINDOW,
                            );
                            let rgn = CreateRoundRectRgn(0, 0, w + 1, h + 1, 14, 14);
                            if !rgn.is_invalid() {
                                let _ = SetWindowRgn(hwnd, rgn, true);
                            }
                            let _ = InvalidateRect(hwnd, None, false);
                        }
                        Step::Redraw => {
                            let _ = InvalidateRect(hwnd, None, false);
                        }
                        Step::Noop => {}
                    }
                    LRESULT(0)
                }
                WM_PAINT => {
                    POPUP_STATE.with(|cell| {
                        if let Some(rt) = cell.borrow().as_ref() {
                            paint_popup(hwnd, rt);
                        }
                    });
                    LRESULT(0)
                }
                WM_DESTROY => {
                    let _ = KillTimer(hwnd, TIMER_ID);
                    PostQuitMessage(0);
                    LRESULT(0)
                }
                _ => DefWindowProcW(hwnd, msg, w_param, l_param),
            }
        }
    }

    workspace_capture::win_gdi::attach_thread_to_input_desktop();
    let sessions = ipc_state.snapshot_incoming_sessions();
    prune_dismissed_session_ids(dismissed_active_ids, &sessions);
    let visible = filter_visible_popup_sessions(&sessions, dismissed_active_ids);
    let Some(init_vm) = build_popup_view_model(&visible, Some(30)) else {
        return;
    };
    let init_layout = compute_popup_layout(init_vm.mode);
    let (active_shown_session_id, active_shown_at) =
        (Some(init_vm.session_id.clone()), Some(Instant::now()));

    POPUP_STATE.with(|cell| {
        *cell.borrow_mut() = Some(PopupRuntime {
            ipc: ipc_state.clone(),
            shutdown_rx: shutdown_rx.clone(),
            vm: init_vm,
            layout: init_layout.clone(),
            hover: HoverTarget::None,
            dismissed_active_ids: std::mem::take(dismissed_active_ids),
            active_shown_session_id,
            active_shown_at,
            tracking_leave: false,
        });
    });

    unsafe {
        let class_name = w!("BVDKKHIncomingCornerPopup");
        let hinst = GetModuleHandleW(None).unwrap_or_default();
        let cursor = LoadCursorW(None, IDC_ARROW).unwrap_or_default();
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(wnd_proc),
            hInstance: hinst.into(),
            hCursor: cursor,
            hbrBackground: HBRUSH(std::ptr::null_mut()),
            lpszClassName: class_name,
            ..Default::default()
        };
        let _ = RegisterClassW(&wc);

        let wa = query_work_area();
        let (x, y) = compute_bottom_right_origin(
            wa.left,
            wa.top,
            wa.right,
            wa.bottom,
            init_layout.width,
            init_layout.height,
        );

        let title_w = w!("BVDKKH Remote Incoming");
        let Ok(hwnd) = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name,
            title_w,
            WS_POPUP,
            x,
            y,
            init_layout.width,
            init_layout.height,
            None,
            None,
            hinst,
            None,
        ) else {
            POPUP_STATE.with(|cell| {
                if let Some(rt) = cell.borrow_mut().take() {
                    *dismissed_active_ids = rt.dismissed_active_ids;
                }
            });
            return;
        };

        let rgn = CreateRoundRectRgn(0, 0, init_layout.width + 1, init_layout.height + 1, 14, 14);
        if !rgn.is_invalid() {
            let _ = SetWindowRgn(hwnd, rgn, true);
        }
        let _ = ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        let _ = SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            x,
            y,
            init_layout.width,
            init_layout.height,
            SWP_NOACTIVATE | SWP_SHOWWINDOW,
        );
        let _ = SetTimer(hwnd, TIMER_ID, 200, None);

        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }

    POPUP_STATE.with(|cell| {
        if let Some(rt) = cell.borrow_mut().take() {
            *dismissed_active_ids = rt.dismissed_active_ids;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_session(state: &str, is_priority: bool, auth_kind: &str) -> IncomingSessionInfo {
        IncomingSessionInfo {
            session_id: format!("sess-{state}-{auth_kind}"),
            caller_name: "admin".into(),
            peer_ip: "10.0.2.251".into(),
            state: state.into(),
            allow_input: true,
            allow_clipboard: true,
            allow_file_transfer: true,
            allow_audio: true,
            chat_messages: Vec::new(),
            caller_hostname: "HA-CNTT-PC".into(),
            caller_device_code: "874995495".into(),
            session_mode: "desktop".into(),
            is_priority,
            auth_kind: auth_kind.into(),
        }
    }

    #[test]
    fn active_banner_has_no_confirm_buttons_and_keeps_emergency_disconnect() {
        let vm = build_popup_view_model(&[sample_session("active", true, "admin_auto")], None)
            .expect("vm");
        assert_eq!(vm.mode, PopupMode::ActiveBanner);
        assert!(vm.title.contains("Đang được CNTT"));
        assert!(vm.title.contains("hỗ trợ"));
        assert_eq!(vm.badge, "Ủy quyền");
        assert_eq!(vm.caller_primary, "admin  ·  HA-CNTT-PC");
        assert_eq!(vm.caller_meta, "IP: 10.0.2.251  ·  ID: 874995495");

        let layout = compute_popup_layout(vm.mode);
        assert!(layout.accept_rect.is_none());
        assert!(layout.reject_rect.is_none());
        assert!(layout.disconnect_rect.is_some());
    }

    #[test]
    fn banner_docks_bottom_right_and_auto_hides_after_5s() {
        let (x, y) = compute_bottom_right_origin(0, 0, 1920, 1040, 368, 152);
        assert_eq!(x, 1920 - 368 - 16);
        assert_eq!(y, 1040 - 152 - 16);
        assert!(!should_auto_hide_popup(
            PopupMode::ActiveBanner,
            std::time::Duration::from_secs(4)
        ));
        assert!(should_auto_hide_popup(
            PopupMode::ActiveBanner,
            ACTIVE_POPUP_AUTO_HIDE
        ));
    }

    #[test]
    fn dismissed_active_session_stays_hidden_until_removed_or_new_session_arrives() {
        let s1 = sample_session("active", true, "technician");
        let mut s2 = sample_session("active", false, "password");
        s2.session_id = "sess-active-2".into();
        let pending = sample_session("pending", false, "click_accept");

        let mut dismissed = std::collections::HashSet::new();
        dismissed.insert(s1.session_id.clone());
        // Even if a pending ID were somehow in dismissed, pending must remain visible.
        dismissed.insert(pending.session_id.clone());

        let visible =
            filter_visible_popup_sessions(&[s1.clone(), s2.clone(), pending.clone()], &dismissed);
        let visible_ids: Vec<&str> = visible.iter().map(|s| s.session_id.as_str()).collect();
        assert_eq!(
            visible_ids,
            vec!["sess-active-2", "sess-pending-click_accept"]
        );

        // Once s1 ends, pruning removes it from dismissed.
        prune_dismissed_session_ids(&mut dismissed, &[s2.clone()]);
        assert!(!dismissed.contains(&s1.session_id));
        assert!(!dismissed.contains(&pending.session_id));
    }
}
