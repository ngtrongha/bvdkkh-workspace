use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RemoteControlKey {
    Alt,
    Backspace,
    CapsLock,
    Control,
    Delete,
    DownArrow,
    End,
    Escape,
    F1,
    F2,
    F3,
    F4,
    F5,
    F6,
    F7,
    F8,
    F9,
    F10,
    F11,
    F12,
    Home,
    LeftArrow,
    Meta,
    Option,
    PageDown,
    PageUp,
    Return,
    RightArrow,
    Shift,
    Space,
    Tab,
    UpArrow,
    Numpad0,
    Numpad1,
    Numpad2,
    Numpad3,
    Numpad4,
    Numpad5,
    Numpad6,
    Numpad7,
    Numpad8,
    Numpad9,
    NumpadEnter,
    NumpadAdd,
    NumpadSubtract,
    NumpadMultiply,
    NumpadDivide,
    NumpadDecimal,
    NumLock,
    ScrollLock,
    PrintScreen,
    Pause,
    Insert,
    LControl,
    RControl,
    LShift,
    RShift,
    LAlt,
    RAlt,
    LMeta,
    RMeta,
    Copy,
    Cut,
    Paste,
    SelectAll,
    Undo,
    Redo,
    CtrlAltDel,
    LockScreen,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MouseEvent {
    /// Bitmask: `evt_type = mask & 0x7` (0=move, 1=down, 2=up, 3=wheel);
    /// `button = mask >> 3` (1=left, 2=right, 4=middle, 8=back, 16=forward).
    pub mask: u32,
    pub x: i32,
    pub y: i32,
    #[serde(default)]
    pub modifiers: Vec<RemoteControlKey>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyEvent {
    pub down: bool,
    pub press: bool,
    pub control_key: Option<RemoteControlKey>,
    pub chr: Option<u32>,
    pub unicode: Option<String>,
    #[serde(default)]
    pub modifiers: Vec<RemoteControlKey>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum InputMsg {
    Mouse(MouseEvent),
    Key(KeyEvent),
    PasteText { text: String },
}
