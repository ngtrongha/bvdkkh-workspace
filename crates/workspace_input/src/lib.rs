//! Clean-room input injection, shortcut expansion, SAS (Ctrl+Alt+Del),
//! and WTS session management for BVDKKH-Remote.

pub mod keymap;
#[cfg(windows)]
pub mod win_input;

pub use keymap::*;

use thiserror::Error;
use workspace_proto::{KeyEvent, MouseEvent, WindowsSessionInfo};

/// Extra info tag stamped on injected Win32 `SendInput` events so the
/// Privacy Curtain's low-level input hook lets remote technician input through
/// while blocking local physical keyboard/mouse input.
pub const BVDKKH_INPUT_EXTRA_INFO: usize = 0x4256_444B; // "BVDK"

#[derive(Debug, Error)]
pub enum InputError {
    #[error("platform input error: {0}")]
    Platform(String),
    #[error("unsupported action: {0}")]
    Unsupported(String),
}

pub trait InputInjector: Send {
    fn inject_mouse(&mut self, evt: &MouseEvent) -> Result<(), InputError>;
    fn inject_key(&mut self, evt: &KeyEvent) -> Result<(), InputError>;
    fn inject_paste_text(&mut self, text: &str) -> Result<(), InputError>;
    fn send_ctrl_alt_del(&self) -> Result<(), InputError>;
    fn lock_workstation(&self) -> Result<(), InputError>;
    fn enumerate_sessions(&self) -> Result<Vec<WindowsSessionInfo>, InputError>;
    fn is_session_locked(&self) -> bool;
}

/// Normalizes `(x, y)` in virtual desktop pixel coordinates to Win32 `MOUSEEVENTF_ABSOLUTE`
/// `[0..=65535]` range.
pub fn normalize_virtual_coords(x: i32, y: i32, vx: i32, vy: i32, vw: i32, vh: i32) -> (i32, i32) {
    let w = vw.max(1) as i64;
    let h = vh.max(1) as i64;
    let nx = (((x as i64 - vx as i64) * 65_535) / (w - 1).max(1)).clamp(0, 65_535) as i32;
    let ny = (((y as i64 - vy as i64) * 65_535) / (h - 1).max(1)).clamp(0, 65_535) as i32;
    (nx, ny)
}

/// Decodes WTS session lock state, accounting for Windows 7 / Server 2008 R2
/// where `WTS_SESSIONSTATE_LOCK` (0) and `WTS_SESSIONSTATE_UNLOCK` (1) are inverted
/// compared to Windows 8+.
pub fn decode_wts_session_locked(session_flags: u32, is_win8_or_later: bool) -> bool {
    if is_win8_or_later {
        session_flags == 0 // WTS_SESSIONSTATE_LOCK
    } else {
        session_flags == 1 // Inverted on Win7 / 2008 R2
    }
}
