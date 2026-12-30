//! Clean-room transport layer for BVDKKH Workspace (Air-Gapped LAN):
//! - LAN-only Hospital API endpoint selector (no public Internet fallback)
//! - Emergency offline LAN Direct (strict 10.0.0.0/16 fence + 12s server-offline grace)
//! - WebRTC stall fallback & 10-minute cooldown policy
//! - Host & Viewer Relay clients (TCP + WS) with X25519 + ChaCha20-Poly1305 E2EE
//! - Chunked 64 KiB File Transfer handler & anti-loop Clipboard guard

pub mod api_selector;
pub mod clipboard;
pub mod fallback;
pub mod file_transfer;
pub mod lan_direct;
pub mod relay_client;

pub use api_selector::*;
pub use clipboard::*;
pub use fallback::*;
pub use file_transfer::*;
pub use lan_direct::*;
pub use relay_client::*;

use thiserror::Error;

#[derive(Debug, Error)]
pub enum TransportError {
    #[error("protocol error: {0}")]
    Proto(#[from] workspace_proto::ProtoError),
    #[error("crypto error: {0}")]
    Crypto(#[from] workspace_crypto::CryptoError),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("websocket error: {0}")]
    WebSocket(String),
    #[error("signaling rejected ({code}): {message}")]
    Rejected { code: String, message: String },
    #[error("authentication failed: {0}")]
    AuthFailed(String),
    #[error("connection closed")]
    Closed,
}
