use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct DisplayResolution {
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DisplayInfo {
    pub index: u32,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub name: String,
    pub scale: u32,
    #[serde(default)]
    pub resolutions: Vec<DisplayResolution>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WindowsSessionInfo {
    pub sid: u32,
    pub name: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceCapabilities {
    #[serde(default)]
    pub cpu_cores: u32,
    #[serde(default)]
    pub ram_mb: u64,
    #[serde(default)]
    pub os_major: u32,
    #[serde(default)]
    pub gpu_vendor: String,
    #[serde(default)]
    pub supported_codecs: Vec<String>,
    #[serde(default)]
    pub hw_codecs: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PeerInfo {
    pub device_code: String,
    pub username: String,
    pub hostname: String,
    pub platform: String,
    pub version: String,
    pub current_display: u32,
    pub displays: Vec<DisplayInfo>,
    #[serde(default)]
    pub windows_sessions: Vec<WindowsSessionInfo>,
    pub sas_enabled: bool,
    pub is_vip: bool,
    #[serde(default)]
    pub capabilities: Option<DeviceCapabilities>,
    #[serde(default)]
    pub active_codec: Option<String>,
    #[serde(default)]
    pub recommended_preset: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SystemActionKind {
    CtrlAltDel,
    LockScreen,
    SwitchWindowsSession,
    RestartDevice,
    ShutdownDevice,
    ElevateDirect,
    ElevateCredentials,
}

#[allow(clippy::large_enum_variant)]
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ControlMsg {
    AuthRequest {
        password: Option<String>,
        auto_auth: bool,
        ephemeral_public_key: [u8; 32],
        #[serde(default)]
        viewer_codecs: Vec<String>,
        #[serde(default)]
        viewer_hw_codecs: Vec<String>,
        #[serde(default)]
        tech_auth_proof: Option<String>,
        #[serde(default)]
        viewer_name: Option<String>,
        #[serde(default)]
        viewer_hostname: Option<String>,
        #[serde(default)]
        viewer_device_code: Option<String>,
        #[serde(default)]
        session_mode: Option<String>,
    },
    AuthResult {
        success: bool,
        error: Option<String>,
        peer_info: Option<PeerInfo>,
        ephemeral_public_key: Option<[u8; 32]>,
    },
    VideoAck {
        timestamp_us: u64,
    },
    RefreshVideo {
        display_index: Option<u32>,
    },
    SetQuality {
        quality: String,
        custom_quality: Option<u8>,
        fps: Option<u8>,
        #[serde(default)]
        adaptive_bitrate: Option<bool>,
        #[serde(default)]
        max_width: Option<u32>,
        #[serde(default)]
        codec: Option<String>,
    },
    CodecStatus {
        active_codec: String,
        hardware_accelerated: bool,
        auto_preset: String,
    },
    SwitchDisplay {
        display_index: u32,
    },
    ChangeResolution {
        width: u32,
        height: u32,
        display_index: Option<u32>,
    },
    DisplaysUpdated {
        current_display: u32,
        displays: Vec<DisplayInfo>,
    },
    ToggleOption {
        name: String,
        value: bool,
    },
    SystemAction {
        action: SystemActionKind,
        windows_sid: Option<u32>,
        username: Option<String>,
        password: Option<String>,
    },
    ElevationResponse {
        status: String,
    },
    BackNotification {
        block_input_state: Option<bool>,
        privacy_mode_state: Option<bool>,
        uac_active: Option<bool>,
        foreground_elevated: Option<bool>,
        details: Option<String>,
    },
    ClipboardSync {
        text: String,
        compressed: bool,
    },
    ChatMessage {
        sender: String,
        text: String,
        timestamp_ms: i64,
    },
    WhiteboardStroke {
        stroke_id: String,
        color_argb: u32,
        width: f32,
        points: Vec<[f32; 2]>,
        clear_all: bool,
    },
}
