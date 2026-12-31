//! Hospital endpoint agent services: device identity & VIP lock, WOL relay,
//! remote deployment, full hardware & network inventory, Clinical Graphite
//! privacy curtain, GPO-safe wallpaper, support tickets + SSO, and auto-updater.

pub mod deployment;
pub mod identity;
pub mod inventory;
pub mod ipc_types;
pub mod privacy_curtain;
pub mod support;
pub mod tls;
pub mod updater;
pub mod wallpaper;
pub mod win_acl;
pub mod wol;

use thiserror::Error;

#[derive(Debug, Error)]
pub enum AgentError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("HTTP error: {0}")]
    Http(#[from] reqwest::Error),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("Invalid input: {0}")]
    InvalidInput(String),
    #[error("Integrity check failed: {0}")]
    IntegrityFailed(String),
    #[error("Policy blocked: {0}")]
    PolicyBlocked(String),
    #[error("Platform error: {0}")]
    Platform(String),
}
