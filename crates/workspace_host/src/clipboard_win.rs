//! Native Win32 `CF_UNICODETEXT` clipboard read/write and sequence-number polling
//! for bidirectional viewer <-> host Cut/Copy/Paste synchronization.

pub const MAX_CLIPBOARD_BYTES: usize = 2 * 1024 * 1024;

pub fn sanitize_clipboard_text(raw: &str) -> Option<String> {
    if raw.is_empty() || raw.len() > MAX_CLIPBOARD_BYTES {
        None
    } else {
        Some(raw.to_string())
    }
}

#[cfg(windows)]
pub fn clipboard_sequence_number() -> u32 {
    use windows::Win32::System::DataExchange::GetClipboardSequenceNumber;
    unsafe { GetClipboardSequenceNumber() }
}

#[cfg(not(windows))]
pub fn clipboard_sequence_number() -> u32 {
    0
}

#[cfg(windows)]
fn open_clipboard_with_retry() -> bool {
    use windows::Win32::System::DataExchange::OpenClipboard;
    workspace_capture::win_gdi::attach_thread_to_input_desktop();
    for _ in 0..5 {
        if unsafe { OpenClipboard(None) }.is_ok() {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(15));
    }
    false
}

#[cfg(windows)]
pub fn read_clipboard_text() -> Option<String> {
    use windows::Win32::Foundation::HGLOBAL;
    use windows::Win32::System::DataExchange::{
        CloseClipboard, GetClipboardData, IsClipboardFormatAvailable,
    };
    use windows::Win32::System::Memory::{GlobalLock, GlobalSize, GlobalUnlock};

    const CF_UNICODETEXT: u32 = 13;

    if unsafe { IsClipboardFormatAvailable(CF_UNICODETEXT) }.is_err() {
        return None;
    }
    if !open_clipboard_with_retry() {
        return None;
    }

    let result = unsafe {
        let Ok(handle) = GetClipboardData(CF_UNICODETEXT) else {
            let _ = CloseClipboard();
            return None;
        };
        let hglob = HGLOBAL(handle.0);
        let ptr = GlobalLock(hglob) as *const u16;
        if ptr.is_null() {
            let _ = CloseClipboard();
            return None;
        }
        let max_u16 = (GlobalSize(hglob) / 2).min((MAX_CLIPBOARD_BYTES / 2) + 1);
        let slice = std::slice::from_raw_parts(ptr, max_u16);
        let nul_pos = slice.iter().position(|&c| c == 0).unwrap_or(slice.len());
        let text = String::from_utf16_lossy(&slice[..nul_pos]);
        let _ = GlobalUnlock(hglob);
        let _ = CloseClipboard();
        text
    };

    sanitize_clipboard_text(&result)
}

#[cfg(not(windows))]
pub fn read_clipboard_text() -> Option<String> {
    None
}

#[cfg(windows)]
pub fn write_clipboard_text(text: &str) -> Result<u32, String> {
    use windows::Win32::Foundation::{GlobalFree, HANDLE, HGLOBAL};
    use windows::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData,
    };
    use windows::Win32::System::Memory::{GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalUnlock};

    const CF_UNICODETEXT: u32 = 13;

    let clean = sanitize_clipboard_text(text)
        .ok_or_else(|| "clipboard text empty or exceeds 2MB limit".to_string())?;
    let mut wide: Vec<u16> = clean.encode_utf16().collect();
    wide.push(0);
    let byte_len = wide.len() * 2;

    let hmem: HGLOBAL = unsafe { GlobalAlloc(GMEM_MOVEABLE, byte_len) }
        .map_err(|e| format!("GlobalAlloc failed: {e}"))?;

    unsafe {
        let ptr = GlobalLock(hmem) as *mut u16;
        if ptr.is_null() {
            let _ = GlobalFree(hmem);
            return Err("GlobalLock returned null".into());
        }
        std::ptr::copy_nonoverlapping(wide.as_ptr(), ptr, wide.len());
        let _ = GlobalUnlock(hmem);
    }

    if !open_clipboard_with_retry() {
        // Fallback once with direct OpenClipboard in case input desktop attach skipped.
        if unsafe { OpenClipboard(None) }.is_err() {
            unsafe {
                let _ = GlobalFree(hmem);
            }
            return Err("OpenClipboard failed".into());
        }
    }

    unsafe {
        let _ = EmptyClipboard();
        if let Err(e) = SetClipboardData(CF_UNICODETEXT, HANDLE(hmem.0)) {
            let _ = CloseClipboard();
            let _ = GlobalFree(hmem);
            return Err(format!("SetClipboardData failed: {e}"));
        }
        // OS now owns hmem; never call GlobalFree after SetClipboardData succeeds.
        let _ = CloseClipboard();
    }

    Ok(clipboard_sequence_number())
}

#[cfg(not(windows))]
pub fn write_clipboard_text(text: &str) -> Result<u32, String> {
    let _ = sanitize_clipboard_text(text)
        .ok_or_else(|| "clipboard text empty or exceeds 2MB limit".to_string())?;
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_clipboard_text_enforces_empty_and_size_bounds() {
        assert_eq!(sanitize_clipboard_text(""), None);
        assert_eq!(
            sanitize_clipboard_text("Bệnh viện Đa khoa Khánh Hòa"),
            Some("Bệnh viện Đa khoa Khánh Hòa".to_string())
        );
        let too_big = "a".repeat(MAX_CLIPBOARD_BYTES + 1);
        assert_eq!(sanitize_clipboard_text(&too_big), None);
    }
}
