use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use ed25519_dalek::VerifyingKey;
use std::net::SocketAddr;
use thiserror::Error;
use workspace_crypto::MIN_SECRET_LEN;

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error(
        "either ed25519_verifying_key must be configured or RELAY_SIGNING_SECRET must be at least {MIN_SECRET_LEN} bytes"
    )]
    WeakSigningSecret,
    #[error("invalid Ed25519 verifying key")]
    InvalidEd25519PublicKey,
    #[error("RELAY_INTERNAL_SECRET must not be empty")]
    EmptyInternalSecret,
    #[error("invalid socket address for {0}: {1}")]
    InvalidAddr(&'static str, String),
}

#[derive(Debug, Clone)]
pub struct RelayConfig {
    pub ws_addr: SocketAddr,
    pub tcp_signal_addr: SocketAddr,
    pub tcp_media_addr: SocketAddr,
    pub internal_addr: SocketAddr,
    pub signing_secret: Vec<u8>,
    pub ed25519_verifying_key: Option<[u8; 32]>,
    pub internal_secret: String,
    pub max_queue_frames: usize,
    pub session_idle_secs: u64,
    pub host_timeout_secs: u64,
}

impl RelayConfig {
    pub fn from_env() -> Result<Self, ConfigError> {
        let ws_addr = parse_addr("BVDKKH_RELAY_WS_ADDR", "0.0.0.0:21128")?;
        let tcp_signal_addr = parse_addr("BVDKKH_RELAY_TCP_SIGNAL_ADDR", "0.0.0.0:21126")?;
        let tcp_media_addr = parse_addr("BVDKKH_RELAY_TCP_MEDIA_ADDR", "0.0.0.0:21127")?;
        let internal_addr = parse_addr("BVDKKH_RELAY_INTERNAL_ADDR", "127.0.0.1:21129")?;

        let signing_secret = std::env::var("BVDKKH_RELAY_SIGNING_SECRET")
            .unwrap_or_default()
            .into_bytes();
        let ed25519_verifying_key = parse_optional_ed25519_pubkey(
            std::env::var("WORKSPACE_RELAY_ED25519_PUBLIC_KEY_B64")
                .ok()
                .or_else(|| std::env::var("BVDKKH_RELAY_ED25519_PUBLIC_KEY_B64").ok()),
        )?;
        let internal_secret = std::env::var("BVDKKH_RELAY_INTERNAL_SECRET").unwrap_or_default();

        let max_queue_frames = std::env::var("BVDKKH_RELAY_MAX_QUEUE_FRAMES")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(256);
        let session_idle_secs = std::env::var("BVDKKH_RELAY_SESSION_IDLE_SECS")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(120);
        let host_timeout_secs = std::env::var("BVDKKH_RELAY_HOST_TIMEOUT_SECS")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(60);

        let cfg = Self {
            ws_addr,
            tcp_signal_addr,
            tcp_media_addr,
            internal_addr,
            signing_secret,
            ed25519_verifying_key,
            internal_secret,
            max_queue_frames,
            session_idle_secs,
            host_timeout_secs,
        };
        cfg.validate()?;
        Ok(cfg)
    }

    pub fn validate(&self) -> Result<(), ConfigError> {
        if let Some(pk) = self.ed25519_verifying_key {
            VerifyingKey::from_bytes(&pk).map_err(|_| ConfigError::InvalidEd25519PublicKey)?;
        } else if self.signing_secret.len() < MIN_SECRET_LEN {
            return Err(ConfigError::WeakSigningSecret);
        }
        if self.internal_secret.trim().is_empty() {
            return Err(ConfigError::EmptyInternalSecret);
        }
        Ok(())
    }
}

fn parse_optional_ed25519_pubkey(raw: Option<String>) -> Result<Option<[u8; 32]>, ConfigError> {
    let Some(val) = raw.map(|s| s.trim().to_string()).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let bytes = URL_SAFE_NO_PAD
        .decode(val)
        .map_err(|_| ConfigError::InvalidEd25519PublicKey)?;
    let arr: [u8; 32] = bytes
        .try_into()
        .map_err(|_| ConfigError::InvalidEd25519PublicKey)?;
    VerifyingKey::from_bytes(&arr).map_err(|_| ConfigError::InvalidEd25519PublicKey)?;
    Ok(Some(arr))
}

fn parse_addr(env_key: &'static str, default: &str) -> Result<SocketAddr, ConfigError> {
    let raw = std::env::var(env_key).unwrap_or_else(|_| default.to_string());
    raw.parse()
        .map_err(|_| ConfigError::InvalidAddr(env_key, raw))
}
