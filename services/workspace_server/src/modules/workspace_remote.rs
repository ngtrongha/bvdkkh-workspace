//! Dual Principal Machine Registration, signed `User ↔ Device` IPC challenge
//! binding, VIP allowlist management, and account-based Remote Session issuance
//! (Ed25519 Relay JWT, no forced manual confirmation popup, fail-closed RBAC + audit).

use crate::error::AppError;
use crate::modules::access::resolve_user_access;
use crate::modules::audit::{record_audit_event_ex, record_security_event};
use crate::security::{AccessTokenClaims, RequireAuth};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::memory::{ManagedDeviceRecord, RemoteSessionRecord};
use axum::{
    Json,
    extract::{Path, State},
};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chrono::{DateTime, Duration, Utc};
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::{Deserialize, Serialize};
use shared_protocol::auth::{
    AuditCategory, AuditOutcome, AuditSeverity, Permission, can_control_device,
};
use shared_protocol::workspace_identity::{
    DeviceCredentialRequest, DeviceCredentialResponse, MachineRegisterRequest,
    RemoteSessionIssuedResponse, RemoteSessionRequest, RemoteSessionTarget, SignedDeviceBinding,
    UnbindDeviceRequest, device_binding_signing_bytes, machine_register_signing_bytes,
};
use sqlx::Row;
use uuid::Uuid;
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_ed25519};

const MACHINE_REGISTER_SKEW_SECS: i64 = 300;
const DEVICE_BINDING_SKEW_SECS: i64 = 120;
const DEVICE_BINDING_TTL_HOURS: i64 = 12;
const DEVICE_TOKEN_TTL_SECS: i64 = 86_400;
const RELAY_SESSION_TOKEN_TTL_SECS: i64 = 60;
const HEARTBEAT_INTERVAL_SECS: u64 = 30;

#[derive(Debug, Serialize)]
pub struct MachineRegisterApiResponse {
    pub device_code: String,
    pub is_vip: bool,
    pub relay_ws_url: String,
    pub heartbeat_interval_secs: u64,
    pub device_token: String,
}

#[derive(Debug, Serialize)]
pub struct DeviceBindingResponse {
    pub device_code: String,
    pub user_id: Uuid,
    pub client_device_id: Uuid,
    pub bound_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
}

#[derive(Debug, Serialize)]
pub struct ActiveDeviceResponse {
    pub user_id: Uuid,
    pub device_code: String,
    pub hostname: String,
    pub is_online: bool,
    pub is_vip: bool,
    pub bound_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
}

#[derive(Debug, Serialize)]
pub struct UnbindResponse {
    pub unbound: bool,
}

#[derive(Debug, Deserialize)]
pub struct SetDeviceVipRequest {
    pub is_vip: bool,
}

#[derive(Debug, Serialize)]
pub struct DeviceVipResponse {
    pub device_code: String,
    pub is_vip: bool,
}

#[derive(Debug, Serialize)]
pub struct VipAccessResponse {
    pub device_code: String,
    pub user_id: Uuid,
    pub allowed: bool,
}

fn validate_device_code(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > 32
        || !trimmed
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(AppError::BadRequest("invalid device_code".to_string()));
    }
    Ok(trimmed.to_string())
}

fn decode_verifying_key(b64: &str) -> Result<VerifyingKey, AppError> {
    let bytes = URL_SAFE_NO_PAD
        .decode(b64.trim())
        .map_err(|_| AppError::BadRequest("invalid machine_public_key_b64".to_string()))?;
    let arr: [u8; 32] = bytes
        .try_into()
        .map_err(|_| AppError::BadRequest("machine public key must be 32 bytes".to_string()))?;
    VerifyingKey::from_bytes(&arr)
        .map_err(|_| AppError::BadRequest("invalid Ed25519 machine public key".to_string()))
}

fn decode_signature(b64: &str) -> Result<Signature, AppError> {
    let bytes = URL_SAFE_NO_PAD
        .decode(b64.trim())
        .map_err(|_| AppError::BadRequest("invalid signature encoding".to_string()))?;
    let arr: [u8; 64] = bytes
        .try_into()
        .map_err(|_| AppError::BadRequest("signature must be 64 bytes".to_string()))?;
    Ok(Signature::from_bytes(&arr))
}

fn validate_mode(raw: &str) -> Result<String, AppError> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "desktop" => Ok("desktop".to_string()),
        "file" | "file_transfer" => Ok("file".to_string()),
        "view_only" => Ok("view_only".to_string()),
        _ => Err(AppError::BadRequest(
            "mode must be one of desktop, file, view_only".to_string(),
        )),
    }
}

async fn load_device(
    store: &DataStore,
    device_code: &str,
) -> Result<Option<ManagedDeviceRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => Ok(mem.get_managed_device(device_code).await),
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT device_code, machine_guid, hostname, os, cpu, memory, username, agent_version, protocol_version, ip_address, note, hardware_info, network_info, is_online, is_vip, disabled, machine_public_key_b64, COALESCE(last_seen_at, updated_at) AS last_seen_at, created_at, updated_at FROM devices WHERE device_code = $1",
            )
            .bind(device_code)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row.map(|r| ManagedDeviceRecord {
                device_code: r.get("device_code"),
                machine_guid: r.get("machine_guid"),
                hostname: r.get("hostname"),
                os: r.get("os"),
                cpu: r.get("cpu"),
                memory: r.get("memory"),
                username: r.get("username"),
                agent_version: r.get("agent_version"),
                protocol_version: r.get("protocol_version"),
                ip_address: r.get("ip_address"),
                note: r.get("note"),
                hardware_info: r.get("hardware_info"),
                network_info: r.get("network_info"),
                is_online: r.get("is_online"),
                is_vip: r.get("is_vip"),
                disabled: r.get("disabled"),
                machine_public_key_b64: r.get("machine_public_key_b64"),
                managed_password_envelope: None,
                last_seen_at: r.get("last_seen_at"),
                created_at: r.get("created_at"),
                updated_at: r.get("updated_at"),
            }))
        }
    }
}

async fn load_device_by_ip(
    store: &DataStore,
    ip_address: &str,
) -> Result<Option<ManagedDeviceRecord>, AppError> {
    let clean_ip = ip_address.trim();
    if clean_ip.is_empty() {
        return Ok(None);
    }
    match store {
        DataStore::Memory(mem) => Ok(mem.find_managed_device_by_ip(clean_ip).await),
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT device_code, machine_guid, hostname, os, cpu, memory, username, agent_version, protocol_version, ip_address, note, hardware_info, network_info, is_online, is_vip, disabled, machine_public_key_b64, COALESCE(last_seen_at, updated_at) AS last_seen_at, created_at, updated_at FROM devices WHERE ip_address = $1 ORDER BY is_online DESC, last_seen_at DESC NULLS LAST LIMIT 1",
            )
            .bind(clean_ip)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row.map(|r| ManagedDeviceRecord {
                device_code: r.get("device_code"),
                machine_guid: r.get("machine_guid"),
                hostname: r.get("hostname"),
                os: r.get("os"),
                cpu: r.get("cpu"),
                memory: r.get("memory"),
                username: r.get("username"),
                agent_version: r.get("agent_version"),
                protocol_version: r.get("protocol_version"),
                ip_address: r.get("ip_address"),
                note: r.get("note"),
                hardware_info: r.get("hardware_info"),
                network_info: r.get("network_info"),
                is_online: r.get("is_online"),
                is_vip: r.get("is_vip"),
                disabled: r.get("disabled"),
                machine_public_key_b64: r.get("machine_public_key_b64"),
                managed_password_envelope: None,
                last_seen_at: r.get("last_seen_at"),
                created_at: r.get("created_at"),
                updated_at: r.get("updated_at"),
            }))
        }
    }
}

async fn decrypt_device_password(
    state: &AppState,
    device_code: &str,
) -> Result<Option<String>, AppError> {
    let envelope = match &state.store {
        DataStore::Memory(mem) => mem
            .get_managed_device(device_code)
            .await
            .and_then(|d| d.managed_password_envelope),
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT managed_password_ciphertext, managed_password_nonce, managed_password_key_version FROM devices WHERE device_code = $1",
            )
            .bind(device_code)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            row.and_then(|r| {
                let ciphertext: Option<Vec<u8>> = r.get("managed_password_ciphertext");
                let nonce: Option<Vec<u8>> = r.get("managed_password_nonce");
                let key_version: Option<i16> = r.get("managed_password_key_version");
                match (ciphertext, nonce, key_version) {
                    (Some(ct), Some(n), Some(kv)) if !ct.is_empty() && n.len() == 12 && kv > 0 => {
                        Some(shared_protocol::crypto::EnvelopePayload {
                            key_version: kv as u16,
                            nonce: n,
                            ciphertext: ct,
                        })
                    }
                    _ => None,
                }
            })
        }
    };
    let Some(env) = envelope else {
        return Ok(None);
    };
    let plain = state.security.envelope.decrypt(&env)?;
    Ok(String::from_utf8(plain).ok().filter(|s| !s.is_empty()))
}

fn clean_register_ip(raw: Option<&str>) -> Option<String> {
    let s = raw?.trim();
    if s.is_empty() || s.len() > 64 {
        return None;
    }
    s.parse::<std::net::IpAddr>().ok().map(|ip| ip.to_string())
}

fn clean_register_password(raw: Option<&str>) -> Option<String> {
    let s = raw?.trim();
    if s.len() < 8 || s.len() > 64 {
        return None;
    }
    Some(s.to_string())
}

async fn is_user_in_vip_allowlist(
    store: &DataStore,
    device_code: &str,
    user_id: Uuid,
) -> Result<bool, AppError> {
    match store {
        DataStore::Memory(mem) => Ok(mem.is_in_device_vip_allowlist(device_code, user_id).await),
        DataStore::Postgres(pool) => {
            let exists: Option<i32> = sqlx::query_scalar(
                "SELECT 1 FROM device_admin_access WHERE device_code = $1 AND user_id = $2",
            )
            .bind(device_code)
            .bind(user_id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(exists.is_some())
        }
    }
}

async fn load_active_user_id_for_device(
    store: &DataStore,
    device_code: &str,
    now: DateTime<Utc>,
) -> Result<Option<Uuid>, AppError> {
    match store {
        DataStore::Memory(mem) => Ok(mem
            .get_active_user_for_device(device_code, now)
            .await
            .map(|r| r.user_id)),
        DataStore::Postgres(pool) => {
            let uid: Option<Uuid> = sqlx::query_scalar(
                "SELECT user_id FROM device_active_users WHERE device_code = $1 AND expires_at > $2",
            )
            .bind(device_code)
            .bind(now)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(uid)
        }
    }
}

/// Registers or refreshes a Machine Principal (`workspace_host` Windows Service).
/// Enforces Ed25519 signature verification and blocks key replacement (anti-hijack).
pub async fn register_agent(
    State(state): State<AppState>,
    Json(req): Json<MachineRegisterRequest>,
) -> Result<Json<MachineRegisterApiResponse>, AppError> {
    let device_code = validate_device_code(&req.device_code)?;
    if req.machine_guid.trim().is_empty() {
        return Err(AppError::BadRequest("machine_guid is required".to_string()));
    }
    let now = Utc::now().timestamp();
    if (now - req.timestamp_unix).abs() > MACHINE_REGISTER_SKEW_SECS {
        return Err(AppError::Unauthorized(
            "machine registration timestamp outside allowed window".to_string(),
        ));
    }

    let pk = decode_verifying_key(&req.machine_public_key_b64)?;
    let sig = decode_signature(&req.signature_b64)?;
    let canonical = machine_register_signing_bytes(
        &device_code,
        req.machine_guid.trim(),
        req.machine_public_key_b64.trim(),
        req.timestamp_unix,
    );
    if pk.verify(&canonical, &sig).is_err() {
        let _ = record_security_event(
            &state.store,
            None,
            None,
            "security.machine_register_failed",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "device",
            None,
            serde_json::json!({ "device_code": device_code, "reason": "invalid_signature" }),
        )
        .await;
        return Err(AppError::Unauthorized(
            "invalid machine registration signature".to_string(),
        ));
    }

    let clean_ip = clean_register_ip(req.ip_address.as_deref());
    let encrypted_pw = match clean_register_password(req.managed_password.as_deref()) {
        Some(pw) => Some(state.security.envelope.encrypt(pw.as_bytes())?),
        None => None,
    };

    let device = match &state.store {
        DataStore::Memory(mem) => {
            match mem
                .upsert_managed_device(
                    &device_code,
                    req.machine_guid.trim(),
                    req.hostname.trim(),
                    req.os_version.trim(),
                    req.agent_version.trim(),
                    req.machine_public_key_b64.trim(),
                )
                .await
            {
                Ok(mut rec) => {
                    mem.set_managed_device_credential(
                        &device_code,
                        clean_ip.as_deref(),
                        encrypted_pw,
                    )
                    .await;
                    if let Some(ref ip) = clean_ip {
                        rec.ip_address = ip.clone();
                    }
                    rec
                }
                Err(AppError::Forbidden(msg)) => {
                    let _ = record_security_event(
                        &state.store,
                        None,
                        None,
                        "security.machine_key_hijack_blocked",
                        AuditSeverity::Critical,
                        AuditOutcome::Denied,
                        "device",
                        None,
                        serde_json::json!({ "device_code": device_code }),
                    )
                    .await;
                    return Err(AppError::Forbidden(msg));
                }
                Err(e) => return Err(e),
            }
        }
        DataStore::Postgres(pool) => {
            if let Some(existing_pk) = sqlx::query_scalar::<_, Option<String>>(
                "SELECT machine_public_key_b64 FROM devices WHERE device_code = $1",
            )
            .bind(&device_code)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .flatten()
                && existing_pk != req.machine_public_key_b64.trim()
            {
                let _ = record_security_event(
                    &state.store,
                    None,
                    None,
                    "security.machine_key_hijack_blocked",
                    AuditSeverity::Critical,
                    AuditOutcome::Denied,
                    "device",
                    None,
                    serde_json::json!({ "device_code": device_code }),
                )
                .await;
                return Err(AppError::Forbidden(
                    "device_code is already bound to a different machine key".to_string(),
                ));
            }
            let now_dt = Utc::now();
            let (pw_ct, pw_nonce, pw_kv, pw_ts) = match encrypted_pw {
                Some(ref env) => (
                    Some(env.ciphertext.clone()),
                    Some(env.nonce.clone()),
                    Some(env.key_version as i16),
                    Some(now_dt),
                ),
                None => (None, None, None, None),
            };
            let row = sqlx::query(
                r#"INSERT INTO devices (
                    device_code, machine_guid, hostname, os, agent_version, protocol_version,
                    ip_address, is_online, machine_public_key_b64,
                    managed_password_ciphertext, managed_password_nonce, managed_password_key_version, managed_password_updated_at,
                    last_seen_at, updated_at
                ) VALUES ($1, $2, $3, $4, $5, 'v2-workspace', COALESCE($6, ''), TRUE, $7, $8, $9, $10, $11, $12, $12)
                ON CONFLICT (device_code) DO UPDATE SET
                    machine_guid = EXCLUDED.machine_guid,
                    hostname = EXCLUDED.hostname,
                    os = EXCLUDED.os,
                    agent_version = EXCLUDED.agent_version,
                    ip_address = COALESCE(NULLIF($6, ''), devices.ip_address),
                    is_online = TRUE,
                    machine_public_key_b64 = COALESCE(devices.machine_public_key_b64, EXCLUDED.machine_public_key_b64),
                    managed_password_ciphertext = COALESCE($8, devices.managed_password_ciphertext),
                    managed_password_nonce = COALESCE($9, devices.managed_password_nonce),
                    managed_password_key_version = COALESCE($10, devices.managed_password_key_version),
                    managed_password_updated_at = COALESCE($11, devices.managed_password_updated_at),
                    last_seen_at = EXCLUDED.last_seen_at,
                    updated_at = EXCLUDED.updated_at
                RETURNING is_vip"#,
            )
            .bind(&device_code)
            .bind(req.machine_guid.trim())
            .bind(req.hostname.trim())
            .bind(req.os_version.trim())
            .bind(req.agent_version.trim())
            .bind(clean_ip.as_deref())
            .bind(req.machine_public_key_b64.trim())
            .bind(pw_ct)
            .bind(pw_nonce)
            .bind(pw_kv)
            .bind(pw_ts)
            .bind(now_dt)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            ManagedDeviceRecord {
                device_code: device_code.clone(),
                machine_guid: req.machine_guid.trim().to_string(),
                hostname: req.hostname.trim().to_string(),
                os: req.os_version.trim().to_string(),
                cpu: String::new(),
                memory: String::new(),
                username: String::new(),
                agent_version: req.agent_version.trim().to_string(),
                protocol_version: "v2-workspace".to_string(),
                ip_address: clean_ip.unwrap_or_default(),
                note: String::new(),
                hardware_info: serde_json::json!({}),
                network_info: serde_json::json!({}),
                is_online: true,
                is_vip: row.get("is_vip"),
                disabled: false,
                machine_public_key_b64: Some(req.machine_public_key_b64.trim().to_string()),
                managed_password_envelope: encrypted_pw,
                last_seen_at: now_dt,
                created_at: now_dt,
                updated_at: now_dt,
            }
        }
    };

    let device_claims = DeviceAuthClaims {
        device_code: device.device_code.clone(),
        machine_guid: device.machine_guid.clone(),
        is_vip: device.is_vip,
        iat: now,
        exp: now + DEVICE_TOKEN_TTL_SECS,
    };
    let device_token = sign_ed25519(&device_claims, state.security.tokens.signing_key())
        .map_err(|e| AppError::Internal(format!("sign device token failed: {e}")))?;

    Ok(Json(MachineRegisterApiResponse {
        device_code: device.device_code,
        is_vip: device.is_vip,
        relay_ws_url: state.config.relay_ws_url.clone(),
        heartbeat_interval_secs: HEARTBEAT_INTERVAL_SECS,
        device_token,
    }))
}

/// Binds the currently authenticated User Principal to a workstation after verifying
/// the local `workspace_host` IPC Ed25519 signature over `(device_code, user_id, client_device_id, nonce, issued_at_unix)`.
pub async fn bind_device(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(binding): Json<SignedDeviceBinding>,
) -> Result<Json<DeviceBindingResponse>, AppError> {
    let device_code = validate_device_code(&binding.device_code)?;
    if binding.user_id != claims.sub {
        let _ = record_security_event(
            &state.store,
            Some(claims.sub),
            Some(claims.dev),
            "security.device_bind_rejected",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "device",
            None,
            serde_json::json!({ "device_code": device_code, "reason": "user_id_mismatch" }),
        )
        .await;
        return Err(AppError::Forbidden(
            "binding user_id does not match authenticated user".to_string(),
        ));
    }
    if binding.nonce.trim().is_empty() {
        return Err(AppError::BadRequest("nonce is required".to_string()));
    }
    let now = Utc::now();
    if (now.timestamp() - binding.issued_at_unix).abs() > DEVICE_BINDING_SKEW_SECS {
        return Err(AppError::Unauthorized(
            "device binding timestamp outside allowed window".to_string(),
        ));
    }

    let device = load_device(&state.store, &device_code)
        .await?
        .ok_or_else(|| AppError::NotFound("device not registered".to_string()))?;
    let Some(pk_b64) = device.machine_public_key_b64.as_deref() else {
        return Err(AppError::Forbidden(
            "device has no registered machine key".to_string(),
        ));
    };
    let pk = decode_verifying_key(pk_b64)?;
    let sig = decode_signature(&binding.machine_signature_b64)?;
    let canonical = device_binding_signing_bytes(
        &device_code,
        binding.user_id,
        binding.client_device_id,
        binding.nonce.trim(),
        binding.issued_at_unix,
    );
    if pk.verify(&canonical, &sig).is_err() {
        let _ = record_security_event(
            &state.store,
            Some(claims.sub),
            Some(claims.dev),
            "security.device_bind_rejected",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "device",
            None,
            serde_json::json!({ "device_code": device_code, "reason": "invalid_machine_signature" }),
        )
        .await;
        return Err(AppError::Forbidden(
            "invalid machine signature for device binding".to_string(),
        ));
    }

    let expires_at = now + Duration::hours(DEVICE_BINDING_TTL_HOURS);
    match &state.store {
        DataStore::Memory(mem) => {
            mem.bind_device_active_user(
                &device_code,
                claims.sub,
                binding.client_device_id,
                expires_at,
            )
            .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO device_active_users (
                    device_code, user_id, client_device_id, bound_at, last_heartbeat_at, expires_at
                ) VALUES ($1, $2, $3, $4, $4, $5)
                ON CONFLICT (device_code) DO UPDATE SET
                    user_id = EXCLUDED.user_id,
                    client_device_id = EXCLUDED.client_device_id,
                    bound_at = EXCLUDED.bound_at,
                    last_heartbeat_at = EXCLUDED.last_heartbeat_at,
                    expires_at = EXCLUDED.expires_at"#,
            )
            .bind(&device_code)
            .bind(claims.sub)
            .bind(binding.client_device_id)
            .bind(now)
            .bind(expires_at)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.device_bound",
        AuditCategory::Remote,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "device_code": device_code, "client_device_id": binding.client_device_id }),
    )
    .await;

    Ok(Json(DeviceBindingResponse {
        device_code,
        user_id: claims.sub,
        client_device_id: binding.client_device_id,
        bound_at: now,
        expires_at,
    }))
}

pub async fn unbind_device(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<UnbindDeviceRequest>,
) -> Result<Json<UnbindResponse>, AppError> {
    let device_code = validate_device_code(&req.device_code)?;
    let unbound = match &state.store {
        DataStore::Memory(mem) => {
            mem.unbind_device_active_user(&device_code, claims.sub, req.client_device_id)
                .await
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "DELETE FROM device_active_users WHERE device_code = $1 AND user_id = $2 AND client_device_id = $3",
            )
            .bind(&device_code)
            .bind(claims.sub)
            .bind(req.client_device_id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            res.rows_affected() > 0
        }
    };
    if unbound {
        let _ = record_audit_event_ex(
            &state.store,
            Some(claims.sub),
            Some(claims.dev),
            "remote.device_unbound",
            AuditCategory::Remote,
            AuditSeverity::Info,
            AuditOutcome::Success,
            "device",
            None,
            serde_json::json!({ "device_code": device_code }),
        )
        .await;
    }
    Ok(Json(UnbindResponse { unbound }))
}

pub async fn get_user_active_device(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(target_user_id): Path<Uuid>,
) -> Result<Json<ActiveDeviceResponse>, AppError> {
    let access = resolve_user_access(&state, claims.sub).await?;
    if !access.has_permission(Permission::DevicesView)
        && !access.has_permission(Permission::DevicesControl)
    {
        return Err(AppError::Forbidden(
            "missing devices:view or devices:control permission".to_string(),
        ));
    }

    let now = Utc::now();
    let result = match &state.store {
        DataStore::Memory(mem) => mem
            .get_active_device_for_user(target_user_id, now)
            .await
            .map(|(b, d)| ActiveDeviceResponse {
                user_id: b.user_id,
                device_code: d.device_code,
                hostname: d.hostname,
                is_online: d.is_online,
                is_vip: d.is_vip,
                bound_at: b.bound_at,
                expires_at: b.expires_at,
            }),
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                r#"SELECT b.user_id, d.device_code, d.hostname, d.is_online, d.is_vip, b.bound_at, b.expires_at
                   FROM device_active_users b
                   JOIN devices d ON d.device_code = b.device_code
                   WHERE b.user_id = $1 AND b.expires_at > $2
                   ORDER BY b.expires_at DESC
                   LIMIT 1"#,
            )
            .bind(target_user_id)
            .bind(now)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            row.map(|r| ActiveDeviceResponse {
                user_id: r.get("user_id"),
                device_code: r.get("device_code"),
                hostname: r.get("hostname"),
                is_online: r.get("is_online"),
                is_vip: r.get("is_vip"),
                bound_at: r.get("bound_at"),
                expires_at: r.get("expires_at"),
            })
        }
    };

    result
        .map(Json)
        .ok_or_else(|| AppError::NotFound("no active device bound for user".to_string()))
}

fn default_desktop_mode() -> String {
    "desktop".to_string()
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
pub enum CompatRemoteSessionRequest {
    Canonical(RemoteSessionRequest),
    Legacy {
        target_device_code: String,
        #[serde(default = "default_desktop_mode")]
        mode: String,
        #[serde(default)]
        support_ticket_id: Option<i64>,
    },
}

#[derive(Debug, Serialize)]
pub struct RemoteSessionCompatEndpoints {
    pub lan_ws: String,
}

#[derive(Debug, Serialize)]
pub struct RemoteSessionCompatResponse {
    #[serde(flatten)]
    pub canonical: RemoteSessionIssuedResponse,
    pub session_token: String,
    pub is_vip: bool,
    pub auto_auth_allowed: bool,
    pub endpoints: RemoteSessionCompatEndpoints,
}

async fn issue_remote_session_token_inner(
    state: &AppState,
    claims: &AccessTokenClaims,
    req: RemoteSessionRequest,
) -> Result<RemoteSessionIssuedResponse, AppError> {
    let mode = validate_mode(&req.mode)?;
    let access = resolve_user_access(state, claims.sub).await?;
    let effective_perms = access.permissions_vec();
    let now_dt = Utc::now();

    let (target_device_code, explicit_target_user_id) = match req.target {
        RemoteSessionTarget::DeviceCode { device_code } => {
            (validate_device_code(&device_code)?, None)
        }
        RemoteSessionTarget::UserId { user_id } => {
            let found = match &state.store {
                DataStore::Memory(mem) => mem
                    .get_active_device_for_user(user_id, now_dt)
                    .await
                    .map(|(_, d)| d.device_code),
                DataStore::Postgres(pool) => sqlx::query_scalar::<_, String>(
                    r#"SELECT device_code FROM device_active_users
                       WHERE user_id = $1 AND expires_at > $2
                       ORDER BY expires_at DESC LIMIT 1"#,
                )
                .bind(user_id)
                .bind(now_dt)
                .fetch_optional(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?,
            };
            let code = found
                .ok_or_else(|| AppError::NotFound("no active device bound for user".to_string()))?;
            (code, Some(user_id))
        }
    };

    let device = load_device(&state.store, &target_device_code)
        .await?
        .ok_or_else(|| AppError::NotFound("target device not found".to_string()))?;
    if device.disabled {
        return Err(AppError::Forbidden("target device is disabled".to_string()));
    }

    let in_vip_allowlist =
        is_user_in_vip_allowlist(&state.store, &target_device_code, claims.sub).await?;
    if !can_control_device(&effective_perms, device.is_vip, in_vip_allowlist) {
        let _ = record_security_event(
            &state.store,
            Some(claims.sub),
            Some(claims.dev),
            "security.remote_denied",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "device",
            None,
            serde_json::json!({
                "target_device_code": target_device_code,
                "is_vip": device.is_vip,
                "mode": mode,
                "support_ticket_id": req.support_ticket_id,
            }),
        )
        .await;
        return Err(AppError::Forbidden(
            "not authorized to control target device".to_string(),
        ));
    }

    let active_target_user_id = match explicit_target_user_id {
        Some(uid) => Some(uid),
        None => load_active_user_id_for_device(&state.store, &target_device_code, now_dt).await?,
    };

    let session_id = Uuid::now_v7();
    let session_code = session_id.to_string();
    let now_unix = now_dt.timestamp();
    let relay_claims = RelaySessionClaims {
        sub: claims.sub.to_string(),
        actor_name: access.full_name.clone(),
        target_device_code: target_device_code.clone(),
        session_id: session_code.clone(),
        mode: mode.clone(),
        is_vip: device.is_vip,
        auto_auth_allowed: true,
        iat: now_unix,
        exp: now_unix + RELAY_SESSION_TOKEN_TTL_SECS,
    };
    let relay_token = sign_ed25519(&relay_claims, state.security.tokens.signing_key())
        .map_err(|e| AppError::Internal(format!("sign relay token failed: {e}")))?;

    match &state.store {
        DataStore::Memory(mem) => {
            mem.record_remote_session(RemoteSessionRecord {
                id: session_id,
                session_code: session_code.clone(),
                actor_user_id: claims.sub,
                target_device_code: target_device_code.clone(),
                active_target_user_id,
                mode: mode.clone(),
                is_vip_target: device.is_vip,
                support_ticket_id: req.support_ticket_id,
                status: "issued".to_string(),
                started_at: now_dt,
                ended_at: None,
            })
            .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO remote_sessions (
                    id, session_code, actor_user_id, target_device_code, active_target_user_id,
                    mode, is_vip_target, support_ticket_id, status, started_at
                ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'issued', $9)"#,
            )
            .bind(session_id)
            .bind(&session_code)
            .bind(claims.sub)
            .bind(&target_device_code)
            .bind(active_target_user_id)
            .bind(&mode)
            .bind(device.is_vip)
            .bind(req.support_ticket_id)
            .bind(now_dt)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }

    let device_password = decrypt_device_password(state, &target_device_code).await?;

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.session_issued",
        AuditCategory::Remote,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "remote_session",
        Some(session_id),
        serde_json::json!({
            "target_device_code": target_device_code,
            "active_target_user_id": active_target_user_id,
            "is_vip_target": device.is_vip,
            "mode": mode,
            "support_ticket_id": req.support_ticket_id,
            "has_managed_password": device_password.is_some(),
        }),
    )
    .await;

    Ok(RemoteSessionIssuedResponse {
        session_id,
        target_device_code,
        active_target_user_id,
        relay_token,
        relay_ws_url: state.config.relay_ws_url.clone(),
        expires_in_seconds: RELAY_SESSION_TOKEN_TTL_SECS,
        is_vip_target: device.is_vip,
        device_password,
    })
}

/// Issues a 60-second Ed25519 Relay Session JWT for an authorized technician.
/// Supports targeting by either `device_code` or logged-in `user_id` ("Điều khiển máy nhân viên này").
/// No forced manual confirmation popup (`auto_auth_allowed: true`); security is enforced fail-closed
/// via RBAC + VIP allowlist + E2EE + immutable hash-chained audit log.
pub async fn issue_remote_session_token(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<RemoteSessionRequest>,
) -> Result<Json<RemoteSessionIssuedResponse>, AppError> {
    let issued = issue_remote_session_token_inner(&state, &claims, req).await?;
    Ok(Json(issued))
}

/// Backward-compatible `/api/remote/session-token` handler for cached older WebAdmin bundles.
/// Enforces identical fail-closed RBAC, VIP allowlist, disabled check, Ed25519 signing, and audit logging.
pub async fn issue_remote_session_token_compat(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<CompatRemoteSessionRequest>,
) -> Result<Json<RemoteSessionCompatResponse>, AppError> {
    let canonical_req = match req {
        CompatRemoteSessionRequest::Canonical(r) => r,
        CompatRemoteSessionRequest::Legacy {
            target_device_code,
            mode,
            support_ticket_id,
        } => RemoteSessionRequest {
            target: RemoteSessionTarget::DeviceCode {
                device_code: target_device_code,
            },
            mode,
            support_ticket_id,
        },
    };
    let issued = issue_remote_session_token_inner(&state, &claims, canonical_req).await?;
    let session_token = issued.relay_token.clone();
    let is_vip = issued.is_vip_target;
    let lan_ws = issued.relay_ws_url.clone();
    Ok(Json(RemoteSessionCompatResponse {
        canonical: issued,
        session_token,
        is_vip,
        auto_auth_allowed: true,
        endpoints: RemoteSessionCompatEndpoints { lan_ws },
    }))
}

/// Returns the decrypted managed password for a target device to an authorized admin/technician.
/// Strictly enforces RBAC (`devices:control`) and VIP allowlist, and NEVER logs plaintext passwords.
pub async fn fetch_device_credential(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DeviceCredentialRequest>,
) -> Result<Json<DeviceCredentialResponse>, AppError> {
    let access = resolve_user_access(&state, claims.sub).await?;
    let effective_perms = access.permissions_vec();

    let device = if let Some(ref raw_code) = req.device_code
        && !raw_code.trim().is_empty()
    {
        let code = validate_device_code(raw_code)?;
        load_device(&state.store, &code).await?
    } else if let Some(ref raw_ip) = req.ip_address
        && !raw_ip.trim().is_empty()
    {
        let ip = clean_register_ip(Some(raw_ip))
            .ok_or_else(|| AppError::BadRequest("invalid ip_address".to_string()))?;
        load_device_by_ip(&state.store, &ip).await?
    } else {
        return Err(AppError::BadRequest(
            "device_code or ip_address is required".to_string(),
        ));
    };

    let device = device.ok_or_else(|| AppError::NotFound("target device not found".to_string()))?;
    if device.disabled {
        return Err(AppError::Forbidden("target device is disabled".to_string()));
    }

    let in_vip_allowlist =
        is_user_in_vip_allowlist(&state.store, &device.device_code, claims.sub).await?;
    if !can_control_device(&effective_perms, device.is_vip, in_vip_allowlist) {
        let _ = record_security_event(
            &state.store,
            Some(claims.sub),
            Some(claims.dev),
            "security.remote_credential_denied",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "device",
            None,
            serde_json::json!({
                "device_code": device.device_code,
                "is_vip": device.is_vip,
            }),
        )
        .await;
        return Err(AppError::Forbidden(
            "not authorized to retrieve device credential".to_string(),
        ));
    }

    let password = decrypt_device_password(&state, &device.device_code).await?;
    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.credential_fetched",
        AuditCategory::Remote,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({
            "device_code": device.device_code,
            "is_vip": device.is_vip,
            "has_password": password.is_some(),
        }),
    )
    .await;

    Ok(Json(DeviceCredentialResponse {
        device_code: device.device_code,
        hostname: device.hostname,
        ip_address: device.ip_address,
        password,
        is_vip: device.is_vip,
    }))
}

pub async fn set_device_vip(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(device_code): Path<String>,
    Json(req): Json<SetDeviceVipRequest>,
) -> Result<Json<DeviceVipResponse>, AppError> {
    let device_code = validate_device_code(&device_code)?;
    let access = resolve_user_access(&state, claims.sub).await?;
    if !access.has_permission(Permission::DevicesVipManage) {
        return Err(AppError::Forbidden(
            "missing devices:vip_manage permission".to_string(),
        ));
    }

    match &state.store {
        DataStore::Memory(mem) => {
            mem.set_device_vip(&device_code, req.is_vip).await?;
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE devices SET is_vip = $1, updated_at = NOW() WHERE device_code = $2",
            )
            .bind(req.is_vip)
            .bind(&device_code)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("device not found".to_string()));
            }
        }
    }

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.device_vip_updated",
        AuditCategory::Remote,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "device_code": device_code, "is_vip": req.is_vip }),
    )
    .await;

    Ok(Json(DeviceVipResponse {
        device_code,
        is_vip: req.is_vip,
    }))
}

pub async fn grant_vip_access(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path((device_code, target_user_id)): Path<(String, Uuid)>,
) -> Result<Json<VipAccessResponse>, AppError> {
    let device_code = validate_device_code(&device_code)?;
    let access = resolve_user_access(&state, claims.sub).await?;
    if !access.has_permission(Permission::DevicesVipManage) {
        return Err(AppError::Forbidden(
            "missing devices:vip_manage permission".to_string(),
        ));
    }

    match &state.store {
        DataStore::Memory(mem) => {
            mem.grant_device_vip_access(&device_code, target_user_id)
                .await?;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO device_admin_access (device_code, user_id, granted_by)
                   VALUES ($1, $2, $3)
                   ON CONFLICT (device_code, user_id) DO NOTHING"#,
            )
            .bind(&device_code)
            .bind(target_user_id)
            .bind(claims.sub)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }

    Ok(Json(VipAccessResponse {
        device_code,
        user_id: target_user_id,
        allowed: true,
    }))
}

pub async fn revoke_vip_access(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path((device_code, target_user_id)): Path<(String, Uuid)>,
) -> Result<Json<VipAccessResponse>, AppError> {
    let device_code = validate_device_code(&device_code)?;
    let access = resolve_user_access(&state, claims.sub).await?;
    if !access.has_permission(Permission::DevicesVipManage) {
        return Err(AppError::Forbidden(
            "missing devices:vip_manage permission".to_string(),
        ));
    }

    match &state.store {
        DataStore::Memory(mem) => {
            mem.revoke_device_vip_access(&device_code, target_user_id)
                .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM device_admin_access WHERE device_code = $1 AND user_id = $2")
                .bind(&device_code)
                .bind(target_user_id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }

    Ok(Json(VipAccessResponse {
        device_code,
        user_id: target_user_id,
        allowed: false,
    }))
}
