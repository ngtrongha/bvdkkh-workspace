use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SessionMode {
    Desktop,
    FileTransfer,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PeerRole {
    Viewer,
    Host,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum SignalingMsg {
    HostRegister {
        device_code: String,
        device_token: String,
        hostname: String,
        os: String,
        arch: String,
        agent_version: String,
        is_vip: bool,
        #[serde(default)]
        lan_ips: Vec<String>,
    },
    HostRegistered {
        device_code: String,
        server_time_unix: i64,
    },
    HostHeartbeat {
        device_code: String,
        #[serde(default)]
        lan_ips: Vec<String>,
    },
    SessionOpen {
        session_id: String,
        target_device_code: String,
        session_token: String,
        mode: SessionMode,
    },
    SessionIncoming {
        session_id: String,
        viewer_id: String,
        actor_name: String,
        mode: SessionMode,
        relay_token: String,
        auto_auth_allowed: bool,
    },
    SessionReady {
        session_id: String,
        target_device_code: String,
        relay_token: String,
        #[serde(default)]
        host_lan_ips: Vec<String>,
        auto_auth_allowed: bool,
    },
    SessionReject {
        session_id: String,
        code: String,
        message: String,
    },
    SessionClose {
        session_id: String,
        reason: String,
    },
    WebRtcOffer {
        session_id: String,
        sdp: String,
    },
    WebRtcAnswer {
        session_id: String,
        sdp: String,
    },
    WebRtcIceCandidate {
        session_id: String,
        candidate: String,
        sdp_mid: Option<String>,
        sdp_mline_index: Option<u16>,
    },
    RelayBind {
        session_id: String,
        relay_token: String,
        role: PeerRole,
    },
    RelayBound {
        session_id: String,
        role: PeerRole,
    },
    Error {
        code: String,
        message: String,
    },
}
