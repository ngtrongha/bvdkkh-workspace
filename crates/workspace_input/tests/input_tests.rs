use workspace_input::{
    control_key_to_vk, decode_wts_session_locked, expand_shortcut, normalize_virtual_coords,
    should_use_vk_for_char,
};
use workspace_proto::RemoteControlKey;

#[test]
fn all_control_keys_and_shortcuts_map_cleanly() {
    assert_eq!(control_key_to_vk(RemoteControlKey::F8), Some((0x77, false)));
    assert_eq!(
        control_key_to_vk(RemoteControlKey::Delete),
        Some((0x2E, true))
    );
    assert_eq!(
        control_key_to_vk(RemoteControlKey::RControl),
        Some((0xA3, true))
    );
    assert!(control_key_to_vk(RemoteControlKey::CtrlAltDel).is_none());

    let cad = expand_shortcut("ctrl_shift_esc");
    assert_eq!(cad.len(), 1);
    assert_eq!(cad[0].control_key, Some(RemoteControlKey::Escape));

    let shutdown = expand_shortcut("shutdown");
    assert_eq!(shutdown.len(), 3);

    for name in [
        "ctrl_shift_esc",
        "win_shift_s",
        "win_i",
        "win_x",
        "win_v",
        "win_tab",
        "win_l",
        "win_e",
        "win_r",
        "win_d",
        "win",
        "alt_tab",
        "alt_f4",
        "ctrl_c",
        "ctrl_v",
        "ctrl_a",
        "f5",
        "shutdown",
    ] {
        assert!(
            !expand_shortcut(name).is_empty(),
            "missing shortcut: {name}"
        );
    }
}

#[test]
fn virtual_coords_and_win7_session_lock_inversion() {
    assert_eq!(normalize_virtual_coords(0, 0, 0, 0, 1920, 1080), (0, 0));
    assert_eq!(
        normalize_virtual_coords(1919, 1079, 0, 0, 1920, 1080),
        (65535, 65535)
    );
    // Secondary monitor to the left (-1920..0)
    assert_eq!(
        normalize_virtual_coords(-1920, 0, -1920, 0, 3840, 1080),
        (0, 0)
    );

    // Win10/11: 0 = locked, 1 = unlocked
    assert!(decode_wts_session_locked(0, true));
    assert!(!decode_wts_session_locked(1, true));
    // Win7 / Server 2008 R2: inverted!
    assert!(!decode_wts_session_locked(0, false));
    assert!(decode_wts_session_locked(1, false));
}

#[test]
fn char_vk_selection_enables_win_and_ctrl_shortcuts_while_keeping_unicode() {
    assert!(should_use_vk_for_char(0x0052, &[RemoteControlKey::Meta]));
    assert!(should_use_vk_for_char(
        0x0153,
        &[RemoteControlKey::Meta, RemoteControlKey::Shift]
    ));
    assert!(should_use_vk_for_char(0x0043, &[RemoteControlKey::Control]));
    assert!(should_use_vk_for_char(0x0052, &[]));
    assert!(!should_use_vk_for_char(0x0141, &[]));
    assert!(!should_use_vk_for_char(-1, &[RemoteControlKey::Meta]));
}
