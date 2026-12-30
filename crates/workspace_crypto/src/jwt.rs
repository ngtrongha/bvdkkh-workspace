use crate::CryptoError;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use hmac::{Hmac, Mac};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use sha2::Sha256;
use subtle::ConstantTimeEq;

type HmacSha256 = Hmac<Sha256>;

pub const MIN_SECRET_LEN: usize = 32;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RelaySessionClaims {
    pub sub: String,
    pub actor_name: String,
    pub target_device_code: String,
    pub session_id: String,
    pub mode: String,
    pub is_vip: bool,
    pub auto_auth_allowed: bool,
    pub iat: i64,
    pub exp: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceAuthClaims {
    pub device_code: String,
    pub machine_guid: String,
    pub is_vip: bool,
    pub iat: i64,
    pub exp: i64,
}

#[derive(Debug, Deserialize)]
struct JwtHeader {
    alg: String,
    #[serde(default)]
    typ: Option<String>,
}

const CANONICAL_HEADER_B64: &str = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9";
const CANONICAL_EDDSA_HEADER_B64: &str = "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9";

/// Signs JWT claims with Ed25519 (`alg: "EdDSA"`).
pub fn sign_ed25519<T: Serialize>(
    claims: &T,
    signing_key: &SigningKey,
) -> Result<String, CryptoError> {
    let payload_json = serde_json::to_vec(claims)?;
    let payload_b64 = URL_SAFE_NO_PAD.encode(payload_json);
    let signing_input = format!("{CANONICAL_EDDSA_HEADER_B64}.{payload_b64}");
    let sig = signing_key.sign(signing_input.as_bytes());
    let sig_b64 = URL_SAFE_NO_PAD.encode(sig.to_bytes());
    Ok(format!("{signing_input}.{sig_b64}"))
}

/// Verifies an Ed25519 (`alg: "EdDSA"`) JWT strictly, rejecting algorithm confusion and expired tokens.
pub fn verify_ed25519<T: DeserializeOwned>(
    token: &str,
    verifying_key: &VerifyingKey,
    now_unix: i64,
) -> Result<T, CryptoError> {
    let mut parts = token.split('.');
    let header_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    let payload_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    let sig_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    if parts.next().is_some() {
        return Err(CryptoError::InvalidTokenFormat);
    }

    let header_bytes = URL_SAFE_NO_PAD.decode(header_b64)?;
    let header: JwtHeader = serde_json::from_slice(&header_bytes)?;
    if header.alg != "EdDSA" || !matches!(header.typ.as_deref(), None | Some("JWT")) {
        return Err(CryptoError::UnsupportedJwtHeader);
    }

    let sig_bytes = URL_SAFE_NO_PAD.decode(sig_b64)?;
    let sig_arr: [u8; 64] = sig_bytes
        .try_into()
        .map_err(|_| CryptoError::InvalidSignature)?;
    let signature = Signature::from_bytes(&sig_arr);
    let signing_input = format!("{header_b64}.{payload_b64}");
    verifying_key
        .verify(signing_input.as_bytes(), &signature)
        .map_err(|_| CryptoError::InvalidSignature)?;

    let payload_bytes = URL_SAFE_NO_PAD.decode(payload_b64)?;
    let raw_val: serde_json::Value = serde_json::from_slice(&payload_bytes)?;
    let exp = raw_val
        .get("exp")
        .and_then(|v| v.as_i64())
        .ok_or(CryptoError::TokenExpired)?;
    if exp <= now_unix {
        return Err(CryptoError::TokenExpired);
    }

    Ok(serde_json::from_value(raw_val)?)
}

pub fn sign_hs256<T: Serialize>(claims: &T, secret: &[u8]) -> Result<String, CryptoError> {
    if secret.len() < MIN_SECRET_LEN {
        return Err(CryptoError::WeakSecret);
    }
    let payload_json = serde_json::to_vec(claims)?;
    let payload_b64 = URL_SAFE_NO_PAD.encode(payload_json);
    let signing_input = format!("{CANONICAL_HEADER_B64}.{payload_b64}");

    let mut mac = HmacSha256::new_from_slice(secret).map_err(|_| CryptoError::WeakSecret)?;
    mac.update(signing_input.as_bytes());
    let sig_b64 = URL_SAFE_NO_PAD.encode(mac.finalize().into_bytes());
    Ok(format!("{signing_input}.{sig_b64}"))
}

pub fn verify_hs256<T: DeserializeOwned>(
    token: &str,
    secret: &[u8],
    now_unix: i64,
) -> Result<T, CryptoError> {
    if secret.len() < MIN_SECRET_LEN {
        return Err(CryptoError::WeakSecret);
    }
    let mut parts = token.split('.');
    let header_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    let payload_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    let sig_b64 = parts.next().ok_or(CryptoError::InvalidTokenFormat)?;
    if parts.next().is_some() {
        return Err(CryptoError::InvalidTokenFormat);
    }

    let header_bytes = URL_SAFE_NO_PAD.decode(header_b64)?;
    let header: JwtHeader = serde_json::from_slice(&header_bytes)?;
    if header.alg != "HS256" || !matches!(header.typ.as_deref(), None | Some("JWT")) {
        return Err(CryptoError::UnsupportedJwtHeader);
    }

    let signing_input = format!("{header_b64}.{payload_b64}");
    let provided_sig = URL_SAFE_NO_PAD.decode(sig_b64)?;
    let mut mac = HmacSha256::new_from_slice(secret).map_err(|_| CryptoError::WeakSecret)?;
    mac.update(signing_input.as_bytes());
    let expected_sig = mac.finalize().into_bytes();

    if provided_sig.len() != expected_sig.len()
        || !bool::from(provided_sig.as_slice().ct_eq(expected_sig.as_slice()))
    {
        return Err(CryptoError::InvalidSignature);
    }

    let payload_bytes = URL_SAFE_NO_PAD.decode(payload_b64)?;
    let raw_val: serde_json::Value = serde_json::from_slice(&payload_bytes)?;
    let exp = raw_val
        .get("exp")
        .and_then(|v| v.as_i64())
        .ok_or(CryptoError::TokenExpired)?;
    if exp <= now_unix {
        return Err(CryptoError::TokenExpired);
    }

    Ok(serde_json::from_value(raw_val)?)
}
