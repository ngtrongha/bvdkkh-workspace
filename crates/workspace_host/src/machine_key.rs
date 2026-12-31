//! Machine Principal Ed25519 keypair persistence (ACL-hardened) and canonical
//! request/challenge signing helpers for `workspace-host`.

use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chrono::Utc;
use ed25519_dalek::{Signer, SigningKey};
use rand::rngs::OsRng;
use shared_protocol::workspace_identity::{
    MachineRegisterRequest, SignedDeviceBinding, device_binding_signing_bytes,
    machine_register_signing_bytes,
};
use std::path::Path;
use uuid::Uuid;

pub const MACHINE_KEY_FILE: &str = "machine_ed25519.key";

/// Loads the host's persistent 32-byte Ed25519 seed from `data_dir/machine_ed25519.key`,
/// or generates a new one protected by owner/`SYSTEM`/`Administrators` ACLs.
pub fn load_or_create_machine_key(data_dir: &Path) -> Result<SigningKey, String> {
    std::fs::create_dir_all(data_dir).map_err(|e| format!("create data_dir failed: {e}"))?;
    let key_path = data_dir.join(MACHINE_KEY_FILE);
    if key_path.exists() {
        let bytes =
            std::fs::read(&key_path).map_err(|e| format!("read machine key failed: {e}"))?;
        let seed: [u8; 32] = bytes
            .try_into()
            .map_err(|_| "machine_ed25519.key must be exactly 32 bytes".to_string())?;
        return Ok(SigningKey::from_bytes(&seed));
    }

    let mut csprng = OsRng;
    let key = SigningKey::generate(&mut csprng);
    std::fs::write(&key_path, key.to_bytes())
        .map_err(|e| format!("write machine key failed: {e}"))?;
    let _ = workspace_agent::win_acl::harden_file_acl(&key_path, false);
    Ok(key)
}

/// Detects the workstation's outbound non-loopback LAN IPv4 address using an OS UDP
/// routing lookup (no packets are transmitted over the network).
pub fn detect_local_lan_ipv4() -> String {
    for probe in ["172.16.3.28:80", "10.0.0.1:80"] {
        if let Ok(sock) = std::net::UdpSocket::bind("0.0.0.0:0")
            && sock.connect(probe).is_ok()
            && let Ok(addr) = sock.local_addr()
        {
            let ip = addr.ip();
            if ip.is_ipv4() && !ip.is_loopback() && !ip.is_unspecified() {
                return ip.to_string();
            }
        }
    }
    String::new()
}

#[allow(clippy::too_many_arguments)]
pub fn build_signed_register_request(
    key: &SigningKey,
    device_code: &str,
    machine_guid: &str,
    hostname: &str,
    os_version: &str,
    agent_version: &str,
    ip_address: Option<&str>,
    managed_password: Option<&str>,
) -> MachineRegisterRequest {
    let ts = Utc::now().timestamp();
    let pk_b64 = URL_SAFE_NO_PAD.encode(key.verifying_key().to_bytes());
    let msg = machine_register_signing_bytes(device_code, machine_guid, &pk_b64, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(key.sign(&msg).to_bytes());
    MachineRegisterRequest {
        device_code: device_code.to_string(),
        machine_guid: machine_guid.to_string(),
        hostname: hostname.to_string(),
        os_version: os_version.to_string(),
        agent_version: agent_version.to_string(),
        machine_public_key_b64: pk_b64,
        timestamp_unix: ts,
        signature_b64: sig_b64,
        ip_address: ip_address
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned),
        managed_password: managed_password
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned),
    }
}

pub fn sign_device_binding_challenge(
    key: &SigningKey,
    device_code: &str,
    user_id: Uuid,
    client_device_id: Uuid,
    nonce: &str,
) -> SignedDeviceBinding {
    let ts = Utc::now().timestamp();
    let msg = device_binding_signing_bytes(device_code, user_id, client_device_id, nonce, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(key.sign(&msg).to_bytes());
    SignedDeviceBinding {
        device_code: device_code.to_string(),
        user_id,
        client_device_id,
        nonce: nonce.to_string(),
        issued_at_unix: ts,
        machine_signature_b64: sig_b64,
    }
}
