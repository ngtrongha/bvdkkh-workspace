use crate::error::AppError;
use crate::modules::access::{load_all_departments, resolve_user_access};
use crate::modules::audit::{record_audit_event, record_security_event};
use crate::security::{
    RequireAuth, hash_password_async, is_legacy_bcrypt_hash, sha256_hex, verify_password_async,
};
use crate::state::AppState;
use crate::store::DataStore;
use axum::{Json, extract::State, response::IntoResponse};
use chrono::{DateTime, Utc};
use hmac::{Hmac, Mac};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha1::Sha1;
use shared_protocol::auth::{
    ActivateAccountRequest, AuthResponse, ConfirmTfaEnrollRequest, LoginRequest, MeProfileDto,
    RefreshTokenRequest, UserRole,
};
use shared_protocol::auth::{AuditOutcome, AuditSeverity};
use shared_protocol::crypto::EnvelopePayload;
use sqlx::Row;
use uuid::Uuid;
use workspace_crypto::{sign_ed25519, verify_ed25519};

const BASE32_ALPHABET: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
const TFA_LOGIN_TICKET_TTL_SECS: i64 = 300;
const TFA_SETUP_TICKET_TTL_SECS: i64 = 600;

pub fn base32_encode(data: &[u8]) -> String {
    let mut out = String::with_capacity((data.len() * 8).div_ceil(5));
    let mut buf: u16 = 0;
    let mut bits: u8 = 0;
    for &b in data {
        buf = (buf << 8) | u16::from(b);
        bits += 8;
        while bits >= 5 {
            bits -= 5;
            let idx = ((buf >> bits) & 0x1F) as usize;
            out.push(BASE32_ALPHABET[idx] as char);
        }
    }
    if bits > 0 {
        let idx = ((buf << (5 - bits)) & 0x1F) as usize;
        out.push(BASE32_ALPHABET[idx] as char);
    }
    out
}

fn base32_decode(encoded: &str) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut buf: u16 = 0;
    let mut bits: u8 = 0;
    for ch in encoded.bytes() {
        if ch == b'=' || ch.is_ascii_whitespace() || ch == b'-' {
            continue;
        }
        let upper = ch.to_ascii_uppercase();
        let val = match upper {
            b'A'..=b'Z' => upper - b'A',
            b'2'..=b'7' => 26 + (upper - b'2'),
            _ => return None,
        };
        buf = (buf << 5) | u16::from(val);
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push(((buf >> bits) & 0xFF) as u8);
        }
    }
    Some(out)
}

fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

pub fn totp_code_at(secret: &[u8], counter: u64) -> String {
    let mut mac = Hmac::<Sha1>::new_from_slice(secret).expect("HMAC-SHA1 accepts any key len");
    mac.update(&counter.to_be_bytes());
    let digest = mac.finalize().into_bytes();
    let offset = (digest[19] & 0x0F) as usize;
    let bin = (u32::from(digest[offset] & 0x7F) << 24)
        | (u32::from(digest[offset + 1]) << 16)
        | (u32::from(digest[offset + 2]) << 8)
        | u32::from(digest[offset + 3]);
    format!("{:06}", bin % 1_000_000)
}

/// Verifies a 6-digit RFC 6238 TOTP code against a Base32 secret (±1 30s window, constant-time).
pub fn verify_totp_code(secret_b32: &str, code: &str) -> bool {
    let trimmed = code.trim();
    if trimmed.len() != 6 || !trimmed.bytes().all(|b| b.is_ascii_digit()) {
        return false;
    }
    let Some(secret) = base32_decode(secret_b32) else {
        return false;
    };
    if secret.is_empty() {
        return false;
    }
    let now_step = Utc::now().timestamp().max(0) as u64 / 30;
    let mut matched = 0u8;
    for delta in [-1i64, 0, 1] {
        let step = (now_step as i64 + delta).max(0) as u64;
        let expected = totp_code_at(&secret, step);
        if constant_time_eq(expected.as_bytes(), trimmed.as_bytes()) {
            matched |= 1;
        }
    }
    matched == 1
}

pub fn url_encode_component(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for b in raw.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

pub fn generate_totp_secret_and_url(employee_code: &str) -> (String, String) {
    let mut raw = [0u8; 20];
    rand::thread_rng().fill_bytes(&mut raw);
    let key = base32_encode(&raw);
    let label = url_encode_component(employee_code.trim());
    let issuer = url_encode_component("BVDKKH Workspace");
    let url = format!("otpauth://totp/{issuer}:{label}?secret={key}&issuer={issuer}");
    (key, url)
}

pub fn encrypt_totp_secret(state: &AppState, secret_b32: &str) -> Result<Vec<u8>, AppError> {
    let payload = state
        .security
        .envelope
        .encrypt(secret_b32.trim().as_bytes())?;
    serde_json::to_vec(&payload).map_err(|e| AppError::Internal(format!("totp encode: {e}")))
}

pub fn decrypt_totp_secret(state: &AppState, secret_enc: &[u8]) -> Result<String, AppError> {
    let payload: EnvelopePayload = serde_json::from_slice(secret_enc)
        .map_err(|e| AppError::Internal(format!("totp decode: {e}")))?;
    let plain = state.security.envelope.decrypt(&payload)?;
    String::from_utf8(plain).map_err(|_| AppError::Internal("totp utf8 invalid".to_string()))
}

#[derive(Debug, Serialize, Deserialize)]
struct TfaLoginTicketClaims {
    sub: Uuid,
    emp: String,
    purpose: String,
    iat: i64,
    exp: i64,
}

#[derive(Debug, Serialize, Deserialize)]
struct TfaSetupTicketClaims {
    sub: Uuid,
    emp: String,
    purpose: String,
    secret_enc: Vec<u8>,
    iat: i64,
    exp: i64,
}

fn generate_refresh_token() -> String {
    let mut raw = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut raw);
    hex::encode(raw)
}

#[derive(Serialize)]
pub struct LogoutResponse {
    pub revoked: bool,
}

async fn enrich_auth_response(
    state: &AppState,
    access_token: String,
    refresh_token: String,
    user_id: Uuid,
    must_change_password: bool,
) -> Result<AuthResponse, AppError> {
    let access = resolve_user_access(state, user_id).await?;
    let all_depts = load_all_departments(state).await.unwrap_or_default();
    let live_presence = state.hub.presence_of(user_id).await;
    let presence = if live_presence == shared_protocol::org::PresenceStatus::Offline {
        access.presence_preference
    } else {
        live_presence
    };

    Ok(AuthResponse {
        access_token,
        refresh_token,
        expires_in_seconds: state.security.tokens.ttl_seconds(),
        user_id: access.user_id,
        employee_code: access.employee_code.clone(),
        full_name: access.full_name.clone(),
        role: access.role,
        must_change_password,
        issued_at: Utc::now(),
        title: access.title.clone(),
        department_id: access.department_id,
        position_id: access.position_id,
        position_code: access.position_code.clone(),
        position_name: access.position_name.clone(),
        position_level: access.position_level,
        is_super_admin: access.is_super_admin(),
        totp_enabled: access.totp_enabled,
        permissions: access.permissions_vec(),
        effective_visibility_scope: access.effective_scope,
        visible_department_ids: access.visible_department_ids_vec(&all_depts),
        avatar_version: access.avatar_version,
        presence,
    })
}

pub async fn me(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<MeProfileDto>, AppError> {
    let access = resolve_user_access(&state, claims.sub).await?;
    let all_depts = load_all_departments(&state).await.unwrap_or_default();
    let presence = state.hub.presence_of(claims.sub).await;
    Ok(Json(MeProfileDto {
        id: access.user_id,
        employee_code: access.employee_code.clone(),
        full_name: access.full_name.clone(),
        title: access.title.clone(),
        department_id: access.department_id,
        role: access.role,
        position_id: access.position_id,
        position_code: access.position_code.clone(),
        position_name: access.position_name.clone(),
        position_level: access.position_level,
        is_super_admin: access.is_super_admin(),
        totp_enabled: access.totp_enabled,
        permissions: access.permissions_vec(),
        effective_visibility_scope: access.effective_scope,
        visible_department_ids: access.visible_department_ids_vec(&all_depts),
        avatar_version: access.avatar_version,
        presence: if presence == shared_protocol::org::PresenceStatus::Offline {
            access.presence_preference
        } else {
            presence
        },
    }))
}

async fn issue_session_for_user(
    state: &AppState,
    user_id: Uuid,
    employee_code: &str,
    role: UserRole,
    must_change_password: bool,
    device: &shared_protocol::auth::DeviceRegistration,
) -> Result<AuthResponse, AppError> {
    let refresh_token = match &state.store {
        DataStore::Memory(mem) => mem.issue_device_session(user_id, device.device_id).await?,
        DataStore::Postgres(pool) => {
            let rt = generate_refresh_token();
            let refresh_hash = sha256_hex(rt.as_bytes());
            let family_id = Uuid::now_v7();
            sqlx::query(
                r#"
                INSERT INTO user_devices (device_id, user_id, machine_name, os_platform, app_version, refresh_token_hash, token_family_id, revoked_at, last_seen_at)
                VALUES ($1, $2, $3, $4, $5, $6, $7, NULL, NOW())
                ON CONFLICT (user_id, device_id)
                DO UPDATE SET
                    machine_name = EXCLUDED.machine_name,
                    os_platform = EXCLUDED.os_platform,
                    app_version = EXCLUDED.app_version,
                    refresh_token_hash = EXCLUDED.refresh_token_hash,
                    token_family_id = EXCLUDED.token_family_id,
                    revoked_at = NULL,
                    last_seen_at = NOW()
                "#,
            )
            .bind(device.device_id)
            .bind(user_id)
            .bind(&device.machine_name)
            .bind(&device.os_platform)
            .bind(&device.app_version)
            .bind(&refresh_hash)
            .bind(family_id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(format!("device upsert failed: {e}")))?;
            rt
        }
    };
    let access_token =
        state
            .security
            .tokens
            .issue_access_token(user_id, employee_code, role, device.device_id)?;
    enrich_auth_response(
        state,
        access_token,
        refresh_token,
        user_id,
        must_change_password,
    )
    .await
}

pub async fn login(
    State(state): State<AppState>,
    Json(req): Json<LoginRequest>,
) -> Result<axum::response::Response, AppError> {
    let ticket_opt = req
        .tfa_ticket
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let mut employee_code = req.employee_code.trim().to_uppercase();

    // 1. Authenticate user either via Ed25519-signed tfa_ticket OR employee_code + Argon2id password.
    let (user_id, role, must_change_password, totp_enabled, totp_secret_enc) = if let Some(ticket) =
        ticket_opt
    {
        let verifying_key = state.security.tokens.signing_key().verifying_key();
        let claims =
            verify_ed25519::<TfaLoginTicketClaims>(ticket, &verifying_key, Utc::now().timestamp())
                .map_err(|_| {
                    AppError::Unauthorized(
                        "Phiên xác thực 2FA không hợp lệ hoặc đã hết hạn".to_string(),
                    )
                })?;
        if claims.purpose != "tfa_login" {
            return Err(AppError::Unauthorized(
                "Invalid 2FA ticket purpose".to_string(),
            ));
        }
        if !employee_code.is_empty() && !employee_code.eq_ignore_ascii_case(&claims.emp) {
            return Err(AppError::Unauthorized("2FA ticket mismatch".to_string()));
        }
        employee_code = claims.emp;
        let rl_key = format!("auth:tfa:{employee_code}");
        if let Err(err) = state.infra.check_auth_rate_limit(&rl_key, 10, 300).await {
            let _ = record_security_event(
                &state.store,
                Some(claims.sub),
                Some(req.device.device_id),
                "auth.tfa_rate_limited",
                AuditSeverity::Warning,
                AuditOutcome::Denied,
                "user",
                Some(claims.sub),
                serde_json::json!({ "employee_code": employee_code }),
            )
            .await;
            return Err(err);
        }
        match &state.store {
            DataStore::Memory(mem) => {
                let (te, sec, status, must_pw) = mem
                    .get_user_totp_state(claims.sub)
                    .await
                    .ok_or_else(|| AppError::Unauthorized("Invalid credentials".to_string()))?;
                if status != shared_protocol::auth::AccountStatus::Active {
                    return Err(AppError::Forbidden("Account is not active".to_string()));
                }
                let acc = resolve_user_access(&state, claims.sub).await?;
                (claims.sub, acc.role, must_pw, te, sec)
            }
            DataStore::Postgres(pool) => {
                let row = sqlx::query(
                        "SELECT id, role, status, must_change_password, totp_enabled, totp_secret_enc FROM users WHERE id = $1",
                    )
                    .bind(claims.sub)
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(format!("tfa user lookup failed: {e}")))?
                    .ok_or_else(|| AppError::Unauthorized("Invalid credentials".to_string()))?;
                let status: String = row.get("status");
                if status != "active" {
                    return Err(AppError::Forbidden("Account is not active".to_string()));
                }
                let role = UserRole::from_db_str(&row.get::<String, _>("role"));
                (
                    row.get("id"),
                    role,
                    row.get("must_change_password"),
                    row.get("totp_enabled"),
                    row.get("totp_secret_enc"),
                )
            }
        }
    } else {
        if employee_code.is_empty() || req.password.is_empty() {
            return Err(AppError::BadRequest(
                "Employee code and password are required".to_string(),
            ));
        }
        let rl_key = format!("auth:login:{employee_code}");
        if let Err(err) = state.infra.check_auth_rate_limit(&rl_key, 10, 300).await {
            let _ = record_security_event(
                &state.store,
                None,
                Some(req.device.device_id),
                "auth.rate_limited",
                AuditSeverity::Warning,
                AuditOutcome::Denied,
                "user",
                None,
                serde_json::json!({ "employee_code": employee_code, "endpoint": "login" }),
            )
            .await;
            return Err(err);
        }
        match &state.store {
            DataStore::Memory(mem) => {
                let user = match mem
                    .verify_user_credentials_without_session(&employee_code, &req.password)
                    .await
                {
                    Ok(u) => u,
                    Err(err) => {
                        let _ = record_security_event(
                            &state.store,
                            None,
                            Some(req.device.device_id),
                            "auth.login_failed",
                            AuditSeverity::Warning,
                            AuditOutcome::Failure,
                            "user",
                            None,
                            serde_json::json!({
                                "employee_code": employee_code,
                                "reason": err.to_string(),
                                "platform": req.device.os_platform,
                            }),
                        )
                        .await;
                        return Err(err);
                    }
                };
                (
                    user.id,
                    user.role,
                    user.must_change_password,
                    user.totp_enabled,
                    user.totp_secret_enc,
                )
            }
            DataStore::Postgres(pool) => {
                let row = sqlx::query(
                    r#"
                        SELECT id, employee_code, password_hash, role, status, must_change_password,
                               totp_enabled, totp_secret_enc
                        FROM users
                        WHERE LOWER(employee_code) = LOWER($1)
                        "#,
                )
                .bind(&employee_code)
                .fetch_optional(pool)
                .await
                .map_err(|e| AppError::Internal(format!("login query failed: {e}")))?;

                let Some(row) = row else {
                    let _ = record_security_event(
                        &state.store,
                        None,
                        Some(req.device.device_id),
                        "auth.login_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Failure,
                        "user",
                        None,
                        serde_json::json!({
                            "employee_code": employee_code,
                            "reason": "unknown_user",
                            "platform": req.device.os_platform,
                        }),
                    )
                    .await;
                    return Err(AppError::Unauthorized("Invalid credentials".to_string()));
                };

                let user_id: Uuid = row.get("id");
                let status: String = row.get("status");
                if status != "active" {
                    let _ = record_security_event(
                        &state.store,
                        Some(user_id),
                        Some(req.device.device_id),
                        "auth.login_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Denied,
                        "user",
                        Some(user_id),
                        serde_json::json!({
                            "employee_code": employee_code,
                            "reason": "account_not_active",
                            "status": status,
                        }),
                    )
                    .await;
                    return Err(AppError::Forbidden(
                        "Account is not active. Please contact IT Admin.".to_string(),
                    ));
                }
                let stored_hash: Option<String> = row.get("password_hash");
                let Some(hash) = stored_hash else {
                    let _ = record_security_event(
                        &state.store,
                        Some(user_id),
                        Some(req.device.device_id),
                        "auth.login_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Denied,
                        "user",
                        Some(user_id),
                        serde_json::json!({
                            "employee_code": employee_code,
                            "reason": "requires_activation",
                        }),
                    )
                    .await;
                    return Err(AppError::Forbidden(
                        "Account requires activation first".to_string(),
                    ));
                };
                if !verify_password_async(req.password.clone(), hash.clone()).await? {
                    let _ = record_security_event(
                        &state.store,
                        Some(user_id),
                        Some(req.device.device_id),
                        "auth.login_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Failure,
                        "user",
                        Some(user_id),
                        serde_json::json!({
                            "employee_code": employee_code,
                            "reason": "invalid_password",
                            "platform": req.device.os_platform,
                        }),
                    )
                    .await;
                    return Err(AppError::Unauthorized("Invalid credentials".to_string()));
                }
                if is_legacy_bcrypt_hash(&hash)
                    && let Ok(upgraded) = hash_password_async(req.password.clone()).await
                {
                    let _ = sqlx::query(
                        "UPDATE users SET password_hash = $1, updated_at = NOW() WHERE id = $2",
                    )
                    .bind(upgraded)
                    .bind(user_id)
                    .execute(pool)
                    .await;
                }
                let role = UserRole::from_db_str(&row.get::<String, _>("role"));
                (
                    user_id,
                    role,
                    row.get("must_change_password"),
                    row.get("totp_enabled"),
                    row.get("totp_secret_enc"),
                )
            }
        }
    };

    // 2. Enforce 2FA verification when enabled (ALWAYS) or forced self-enrollment for privileged roles.
    let access = resolve_user_access(&state, user_id).await?;
    if totp_enabled {
        let code_opt = req
            .totp_code
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let Some(code) = code_opt else {
            let now = Utc::now().timestamp();
            let tfa_ticket = sign_ed25519(
                &TfaLoginTicketClaims {
                    sub: user_id,
                    emp: employee_code.clone(),
                    purpose: "tfa_login".to_string(),
                    iat: now,
                    exp: now + TFA_LOGIN_TICKET_TTL_SECS,
                },
                state.security.tokens.signing_key(),
            )
            .map_err(|e| AppError::Internal(format!("sign tfa ticket failed: {e}")))?;
            return Ok(Json(serde_json::json!({
                "require_tfa": true,
                "tfa_ticket": tfa_ticket,
                "username": employee_code,
            }))
            .into_response());
        };
        let secret_enc = totp_secret_enc.ok_or_else(|| {
            AppError::Unauthorized("2FA secret missing. Please contact Super Admin.".to_string())
        })?;
        let secret_b32 = decrypt_totp_secret(&state, &secret_enc)?;
        if !verify_totp_code(&secret_b32, code) {
            let _ = record_security_event(
                &state.store,
                Some(user_id),
                Some(req.device.device_id),
                "auth.tfa_failed",
                AuditSeverity::Warning,
                AuditOutcome::Failure,
                "user",
                Some(user_id),
                serde_json::json!({ "employee_code": employee_code }),
            )
            .await;
            return Err(AppError::Unauthorized(
                "Mã OTP 2FA không chính xác hoặc đã hết hạn".to_string(),
            ));
        }
        state
            .infra
            .reset_auth_rate_limit(&format!("auth:tfa:{employee_code}"))
            .await;
    } else if state.config.enforce_admin_2fa && access.requires_mandatory_2fa() {
        let (tfa_secret, tfa_url) = generate_totp_secret_and_url(&employee_code);
        let secret_enc = encrypt_totp_secret(&state, &tfa_secret)?;
        let now = Utc::now().timestamp();
        let setup_ticket = sign_ed25519(
            &TfaSetupTicketClaims {
                sub: user_id,
                emp: employee_code.clone(),
                purpose: "tfa_setup".to_string(),
                secret_enc,
                iat: now,
                exp: now + TFA_SETUP_TICKET_TTL_SECS,
            },
            state.security.tokens.signing_key(),
        )
        .map_err(|e| AppError::Internal(format!("sign tfa setup ticket failed: {e}")))?;
        return Ok(Json(serde_json::json!({
            "require_tfa_setup": true,
            "tfa_setup_ticket": setup_ticket,
            "tfa_secret": tfa_secret,
            "tfa_url": tfa_url,
            "username": employee_code,
        }))
        .into_response());
    }

    // 3. Issue session tokens.
    let auth = issue_session_for_user(
        &state,
        user_id,
        &employee_code,
        role,
        must_change_password,
        &req.device,
    )
    .await?;

    state
        .infra
        .reset_auth_rate_limit(&format!("auth:login:{employee_code}"))
        .await;
    state
        .infra
        .clear_device_revoked(auth.user_id, req.device.device_id)
        .await;

    let _ = record_audit_event(
        &state.store,
        Some(auth.user_id),
        Some(req.device.device_id),
        "auth.login",
        "user",
        Some(auth.user_id),
        serde_json::json!({ "platform": req.device.os_platform, "totp": totp_enabled }),
    )
    .await;

    Ok(Json(auth).into_response())
}

pub async fn confirm_tfa_enrollment(
    State(state): State<AppState>,
    Json(req): Json<ConfirmTfaEnrollRequest>,
) -> Result<Json<AuthResponse>, AppError> {
    let verifying_key = state.security.tokens.signing_key().verifying_key();
    let claims = verify_ed25519::<TfaSetupTicketClaims>(
        req.tfa_setup_ticket.trim(),
        &verifying_key,
        Utc::now().timestamp(),
    )
    .map_err(|_| {
        AppError::Unauthorized("Phiên thiết lập 2FA không hợp lệ hoặc đã hết hạn".to_string())
    })?;
    if claims.purpose != "tfa_setup" {
        return Err(AppError::Unauthorized(
            "Invalid 2FA setup ticket purpose".to_string(),
        ));
    }

    let rl_key = format!("auth:tfa_enroll:{}", claims.sub);
    state.infra.check_auth_rate_limit(&rl_key, 10, 300).await?;

    let secret_b32 = decrypt_totp_secret(&state, &claims.secret_enc)?;
    if !verify_totp_code(&secret_b32, &req.totp_code) {
        let _ = record_security_event(
            &state.store,
            Some(claims.sub),
            Some(req.device.device_id),
            "auth.tfa_enroll_failed",
            AuditSeverity::Warning,
            AuditOutcome::Failure,
            "user",
            Some(claims.sub),
            serde_json::json!({ "employee_code": claims.emp }),
        )
        .await;
        return Err(AppError::Unauthorized(
            "Mã OTP xác nhận 2FA không chính xác hoặc đã hết hạn".to_string(),
        ));
    }

    let (role, must_change_password) = match &state.store {
        DataStore::Memory(mem) => {
            let (_, _, status, must_pw) = mem
                .get_user_totp_state(claims.sub)
                .await
                .ok_or_else(|| AppError::Unauthorized("User not found".to_string()))?;
            if status != shared_protocol::auth::AccountStatus::Active {
                return Err(AppError::Forbidden("Account is not active".to_string()));
            }
            mem.set_user_totp_enabled(claims.sub, true, Some(claims.secret_enc.clone()))
                .await?;
            let acc = resolve_user_access(&state, claims.sub).await?;
            (acc.role, must_pw)
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "UPDATE users SET totp_enabled = TRUE, totp_secret_enc = $2, updated_at = NOW() WHERE id = $1 AND status = 'active' RETURNING role, must_change_password",
            )
            .bind(claims.sub)
            .bind(&claims.secret_enc)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(format!("persist tfa enrollment failed: {e}")))?
            .ok_or_else(|| AppError::Forbidden("Account is not active".to_string()))?;
            (
                UserRole::from_db_str(&row.get::<String, _>("role")),
                row.get::<bool, _>("must_change_password"),
            )
        }
    };

    state.infra.reset_auth_rate_limit(&rl_key).await;
    state
        .infra
        .reset_auth_rate_limit(&format!("auth:login:{}", claims.emp))
        .await;

    let _ = record_audit_event(
        &state.store,
        Some(claims.sub),
        Some(req.device.device_id),
        "auth.tfa_enrolled",
        "user",
        Some(claims.sub),
        serde_json::json!({ "employee_code": claims.emp }),
    )
    .await;

    let auth = issue_session_for_user(
        &state,
        claims.sub,
        &claims.emp,
        role,
        must_change_password,
        &req.device,
    )
    .await?;
    Ok(Json(auth))
}

pub async fn activate(
    State(state): State<AppState>,
    Json(req): Json<ActivateAccountRequest>,
) -> Result<Json<AuthResponse>, AppError> {
    let employee_code = req.employee_code.trim().to_uppercase();
    if employee_code.is_empty() || req.activation_code.trim().is_empty() {
        return Err(AppError::BadRequest(
            "Employee code and activation code are required".to_string(),
        ));
    }
    let rl_key = format!("auth:activate:{employee_code}");
    if let Err(err) = state.infra.check_auth_rate_limit(&rl_key, 10, 300).await {
        let _ = record_security_event(
            &state.store,
            None,
            Some(req.device.device_id),
            "auth.rate_limited",
            AuditSeverity::Warning,
            AuditOutcome::Denied,
            "user",
            None,
            serde_json::json!({ "employee_code": employee_code, "endpoint": "activate" }),
        )
        .await;
        return Err(err);
    }
    let new_password_hash = hash_password_async(req.new_password.clone()).await?;

    let auth = match &state.store {
        DataStore::Memory(mem) => {
            let rec = match mem
                .activate(
                    &employee_code,
                    &req.activation_code,
                    new_password_hash,
                    &req.device,
                )
                .await
            {
                Ok(rec) => rec,
                Err(err) => {
                    let _ = record_security_event(
                        &state.store,
                        None,
                        Some(req.device.device_id),
                        "auth.activate_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Failure,
                        "user",
                        None,
                        serde_json::json!({ "employee_code": employee_code, "reason": err.to_string() }),
                    )
                    .await;
                    return Err(err);
                }
            };
            let access_token = state.security.tokens.issue_access_token(
                rec.user_id,
                &rec.employee_code,
                rec.role,
                req.device.device_id,
            )?;
            enrich_auth_response(&state, access_token, rec.refresh_token, rec.user_id, false)
                .await?
        }
        DataStore::Postgres(pool) => {
            let code_hash = sha256_hex(req.activation_code.trim().as_bytes());
            let mut tx = pool
                .begin()
                .await
                .map_err(|e| AppError::Internal(format!("begin tx failed: {e}")))?;

            let user_row = sqlx::query(
                "SELECT id, full_name, role FROM users WHERE employee_code = $1 FOR UPDATE",
            )
            .bind(&employee_code)
            .fetch_optional(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("user lookup failed: {e}")))?;

            let Some(user_row) = user_row else {
                let _ = record_security_event(
                    &state.store,
                    None,
                    Some(req.device.device_id),
                    "auth.activate_failed",
                    AuditSeverity::Warning,
                    AuditOutcome::Failure,
                    "user",
                    None,
                    serde_json::json!({ "employee_code": employee_code, "reason": "unknown_user" }),
                )
                .await;
                return Err(AppError::Unauthorized(
                    "Invalid activation request".to_string(),
                ));
            };

            let user_id: Uuid = user_row.get("id");
            let _full_name: String = user_row.get("full_name");
            let role = UserRole::from_db_str(&user_row.get::<String, _>("role"));

            let code_row = sqlx::query(
                "SELECT id, expires_at, used_at FROM activation_codes WHERE user_id = $1 AND code_hash = $2 FOR UPDATE",
            )
            .bind(user_id)
            .bind(&code_hash)
            .fetch_optional(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("activation lookup failed: {e}")))?;

            let Some(code_row) = code_row else {
                let _ = record_security_event(
                    &state.store,
                    Some(user_id),
                    Some(req.device.device_id),
                    "auth.activate_failed",
                    AuditSeverity::Warning,
                    AuditOutcome::Failure,
                    "user",
                    Some(user_id),
                    serde_json::json!({ "employee_code": employee_code, "reason": "invalid_code" }),
                )
                .await;
                return Err(AppError::Unauthorized(
                    "Invalid or expired activation code".to_string(),
                ));
            };

            let used_at: Option<DateTime<Utc>> = code_row.get("used_at");
            let expires_at: DateTime<Utc> = code_row.get("expires_at");
            if used_at.is_some() || expires_at < Utc::now() {
                let _ = record_security_event(
                    &state.store,
                    Some(user_id),
                    Some(req.device.device_id),
                    "auth.activate_failed",
                    AuditSeverity::Warning,
                    AuditOutcome::Failure,
                    "user",
                    Some(user_id),
                    serde_json::json!({
                        "employee_code": employee_code,
                        "reason": if used_at.is_some() { "code_used" } else { "code_expired" }
                    }),
                )
                .await;
                return Err(AppError::Unauthorized(
                    "Invalid or expired activation code".to_string(),
                ));
            }
            let code_id: Uuid = code_row.get("id");
            sqlx::query("UPDATE activation_codes SET used_at = NOW() WHERE id = $1")
                .bind(code_id)
                .execute(&mut *tx)
                .await
                .map_err(|e| AppError::Internal(format!("mark code used failed: {e}")))?;

            sqlx::query(
                "UPDATE users SET password_hash = $1, status = 'active', must_change_password = FALSE, updated_at = NOW() WHERE id = $2",
            )
            .bind(&new_password_hash)
            .bind(user_id)
            .execute(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("activate user failed: {e}")))?;

            let refresh_token = generate_refresh_token();
            let refresh_hash = sha256_hex(refresh_token.as_bytes());
            let family_id = Uuid::now_v7();
            sqlx::query(
                r#"
                INSERT INTO user_devices (device_id, user_id, machine_name, os_platform, app_version, refresh_token_hash, token_family_id, revoked_at, last_seen_at)
                VALUES ($1, $2, $3, $4, $5, $6, $7, NULL, NOW())
                ON CONFLICT (user_id, device_id)
                DO UPDATE SET refresh_token_hash = EXCLUDED.refresh_token_hash, token_family_id = EXCLUDED.token_family_id, revoked_at = NULL, last_seen_at = NOW()
                "#,
            )
            .bind(req.device.device_id)
            .bind(user_id)
            .bind(&req.device.machine_name)
            .bind(&req.device.os_platform)
            .bind(&req.device.app_version)
            .bind(&refresh_hash)
            .bind(family_id)
            .execute(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("register device failed: {e}")))?;

            tx.commit()
                .await
                .map_err(|e| AppError::Internal(format!("commit activation failed: {e}")))?;

            let access_token = state.security.tokens.issue_access_token(
                user_id,
                &employee_code,
                role,
                req.device.device_id,
            )?;

            enrich_auth_response(&state, access_token, refresh_token, user_id, false).await?
        }
    };

    state.infra.reset_auth_rate_limit(&rl_key).await;
    state
        .infra
        .clear_device_revoked(auth.user_id, req.device.device_id)
        .await;

    let _ = record_audit_event(
        &state.store,
        Some(auth.user_id),
        Some(req.device.device_id),
        "auth.activate",
        "user",
        Some(auth.user_id),
        serde_json::json!({ "employee_code": auth.employee_code }),
    )
    .await;

    crate::modules::access::notify_directory_updated(
        &state,
        Some(&[auth.department_id]),
        "user_activated",
    )
    .await;

    Ok(Json(auth))
}

pub async fn refresh(
    State(state): State<AppState>,
    Json(req): Json<RefreshTokenRequest>,
) -> Result<Json<AuthResponse>, AppError> {
    if req.refresh_token.trim().is_empty() {
        return Err(AppError::BadRequest(
            "Refresh token is required".to_string(),
        ));
    }

    match &state.store {
        DataStore::Memory(mem) => match mem.refresh(req.device_id, &req.refresh_token).await {
            Ok(rec) => {
                let access_token = state.security.tokens.issue_access_token(
                    rec.user_id,
                    &rec.employee_code,
                    rec.role,
                    req.device_id,
                )?;
                let resp = enrich_auth_response(
                    &state,
                    access_token,
                    rec.refresh_token,
                    rec.user_id,
                    rec.must_change_password,
                )
                .await?;
                Ok(Json(resp))
            }
            Err((uid, err)) => {
                if !uid.is_nil() {
                    let _ = record_security_event(
                        &state.store,
                        Some(uid),
                        Some(req.device_id),
                        "auth.refresh_reuse_detected",
                        AuditSeverity::Critical,
                        AuditOutcome::Denied,
                        "user_device",
                        Some(req.device_id),
                        serde_json::json!({}),
                    )
                    .await;
                    state
                        .infra
                        .mark_user_revoked(uid, state.security.tokens.ttl_seconds().max(60) as u64)
                        .await;
                    state
                        .hub
                        .force_logout_user(uid, "refresh_token_reuse_detected")
                        .await;
                } else {
                    let _ = record_security_event(
                        &state.store,
                        None,
                        Some(req.device_id),
                        "auth.refresh_failed",
                        AuditSeverity::Warning,
                        AuditOutcome::Failure,
                        "user_device",
                        Some(req.device_id),
                        serde_json::json!({ "reason": "unknown_device" }),
                    )
                    .await;
                }
                Err(err)
            }
        },
        DataStore::Postgres(pool) => {
            let presented_hash = sha256_hex(req.refresh_token.trim().as_bytes());
            let mut tx = pool
                .begin()
                .await
                .map_err(|e| AppError::Internal(format!("begin refresh tx failed: {e}")))?;
            let row = sqlx::query(
                r#"
                SELECT d.user_id, d.refresh_token_hash, d.token_family_id, d.revoked_at,
                       u.employee_code, u.full_name, u.role, u.status, u.must_change_password
                FROM user_devices d
                INNER JOIN users u ON u.id = d.user_id
                WHERE d.device_id = $1
                ORDER BY (d.refresh_token_hash = $2) DESC, (d.revoked_at IS NULL) DESC, d.last_seen_at DESC
                LIMIT 1
                FOR UPDATE OF d
                "#,
            )
            .bind(req.device_id)
            .bind(&presented_hash)
            .fetch_optional(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("refresh lookup failed: {e}")))?;

            let Some(row) = row else {
                let _ = record_security_event(
                    &state.store,
                    None,
                    Some(req.device_id),
                    "auth.refresh_failed",
                    AuditSeverity::Warning,
                    AuditOutcome::Failure,
                    "user_device",
                    Some(req.device_id),
                    serde_json::json!({ "reason": "unknown_session" }),
                )
                .await;
                return Err(AppError::Unauthorized(
                    "Invalid refresh session".to_string(),
                ));
            };

            let revoked_at: Option<DateTime<Utc>> = row.get("revoked_at");
            let stored_hash: String = row.get("refresh_token_hash");
            let user_id: Uuid = row.get("user_id");
            let family_id: Uuid = row.get("token_family_id");

            if revoked_at.is_some() || stored_hash != presented_hash {
                let _ = sqlx::query(
                    "UPDATE user_devices SET revoked_at = NOW() WHERE user_id = $1 AND token_family_id = $2",
                )
                .bind(user_id)
                .bind(family_id)
                .execute(&mut *tx)
                .await;
                let _ = tx.commit().await;
                let _ = record_security_event(
                    &state.store,
                    Some(user_id),
                    Some(req.device_id),
                    "auth.refresh_reuse_detected",
                    AuditSeverity::Critical,
                    AuditOutcome::Denied,
                    "user_device",
                    Some(req.device_id),
                    serde_json::json!({ "family_id": family_id }),
                )
                .await;
                state
                    .infra
                    .mark_user_revoked(user_id, state.security.tokens.ttl_seconds().max(60) as u64)
                    .await;
                state
                    .hub
                    .force_logout_user(user_id, "refresh_token_reuse_detected")
                    .await;
                return Err(AppError::Unauthorized("Session revoked".to_string()));
            }

            let status: String = row.get("status");
            if status != "active" {
                return Err(AppError::Forbidden("Account is not active".to_string()));
            }

            let new_refresh = generate_refresh_token();
            let new_hash = sha256_hex(new_refresh.as_bytes());
            sqlx::query(
                "UPDATE user_devices SET refresh_token_hash = $1, last_seen_at = NOW() WHERE user_id = $2 AND device_id = $3",
            )
            .bind(&new_hash)
            .bind(user_id)
            .bind(req.device_id)
            .execute(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("rotate refresh failed: {e}")))?;
            tx.commit()
                .await
                .map_err(|e| AppError::Internal(format!("commit refresh failed: {e}")))?;

            let employee_code: String = row.get("employee_code");
            let _full_name: String = row.get("full_name");
            let role = UserRole::from_db_str(&row.get::<String, _>("role"));
            let must_change_password: bool = row.get("must_change_password");

            let access_token = state.security.tokens.issue_access_token(
                user_id,
                &employee_code,
                role,
                req.device_id,
            )?;

            let resp = enrich_auth_response(
                &state,
                access_token,
                new_refresh,
                user_id,
                must_change_password,
            )
            .await?;
            Ok(Json(resp))
        }
    }
}

pub async fn logout(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<LogoutResponse>, AppError> {
    match &state.store {
        DataStore::Memory(mem) => mem.logout(claims.sub, claims.dev).await,
        DataStore::Postgres(pool) => {
            sqlx::query(
                "UPDATE user_devices SET revoked_at = NOW() WHERE user_id = $1 AND device_id = $2",
            )
            .bind(claims.sub)
            .bind(claims.dev)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(format!("logout revoke failed: {e}")))?;
        }
    }

    state
        .infra
        .mark_device_revoked(
            claims.sub,
            claims.dev,
            state.security.tokens.ttl_seconds().max(60) as u64,
        )
        .await;

    let _ = record_audit_event(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "auth.logout",
        "user_device",
        Some(claims.dev),
        serde_json::json!({}),
    )
    .await;

    Ok(Json(LogoutResponse { revoked: true }))
}
