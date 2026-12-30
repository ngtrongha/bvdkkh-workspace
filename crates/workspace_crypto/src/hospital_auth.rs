use hmac::{Hmac, Mac};
use rand::RngCore;
use rand::rngs::OsRng;
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

type HmacSha256 = Hmac<Sha256>;

pub const PBKDF2_ITERATIONS: u32 = 100_000;
const PBKDF2_PREFIX: &str = "pbkdf2$sha256$";
pub const TECH_AUTH_SECRET_ENV: &str = "BVDKKH_TECH_AUTH_SECRET";
const TECH_AUTH_DOMAIN: &[u8] = b"bvdkkh-tech-auth-v2:";
const MIN_TECH_AUTH_SECRET_LEN: usize = 32;

fn pbkdf2_hmac_sha256(password: &[u8], salt: &[u8], iterations: u32) -> [u8; 32] {
    let mut mac = HmacSha256::new_from_slice(password).expect("HMAC accepts any key");
    mac.update(salt);
    mac.update(&1u32.to_be_bytes());
    let mut u: [u8; 32] = mac.finalize().into_bytes().into();
    let mut dk = u;

    for _ in 1..iterations {
        let mut inner = HmacSha256::new_from_slice(password).expect("HMAC accepts any key");
        inner.update(&u);
        u = inner.finalize().into_bytes().into();
        for (acc, byte) in dk.iter_mut().zip(u.iter()) {
            *acc ^= byte;
        }
    }
    dk
}

fn encode_hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        out.push_str(&format!("{b:02x}"));
    }
    out
}

fn decode_hex(hex: &str) -> Option<Vec<u8>> {
    let trimmed = hex.trim();
    if !trimmed.len().is_multiple_of(2) {
        return None;
    }
    let mut out = Vec::with_capacity(trimmed.len() / 2);
    let bytes = trimmed.as_bytes();
    for pair in bytes.as_chunks::<2>().0 {
        let s = std::str::from_utf8(pair).ok()?;
        let val = u8::from_str_radix(s, 16).ok()?;
        out.push(val);
    }
    Some(out)
}

/// Hashes a secret (password or PIN) using PBKDF2-HMAC-SHA256 with a 16-byte CSPRNG salt.
pub fn hash_secret_pbkdf2(secret: &str) -> String {
    let mut salt = [0u8; 16];
    OsRng.fill_bytes(&mut salt);
    let dk = pbkdf2_hmac_sha256(secret.as_bytes(), &salt, PBKDF2_ITERATIONS);
    format!(
        "{PBKDF2_PREFIX}{PBKDF2_ITERATIONS}${}${}",
        encode_hex(&salt),
        encode_hex(&dk)
    )
}

/// Verifies a secret against a stored PBKDF2-HMAC-SHA256 hash or a legacy 64-hex SHA-256 hash
/// (with optional domain prefix) in constant time.
pub fn verify_secret_hash(secret: &str, stored: &str, legacy_domain: Option<&[u8]>) -> bool {
    let trimmed = stored.trim();
    if let Some(rest) = trimmed.strip_prefix(PBKDF2_PREFIX) {
        let mut parts = rest.split('$');
        let Some(iter_str) = parts.next() else {
            return false;
        };
        let Some(salt_hex) = parts.next() else {
            return false;
        };
        let Some(dk_hex) = parts.next() else {
            return false;
        };
        if parts.next().is_some() {
            return false;
        }
        let Ok(iterations) = iter_str.parse::<u32>() else {
            return false;
        };
        if iterations == 0 {
            return false;
        }
        let Some(salt) = decode_hex(salt_hex) else {
            return false;
        };
        let Some(expected_dk) = decode_hex(dk_hex) else {
            return false;
        };
        if expected_dk.len() != 32 {
            return false;
        }
        let actual_dk = pbkdf2_hmac_sha256(secret.as_bytes(), &salt, iterations);
        return actual_dk.ct_eq(expected_dk.as_slice()).into();
    }

    if trimmed.len() == 64 {
        let mut hasher = Sha256::new();
        if let Some(domain) = legacy_domain {
            hasher.update(domain);
        }
        hasher.update(secret.as_bytes());
        let expected_hex = format!("{:x}", hasher.finalize());
        let actual_lower = trimmed.to_ascii_lowercase();
        return actual_lower
            .as_bytes()
            .ct_eq(expected_hex.as_bytes())
            .into();
    }

    false
}

/// Computes a constant-size HMAC-SHA256 technician proof bound to `ephemeral_pub`
/// using the provided runtime secret (returns `None` when secret < 32 bytes).
pub fn compute_technician_auth_proof_with_secret(
    ephemeral_pub: &[u8; 32],
    secret: &[u8],
) -> Option<String> {
    if secret.len() < MIN_TECH_AUTH_SECRET_LEN {
        return None;
    }
    let mut mac = HmacSha256::new_from_slice(secret).ok()?;
    mac.update(TECH_AUTH_DOMAIN);
    mac.update(ephemeral_pub);
    let tag: [u8; 32] = mac.finalize().into_bytes().into();
    Some(encode_hex(&tag))
}

/// Verifies a hex-encoded technician proof against `ephemeral_pub` and `secret`
/// in constant time (returns `false` when secret < 32 bytes).
pub fn verify_technician_auth_proof_with_secret(
    ephemeral_pub: &[u8; 32],
    proof_hex: &str,
    secret: &[u8],
) -> bool {
    if secret.len() < MIN_TECH_AUTH_SECRET_LEN {
        return false;
    }
    let Some(decoded) = decode_hex(proof_hex) else {
        return false;
    };
    if decoded.len() != 32 {
        return false;
    }
    let Ok(mut mac) = HmacSha256::new_from_slice(secret) else {
        return false;
    };
    mac.update(TECH_AUTH_DOMAIN);
    mac.update(ephemeral_pub);
    let expected: [u8; 32] = mac.finalize().into_bytes().into();
    expected.ct_eq(decoded.as_slice()).into()
}

/// Computes a technician auth proof from `BVDKKH_TECH_AUTH_SECRET` (fail-closed if unset).
pub fn compute_technician_auth_proof(ephemeral_pub: &[u8; 32]) -> Option<String> {
    let secret = std::env::var(TECH_AUTH_SECRET_ENV).ok()?;
    compute_technician_auth_proof_with_secret(ephemeral_pub, secret.trim().as_bytes())
}

/// Verifies a technician auth proof against `BVDKKH_TECH_AUTH_SECRET` (fail-closed if unset).
pub fn verify_technician_auth_proof(ephemeral_pub: &[u8; 32], proof_hex: &str) -> bool {
    let Ok(secret) = std::env::var(TECH_AUTH_SECRET_ENV) else {
        return false;
    };
    verify_technician_auth_proof_with_secret(ephemeral_pub, proof_hex, secret.trim().as_bytes())
}

const DEVICE_PASSWORD_DOMAIN: &[u8] = b"bvdkkh-workspace-device-password-v1:";
const DEVICE_PW_UPPER: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ";
const DEVICE_PW_LOWER: &[u8] = b"abcdefghijkmnpqrstuvwxyz";
const DEVICE_PW_DIGIT: &[u8] = b"23456789";
const DEVICE_PW_ALL: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";

/// Derives a deterministic 12-character per-machine password using HMAC-SHA256 keyed by the
/// workstation's private `machine_ed25519.key` seed (zero hardcoded salt or secret).
pub fn derive_machine_password(
    device_code: &str,
    machine_guid: &str,
    machine_secret_key: &[u8; 32],
) -> String {
    let mut mac = HmacSha256::new_from_slice(machine_secret_key).expect("HMAC accepts any key");
    mac.update(DEVICE_PASSWORD_DOMAIN);
    mac.update(device_code.trim().as_bytes());
    mac.update(b":");
    mac.update(machine_guid.trim().as_bytes());
    let digest: [u8; 32] = mac.finalize().into_bytes().into();

    let mut out = String::with_capacity(12);
    out.push(DEVICE_PW_UPPER[(digest[0] as usize) % DEVICE_PW_UPPER.len()] as char);
    out.push(DEVICE_PW_LOWER[(digest[1] as usize) % DEVICE_PW_LOWER.len()] as char);
    out.push(DEVICE_PW_DIGIT[(digest[2] as usize) % DEVICE_PW_DIGIT.len()] as char);
    for &b in &digest[3..12] {
        out.push(DEVICE_PW_ALL[(b as usize) % DEVICE_PW_ALL.len()] as char);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pbkdf2_hashes_are_salted_and_verify_constant_time() {
        let h1 = hash_secret_pbkdf2("HospitalSecret#2026");
        let h2 = hash_secret_pbkdf2("HospitalSecret#2026");
        assert!(h1.starts_with("pbkdf2$sha256$100000$"));
        assert_ne!(h1, h2);
        assert!(verify_secret_hash("HospitalSecret#2026", &h1, None));
        assert!(!verify_secret_hash("WrongSecret", &h1, None));
    }

    #[test]
    fn legacy_sha256_hash_still_verifies_with_domain() {
        let mut hasher = Sha256::new();
        hasher.update(b"bvdkkh-curtain-pin-v1:");
        hasher.update(b"2468");
        let legacy = format!("{:x}", hasher.finalize());
        assert!(verify_secret_hash(
            "2468",
            &legacy,
            Some(b"bvdkkh-curtain-pin-v1:")
        ));
        assert!(!verify_secret_hash(
            "1234",
            &legacy,
            Some(b"bvdkkh-curtain-pin-v1:")
        ));
    }

    #[test]
    fn technician_auth_proof_verifies_and_fails_closed() {
        let pub_key = [0x42u8; 32];
        let other_key = [0x43u8; 32];
        let secret = b"bvdkkh-runtime-tech-secret-must-be-32b!";

        // Short secret (< 32 bytes) fails closed.
        assert!(compute_technician_auth_proof_with_secret(&pub_key, b"short-secret").is_none());
        assert!(!verify_technician_auth_proof_with_secret(
            &pub_key,
            &"00".repeat(32),
            b"short-secret"
        ));

        // Valid secret produces 64-char hex and verifies for matching pubkey only.
        let proof = compute_technician_auth_proof_with_secret(&pub_key, secret)
            .expect("valid secret should compute proof");
        assert_eq!(proof.len(), 64);
        assert!(verify_technician_auth_proof_with_secret(
            &pub_key, &proof, secret
        ));
        assert!(!verify_technician_auth_proof_with_secret(
            &other_key, &proof, secret
        ));

        // Tampered proof fails verification.
        let mut tampered = proof.clone();
        let last = if tampered.ends_with('0') { '1' } else { '0' };
        tampered.pop();
        tampered.push(last);
        assert!(!verify_technician_auth_proof_with_secret(
            &pub_key, &tampered, secret
        ));
        assert!(!verify_technician_auth_proof_with_secret(
            &pub_key, "not-hex", secret
        ));

        // Unset env var fails closed.
        if std::env::var_os(TECH_AUTH_SECRET_ENV).is_none() {
            assert!(compute_technician_auth_proof(&pub_key).is_none());
            assert!(!verify_technician_auth_proof(&pub_key, &proof));
        }
    }

    #[test]
    fn derive_machine_password_is_deterministic_unique_and_complex() {
        let key_a = [0x11u8; 32];
        let key_b = [0x22u8; 32];

        let p1 = derive_machine_password("190313878", "GUID-A", &key_a);
        let p2 = derive_machine_password("190313878", "GUID-A", &key_a);
        let p3 = derive_machine_password("190313879", "GUID-A", &key_a);
        let p4 = derive_machine_password("190313878", "GUID-A", &key_b);

        assert_eq!(p1, p2);
        assert_ne!(p1, p3);
        assert_ne!(p1, p4);
        assert_eq!(p1.len(), 12);
        assert!(p1.chars().any(|c| c.is_ascii_uppercase()));
        assert!(p1.chars().any(|c| c.is_ascii_lowercase()));
        assert!(p1.chars().any(|c| c.is_ascii_digit()));
        assert!(p1.bytes().all(|b| DEVICE_PW_ALL.contains(&b)));
    }
}
