use workspace_proto::{KeyEvent, RemoteControlKey};

/// Maps every `RemoteControlKey` variant to `(windows_virtual_key, is_extended)`.
pub fn control_key_to_vk(key: RemoteControlKey) -> Option<(u16, bool)> {
    use RemoteControlKey::*;
    Some(match key {
        Alt | Option => (0x12, false), // VK_MENU
        Backspace => (0x08, false),
        CapsLock => (0x14, false),
        Control => (0x11, false),
        Delete => (0x2E, true),
        DownArrow => (0x28, true),
        End => (0x23, true),
        Escape => (0x1B, false),
        F1 => (0x70, false),
        F2 => (0x71, false),
        F3 => (0x72, false),
        F4 => (0x73, false),
        F5 => (0x74, false),
        F6 => (0x75, false),
        F7 => (0x76, false),
        F8 => (0x77, false),
        F9 => (0x78, false),
        F10 => (0x79, false),
        F11 => (0x7A, false),
        F12 => (0x7B, false),
        Home => (0x24, true),
        LeftArrow => (0x25, true),
        Meta | LMeta => (0x5B, true), // VK_LWIN
        RMeta => (0x5C, true),
        PageDown => (0x22, true),
        PageUp => (0x21, true),
        Return => (0x0D, false),
        RightArrow => (0x27, true),
        Shift => (0x10, false),
        Space => (0x20, false),
        Tab => (0x09, false),
        UpArrow => (0x26, true),
        Numpad0 => (0x60, false),
        Numpad1 => (0x61, false),
        Numpad2 => (0x62, false),
        Numpad3 => (0x63, false),
        Numpad4 => (0x64, false),
        Numpad5 => (0x65, false),
        Numpad6 => (0x66, false),
        Numpad7 => (0x67, false),
        Numpad8 => (0x68, false),
        Numpad9 => (0x69, false),
        NumpadEnter => (0x0D, true),
        NumpadAdd => (0x6B, false),
        NumpadSubtract => (0x6D, false),
        NumpadMultiply => (0x6A, false),
        NumpadDivide => (0x6F, true),
        NumpadDecimal => (0x6E, false),
        NumLock => (0x90, true),
        ScrollLock => (0x91, false),
        PrintScreen => (0x2C, true),
        Pause => (0x13, false),
        Insert => (0x2D, true),
        LControl => (0xA2, false),
        RControl => (0xA3, true),
        LShift => (0xA0, false),
        RShift => (0xA1, false),
        LAlt => (0xA4, false),
        RAlt => (0xA5, true),
        // High-level actions handled separately by expand_shortcut / SystemAction
        Copy | Cut | Paste | SelectAll | Undo | Redo | CtrlAltDel | LockScreen => return None,
    })
}

/// Returns true when a character event should be injected via Virtual Key (`SendInput` VK)
/// rather than `KEYEVENTF_UNICODE`. Windows ignores `Win`/`Ctrl`/`Alt` shortcuts paired with
/// `KEYEVENTF_UNICODE`, so shortcut modifiers and unshifted single-codepoint keys must use VK.
pub fn should_use_vk_for_char(scanned: i16, modifiers: &[RemoteControlKey]) -> bool {
    if scanned == -1 {
        return false;
    }
    let has_shortcut_mod = modifiers.iter().any(|m| {
        matches!(
            m,
            RemoteControlKey::Control
                | RemoteControlKey::LControl
                | RemoteControlKey::RControl
                | RemoteControlKey::Alt
                | RemoteControlKey::LAlt
                | RemoteControlKey::RAlt
                | RemoteControlKey::Option
                | RemoteControlKey::Meta
                | RemoteControlKey::LMeta
                | RemoteControlKey::RMeta
        )
    });
    let shift_state = ((scanned >> 8) & 0xFF) as u8;
    has_shortcut_mod || (modifiers.is_empty() && shift_state == 0)
}

fn key_press(
    control_key: Option<RemoteControlKey>,
    chr: Option<u32>,
    modifiers: &[RemoteControlKey],
) -> KeyEvent {
    KeyEvent {
        down: true,
        press: true,
        control_key,
        chr,
        unicode: None,
        modifiers: modifiers.to_vec(),
    }
}

/// Expands all 18 WebAdmin shortcut names into concrete key events.
pub fn expand_shortcut(name: &str) -> Vec<KeyEvent> {
    use RemoteControlKey::*;
    match name.trim().to_ascii_lowercase().as_str() {
        "ctrl_shift_esc" => vec![key_press(Some(Escape), None, &[Control, Shift])],
        "win_shift_s" => vec![key_press(None, Some('s' as u32), &[Meta, Shift])],
        "win_i" => vec![key_press(None, Some('i' as u32), &[Meta])],
        "win_x" => vec![key_press(None, Some('x' as u32), &[Meta])],
        "win_v" => vec![key_press(None, Some('v' as u32), &[Meta])],
        "win_tab" => vec![key_press(Some(Tab), None, &[Meta])],
        "win_l" | "lock_screen" => vec![key_press(None, Some('l' as u32), &[Meta])],
        "win_e" => vec![key_press(None, Some('e' as u32), &[Meta])],
        "win_r" => vec![key_press(None, Some('r' as u32), &[Meta])],
        "win_d" => vec![key_press(None, Some('d' as u32), &[Meta])],
        "win" | "ctrl_esc" => vec![key_press(Some(Meta), None, &[])],
        "alt_tab" => vec![key_press(Some(Tab), None, &[Alt])],
        "alt_f4" => vec![key_press(Some(F4), None, &[Alt])],
        "ctrl_c" => vec![key_press(None, Some('c' as u32), &[Control])],
        "ctrl_v" => vec![key_press(None, Some('v' as u32), &[Control])],
        "ctrl_a" => vec![key_press(None, Some('a' as u32), &[Control])],
        "f5" => vec![key_press(Some(F5), None, &[])],
        "shutdown" | "win_x_u_u" => vec![
            key_press(None, Some('x' as u32), &[Meta]),
            key_press(None, Some('u' as u32), &[]),
            key_press(None, Some('u' as u32), &[]),
        ],
        _ => Vec::new(),
    }
}
