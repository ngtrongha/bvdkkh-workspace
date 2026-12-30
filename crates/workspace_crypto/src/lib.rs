//! Clean-room cryptographic primitives for BVDKKH-Remote:
//! - HS256 JWT signing & verification for zero-trust Relay/Device authorization
//! - X25519 + ChaCha20-Poly1305 bidirectional E2EE session cipher with anti-replay
//! - Hospital deterministic device password derivation

pub mod hospital_auth;
pub mod jwt;
pub mod release_manifest;
pub mod session;

use thiserror::Error;

pub use hospital_auth::*;
pub use jwt::*;
pub use release_manifest::*;
pub use session::*;

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("secret must be at least 32 bytes")]
    WeakSecret,
    #[error("invalid token format")]
    InvalidTokenFormat,
    #[error("unsupported jwt header")]
    UnsupportedJwtHeader,
    #[error("invalid token signature")]
    InvalidSignature,
    #[error("token expired")]
    TokenExpired,
    #[error("base64 decode error: {0}")]
    Base64(#[from] base64::DecodeError),
    #[error("json error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("aead encryption failed")]
    EncryptFailed,
    #[error("aead decryption failed")]
    DecryptFailed,
    #[error("truncated encrypted packet")]
    TruncatedCiphertext,
    #[error("replay or out-of-order sequence number: {0}")]
    ReplayDetected(u64),
    #[error("sequence counter exhausted")]
    SequenceOverflow,
    #[error("invalid or low-order public key")]
    InvalidKey,
}
