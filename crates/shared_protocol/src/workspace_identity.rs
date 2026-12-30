//! Dual Principal identity contracts (Machine Principal + User Principal),
//! signed `User ↔ Device` IPC challenge bindings, and account-based remote
//! session token issuance DTOs.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MachineRegisterRequest {
    pub device_code: String,
    pub machine_guid: String,
    pub hostname: String,
    pub os_version: String,
    pub agent_version: String,
    pub machine_public_key_b64: String,
    pub timestamp_unix: i64,
    pub signature_b64: String,
    #[serde(default)]
    pub ip_address: Option<String>,
    #[serde(default)]
    pub managed_password: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MachineRegisterResponse {
    pub device_code: String,
    pub is_vip: bool,
    pub relay_ws_url: String,
    pub heartbeat_interval_secs: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SignedDeviceBinding {
    pub device_code: String,
    pub user_id: Uuid,
    pub client_device_id: Uuid,
    pub nonce: String,
    pub issued_at_unix: i64,
    pub machine_signature_b64: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UnbindDeviceRequest {
    pub device_code: String,
    pub client_device_id: Uuid,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum RemoteSessionTarget {
    DeviceCode { device_code: String },
    UserId { user_id: Uuid },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteSessionRequest {
    pub target: RemoteSessionTarget,
    pub mode: String,
    #[serde(default)]
    pub support_ticket_id: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteSessionIssuedResponse {
    pub session_id: Uuid,
    pub target_device_code: String,
    #[serde(default)]
    pub active_target_user_id: Option<Uuid>,
    pub relay_token: String,
    pub relay_ws_url: String,
    pub expires_in_seconds: i64,
    pub is_vip_target: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device_password: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceCredentialRequest {
    #[serde(default)]
    pub device_code: Option<String>,
    #[serde(default)]
    pub ip_address: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceCredentialResponse {
    pub device_code: String,
    pub hostname: String,
    pub ip_address: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub password: Option<String>,
    pub is_vip: bool,
}

/// Returns deterministic, length-delimited canonical bytes signed by the Machine Principal
/// keypair during `POST /api/v1/agent/register`.
pub fn machine_register_signing_bytes(
    device_code: &str,
    machine_guid: &str,
    machine_public_key_b64: &str,
    timestamp_unix: i64,
) -> Vec<u8> {
    let mut buf = Vec::with_capacity(128);
    buf.extend_from_slice(b"bvdkkh-workspace-machine-register-v1\n");
    for field in [device_code, machine_guid, machine_public_key_b64] {
        buf.extend_from_slice(&(field.len() as u32).to_be_bytes());
        buf.extend_from_slice(field.as_bytes());
    }
    buf.extend_from_slice(&timestamp_unix.to_be_bytes());
    buf
}

/// Returns deterministic, length-delimited canonical bytes signed by `workspace_host`
/// over local IPC to bind a logged-in staff account (`user_id`) to `device_code`.
pub fn device_binding_signing_bytes(
    device_code: &str,
    user_id: Uuid,
    client_device_id: Uuid,
    nonce: &str,
    issued_at_unix: i64,
) -> Vec<u8> {
    let mut buf = Vec::with_capacity(160);
    buf.extend_from_slice(b"bvdkkh-workspace-device-bind-v1\n");
    buf.extend_from_slice(&(device_code.len() as u32).to_be_bytes());
    buf.extend_from_slice(device_code.as_bytes());
    buf.extend_from_slice(user_id.as_bytes());
    buf.extend_from_slice(client_device_id.as_bytes());
    buf.extend_from_slice(&(nonce.len() as u32).to_be_bytes());
    buf.extend_from_slice(nonce.as_bytes());
    buf.extend_from_slice(&issued_at_unix.to_be_bytes());
    buf
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonical_signing_bytes_are_deterministic_and_collision_free() {
        let b1 = machine_register_signing_bytes("123456789", "GUID-A", "PK1", 1_700_000_000);
        let b2 = machine_register_signing_bytes("123456789", "GUID-A", "PK1", 1_700_000_000);
        let b3 = machine_register_signing_bytes("12345678", "9GUID-A", "PK1", 1_700_000_000);
        assert_eq!(b1, b2);
        assert_ne!(b1, b3);

        let u1 = Uuid::from_u128(1);
        let u2 = Uuid::from_u128(2);
        let c1 = Uuid::from_u128(10);
        let db1 = device_binding_signing_bytes("123456789", u1, c1, "nonce-a", 1_700_000_000);
        let db2 = device_binding_signing_bytes("123456789", u1, c1, "nonce-a", 1_700_000_000);
        let db3 = device_binding_signing_bytes("123456789", u2, c1, "nonce-a", 1_700_000_000);
        assert_eq!(db1, db2);
        assert_ne!(db1, db3);
    }

    #[test]
    fn remote_session_target_serde_round_trip() {
        let req_code = RemoteSessionRequest {
            target: RemoteSessionTarget::DeviceCode {
                device_code: "123456789".into(),
            },
            mode: "desktop".into(),
            support_ticket_id: Some(42),
        };
        let json_code = serde_json::to_string(&req_code).unwrap();
        assert!(json_code.contains("\"kind\":\"device_code\""));
        assert_eq!(
            serde_json::from_str::<RemoteSessionRequest>(&json_code).unwrap(),
            req_code
        );

        let uid = Uuid::from_u128(0xABCD);
        let req_user = RemoteSessionRequest {
            target: RemoteSessionTarget::UserId { user_id: uid },
            mode: "view_only".into(),
            support_ticket_id: None,
        };
        let json_user = serde_json::to_string(&req_user).unwrap();
        assert!(json_user.contains("\"kind\":\"user_id\""));
        assert_eq!(
            serde_json::from_str::<RemoteSessionRequest>(&json_user).unwrap(),
            req_user
        );
    }
}
