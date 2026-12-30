//! Offline Ed25519 signing and fail-closed verification for LAN release manifests (`latest.json`).
//! Matches `AppReleaseInfo.canonicalSignaturePayload()` in `apps/client`.

use crate::CryptoError;
use base64::{
    Engine as _,
    engine::general_purpose::{STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD},
};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use serde_json::{Value, json};

fn decode_b64_any(raw: &str) -> Result<Vec<u8>, CryptoError> {
    let s = raw.trim();
    if s.is_empty() {
        return Err(CryptoError::InvalidSignature);
    }
    for engine in [URL_SAFE_NO_PAD, URL_SAFE, STANDARD, STANDARD_NO_PAD] {
        if let Ok(bytes) = engine.decode(s) {
            return Ok(bytes);
        }
    }
    Err(CryptoError::InvalidSignature)
}

fn format_artifact(artifacts: Option<&serde_json::Map<String, Value>>, key: &str) -> String {
    let Some(obj) = artifacts
        .and_then(|m| m.get(key))
        .and_then(Value::as_object)
    else {
        return String::new();
    };
    let filename = obj
        .get("filename")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    let sha256 = obj
        .get("sha256")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    let size = obj.get("size_bytes").and_then(Value::as_i64).unwrap_or(0);
    if filename.is_empty() {
        return String::new();
    }
    format!("{filename}:{sha256}:{size}")
}

/// Builds the exact canonical pipe-delimited string signed by the offline Ed25519 release key.
pub fn canonical_release_payload(manifest: &Value) -> Result<String, CryptoError> {
    let obj = manifest
        .as_object()
        .ok_or(CryptoError::InvalidTokenFormat)?;
    let raw_version = obj
        .get("version")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or(CryptoError::InvalidTokenFormat)?;
    let version = raw_version
        .strip_prefix('v')
        .or_else(|| raw_version.strip_prefix('V'))
        .unwrap_or(raw_version);
    let build_number = obj.get("build_number").and_then(Value::as_i64).unwrap_or(0);
    let tag = obj
        .get("tag")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| format!("v{version}"));
    let artifacts = obj.get("artifacts").and_then(Value::as_object);
    Ok([
        version.to_string(),
        build_number.to_string(),
        tag,
        format_artifact(artifacts, "windows_exe"),
        format_artifact(artifacts, "windows_msi"),
        format_artifact(artifacts, "windows_zip"),
    ]
    .join("|"))
}

/// Signs `manifest` in place with `signing_key`, setting `manifest["signature"]` (base64url no-pad).
pub fn sign_release_manifest(
    manifest: &mut Value,
    signing_key: &SigningKey,
) -> Result<String, CryptoError> {
    let payload = canonical_release_payload(manifest)?;
    let sig = signing_key.sign(payload.as_bytes());
    let sig_b64 = URL_SAFE_NO_PAD.encode(sig.to_bytes());
    if let Some(obj) = manifest.as_object_mut() {
        obj.insert("signature".to_string(), json!(sig_b64));
        Ok(sig_b64)
    } else {
        Err(CryptoError::InvalidTokenFormat)
    }
}

/// Verifies `manifest["signature"]` against `verifying_key` (fail-closed).
pub fn verify_release_manifest(
    manifest: &Value,
    verifying_key: &VerifyingKey,
) -> Result<(), CryptoError> {
    let sig_b64 = manifest
        .get("signature")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or(CryptoError::InvalidSignature)?;
    let sig_bytes: [u8; 64] = decode_b64_any(sig_b64)?
        .try_into()
        .map_err(|_| CryptoError::InvalidSignature)?;
    let sig = Signature::from_bytes(&sig_bytes);
    let payload = canonical_release_payload(manifest)?;
    verifying_key
        .verify(payload.as_bytes(), &sig)
        .map_err(|_| CryptoError::InvalidSignature)
}

/// Decodes a 32-byte Ed25519 signing seed from base64/base64url.
pub fn parse_ed25519_signing_key_b64(raw: &str) -> Result<SigningKey, CryptoError> {
    let seed: [u8; 32] = decode_b64_any(raw)?
        .try_into()
        .map_err(|_| CryptoError::InvalidKey)?;
    Ok(SigningKey::from_bytes(&seed))
}

/// Decodes a 32-byte Ed25519 verifying public key from base64/base64url.
pub fn parse_ed25519_verifying_key_b64(raw: &str) -> Result<VerifyingKey, CryptoError> {
    let bytes: [u8; 32] = decode_b64_any(raw)?
        .try_into()
        .map_err(|_| CryptoError::InvalidKey)?;
    VerifyingKey::from_bytes(&bytes).map_err(|_| CryptoError::InvalidKey)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_manifest() -> Value {
        json!({
            "version": "1.0.0",
            "build_number": 1,
            "tag": "v1.0.0",
            "artifacts": {
                "windows_zip": {
                    "filename": "bvdkkh-workspace-win10-x64.zip",
                    "url": "/api/v1/releases/download/bvdkkh-workspace-win10-x64.zip",
                    "sha256": "AA".repeat(32),
                    "size_bytes": 1234
                }
            }
        })
    }

    #[test]
    fn canonical_payload_matches_flutter_client() {
        let m = sample_manifest();
        let expected = format!(
            "1.0.0|1|v1.0.0|||bvdkkh-workspace-win10-x64.zip:{}:1234",
            "aa".repeat(32)
        );
        assert_eq!(canonical_release_payload(&m).unwrap(), expected);
    }

    #[test]
    fn sign_and_verify_roundtrip_and_tamper_rejected() {
        let sk = SigningKey::from_bytes(&[9u8; 32]);
        let pk = sk.verifying_key();
        let wrong_pk = SigningKey::from_bytes(&[8u8; 32]).verifying_key();

        let mut m = sample_manifest();
        assert!(verify_release_manifest(&m, &pk).is_err());

        let sig = sign_release_manifest(&mut m, &sk).unwrap();
        assert!(!sig.is_empty());
        assert!(verify_release_manifest(&m, &pk).is_ok());
        assert!(verify_release_manifest(&m, &wrong_pk).is_err());

        let mut tampered = m.clone();
        tampered["artifacts"]["windows_zip"]["sha256"] = json!("0".repeat(64));
        assert!(verify_release_manifest(&tampered, &pk).is_err());
    }
}
