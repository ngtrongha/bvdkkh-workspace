//! WebAdmin `/admin/users/*` compatibility layer backed by PostgreSQL `users` / `positions`
//! (and `MemoryStore` for tests). Enforces `Permission::ManageUsers` on every endpoint,
//! uses Argon2id for passwords, encrypts TOTP secrets via `EnvelopeEncryptor`, and never
//! exposes `password_hash` or `tfa_secret`.

use super::{admin_ok, require_perm};
use crate::error::AppError;
use crate::modules::access::{parse_permissions_json, permissions_to_json};
use crate::modules::audit::record_audit_event_ex;
use crate::security::{RequireAuth, hash_password_async, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::memory::{WebAdminUserAddInput, WebAdminUserEditInput};
use axum::{
    Json,
    extract::{Query, State},
};
use chrono::{DateTime, Utc};
use hmac::{Hmac, Mac};
use rand::RngCore;
use serde::Deserialize;
use sha1::Sha1;
use shared_protocol::auth::{
    AccountStatus, AuditCategory, AuditOutcome, AuditSeverity, POS_ADMIN_IT, Permission, UserRole,
    VisibilityScope,
};
use shared_protocol::crypto::normalize_vietnamese;
use sqlx::Row;
use uuid::Uuid;

const BASE32_ALPHABET: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

fn base32_encode(data: &[u8]) -> String {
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

fn totp_code_at(secret: &[u8], counter: u64) -> String {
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

fn status_from_web_int(raw: i32) -> AccountStatus {
    match raw {
        1 => AccountStatus::Active,
        -1 => AccountStatus::PendingActivation,
        _ => AccountStatus::Suspended,
    }
}

fn status_to_web_int(status: AccountStatus) -> i32 {
    match status {
        AccountStatus::Active => 1,
        AccountStatus::PendingActivation => -1,
        AccountStatus::Suspended | AccountStatus::Deactivated => 0,
    }
}

fn format_web_ts(dt: DateTime<Utc>) -> String {
    dt.format("%Y-%m-%d %H:%M:%S").to_string()
}

fn url_encode_component(raw: &str) -> String {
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

fn encrypt_totp_secret(state: &AppState, secret_b32: &str) -> Result<Vec<u8>, AppError> {
    let payload = state
        .security
        .envelope
        .encrypt(secret_b32.trim().as_bytes())?;
    serde_json::to_vec(&payload).map_err(|e| AppError::Internal(format!("totp encode: {e}")))
}

async fn resolve_or_create_pg_position(
    pool: &sqlx::PgPool,
    perms: &[String],
) -> Result<Option<Uuid>, AppError> {
    let mut parsed: Vec<Permission> = perms
        .iter()
        .filter_map(|p| Permission::from_str_opt(p.trim()))
        .collect();
    parsed.sort_by_key(|p| p.as_str());
    parsed.dedup();
    if parsed.is_empty() {
        return Ok(None);
    }
    let code = format!(
        "WA_PERM_{}",
        &sha256_hex(
            parsed
                .iter()
                .map(Permission::as_str)
                .collect::<Vec<_>>()
                .join(",")
                .as_bytes()
        )[..12]
    );
    if let Some(id) = sqlx::query_scalar::<_, Uuid>("SELECT id FROM positions WHERE code = $1")
        .bind(&code)
        .fetch_optional(pool)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?
    {
        return Ok(Some(id));
    }
    let id = Uuid::now_v7();
    let perms_json = permissions_to_json(&parsed);
    let inserted = sqlx::query_scalar::<_, Uuid>(
        r#"
        INSERT INTO positions (id, code, name, description, default_visibility_scope, permissions, is_system, updated_at)
        VALUES ($1, $2, $3, 'WebAdmin custom permission set', $4, $5, FALSE, NOW())
        ON CONFLICT (code) DO UPDATE SET permissions = EXCLUDED.permissions
        RETURNING id
        "#,
    )
    .bind(id)
    .bind(&code)
    .bind(format!("Quyền tùy chỉnh ({code})"))
    .bind(VisibilityScope::SameDepartment.as_str())
    .bind(perms_json)
    .fetch_one(pool)
    .await
    .map_err(|e| AppError::Internal(e.to_string()))?;
    Ok(Some(inserted))
}

#[derive(Debug, Default, Deserialize)]
pub struct ListUsersQuery {
    pub current: Option<usize>,
    pub size: Option<usize>,
    pub keyword: Option<String>,
    pub username: Option<String>,
    pub name: Option<String>,
    pub email: Option<String>,
    pub status: Option<String>,
    pub admin_status: Option<String>,
}

#[derive(serde::Serialize)]
struct WebUserDto {
    id: i32,
    uuid: String,
    username: String,
    name: String,
    email: String,
    department: String,
    note: String,
    licensed_devices: i32,
    login_verify: &'static str,
    tfa_secret: &'static str,
    status: i32,
    is_admin: bool,
    is_super_admin: bool,
    it_duty_eligible: bool,
    permissions: Vec<String>,
    created_at: String,
}

async fn caller_is_super_admin(store: &DataStore, user_id: Uuid) -> Result<bool, AppError> {
    match store {
        DataStore::Memory(mem) => Ok(mem.is_user_super_admin(user_id).await),
        DataStore::Postgres(pool) => {
            let is_super: Option<bool> = sqlx::query_scalar(
                r#"SELECT (role IN ('admin', 'super_admin')
                           AND (COALESCE(is_super_admin, FALSE) = TRUE
                                OR UPPER(employee_code) = 'ADMIN001'
                                OR legacy_remote_user_id = 1))
                   FROM users
                   WHERE id = $1"#,
            )
            .bind(user_id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(is_super.unwrap_or(false))
        }
    }
}

pub async fn list_users(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListUsersQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ManageUsers).await?;

    let current = query.current.unwrap_or(1).max(1);
    let size = query.size.unwrap_or(10).clamp(1, 200);
    let kw = query.keyword.as_deref().unwrap_or("").trim().to_lowercase();
    let f_user = query
        .username
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_lowercase();
    let f_name = query.name.as_deref().unwrap_or("").trim().to_lowercase();
    let f_email = query.email.as_deref().unwrap_or("").trim().to_lowercase();
    let f_status: Option<i32> = query
        .status
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .and_then(|s| s.parse().ok());
    let f_admin: Option<bool> = match query.admin_status.as_deref().map(str::trim) {
        Some("1") | Some("true") => Some(true),
        Some("0") | Some("false") => Some(false),
        _ => None,
    };

    let all: Vec<WebUserDto> = match &state.store {
        DataStore::Memory(mem) => mem
            .webadmin_list_users()
            .await
            .into_iter()
            .map(|u| {
                let is_admin = u.role.is_admin();
                let is_super = is_admin && u.is_super_admin;
                WebUserDto {
                    id: u.legacy_id,
                    uuid: u.id.to_string(),
                    username: u.employee_code,
                    name: u.full_name,
                    email: u.email,
                    department: u.department_name,
                    note: u.note,
                    licensed_devices: 0,
                    login_verify: if u.totp_enabled {
                        "tfa_check"
                    } else {
                        "access_token"
                    },
                    tfa_secret: "",
                    status: status_to_web_int(u.status),
                    is_admin,
                    is_super_admin: is_super,
                    it_duty_eligible: u.it_duty_eligible,
                    permissions: u.permissions,
                    created_at: format_web_ts(u.created_at),
                }
            })
            .collect(),
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"
                SELECT u.id, COALESCE(u.legacy_remote_user_id, 0) AS legacy_id,
                       u.employee_code, u.full_name, u.email, u.note,
                       COALESCE(d.name, '') AS department_name,
                       u.role, COALESCE(u.is_super_admin, FALSE) AS is_super_admin,
                       u.status, u.totp_enabled, u.it_duty_eligible,
                       p.permissions AS pos_permissions, u.created_at
                FROM users u
                LEFT JOIN departments d ON d.id = u.department_id
                LEFT JOIN positions p ON p.id = u.position_id
                WHERE ($1::boolean OR u.status <> 'deactivated')
                ORDER BY COALESCE(u.legacy_remote_user_id, 2147483647) ASC, u.employee_code ASC
                "#,
            )
            .bind(f_status == Some(0))
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(format!("list webadmin users failed: {e}")))?;

            rows.into_iter()
                .map(|r| {
                    let legacy_id: i32 = r.get("legacy_id");
                    let employee_code: String = r.get("employee_code");
                    let role = UserRole::from_db_str(&r.get::<String, _>("role"));
                    let is_admin = role.is_admin();
                    let db_is_super: bool = r.get("is_super_admin");
                    let is_super = is_admin
                        && (db_is_super
                            || employee_code.eq_ignore_ascii_case("ADMIN001")
                            || legacy_id == 1);
                    let perms = if is_admin {
                        vec!["*".to_string()]
                    } else {
                        r.get::<Option<serde_json::Value>, _>("pos_permissions")
                            .as_ref()
                            .map(parse_permissions_json)
                            .unwrap_or_default()
                            .into_iter()
                            .map(|p| p.as_str().to_string())
                            .collect()
                    };
                    let status = AccountStatus::from_db_str(&r.get::<String, _>("status"));
                    let totp_enabled: bool = r.get("totp_enabled");
                    WebUserDto {
                        id: legacy_id,
                        uuid: r.get::<Uuid, _>("id").to_string(),
                        username: employee_code,
                        name: r.get("full_name"),
                        email: r.get("email"),
                        department: r.get("department_name"),
                        note: r.get("note"),
                        licensed_devices: 0,
                        login_verify: if totp_enabled {
                            "tfa_check"
                        } else {
                            "access_token"
                        },
                        tfa_secret: "",
                        status: status_to_web_int(status),
                        is_admin,
                        is_super_admin: is_super,
                        it_duty_eligible: r.get("it_duty_eligible"),
                        permissions: perms,
                        created_at: format_web_ts(r.get("created_at")),
                    }
                })
                .collect()
        }
    };

    let filtered: Vec<WebUserDto> = all
        .into_iter()
        .filter(|u| {
            if !kw.is_empty()
                && !u.username.to_lowercase().contains(&kw)
                && !u.name.to_lowercase().contains(&kw)
                && !u.email.to_lowercase().contains(&kw)
                && !u.department.to_lowercase().contains(&kw)
            {
                return false;
            }
            if !f_user.is_empty() && !u.username.to_lowercase().contains(&f_user) {
                return false;
            }
            if !f_name.is_empty() && !u.name.to_lowercase().contains(&f_name) {
                return false;
            }
            if !f_email.is_empty() && !u.email.to_lowercase().contains(&f_email) {
                return false;
            }
            if let Some(st) = f_status
                && u.status != st
            {
                return false;
            }
            if let Some(adm) = f_admin
                && u.is_admin != adm
            {
                return false;
            }
            true
        })
        .collect();

    let total = filtered.len();
    let start = (current - 1) * size;
    let records: Vec<WebUserDto> = if start < total {
        filtered.into_iter().skip(start).take(size).collect()
    } else {
        Vec::new()
    };

    Ok(admin_ok(
        serde_json::json!({
            "total": total,
            "current": current,
            "size": size,
            "records": records,
        }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct AddUserBody {
    pub username: String,
    #[serde(default)]
    pub name: String,
    pub password: String,
    #[serde(default)]
    pub email: String,
    #[serde(default)]
    pub department: String,
    #[serde(default)]
    pub note: String,
    #[serde(default)]
    pub is_admin: bool,
    #[serde(default)]
    pub is_super_admin: bool,
    #[serde(default)]
    pub it_duty_eligible: bool,
    #[serde(default)]
    pub permissions: Vec<String>,
    pub status: Option<i32>,
    #[serde(default)]
    pub login_verify: String,
    pub tfa_secret: Option<String>,
    pub tfa_code: Option<String>,
}

fn infer_unit_type(name: &str) -> &'static str {
    let lower = name.trim().to_lowercase();
    if lower.starts_with("ban ") || lower == "ban giám đốc" {
        "board"
    } else if lower.starts_with("phòng ") || lower.starts_with("phong ") {
        "phong"
    } else if lower.starts_with("trung tâm") || lower.starts_with("trung tam") {
        "trung_tam"
    } else if lower.starts_with("tổ ") || lower.starts_with("to ") {
        "to_truc"
    } else {
        "khoa"
    }
}

async fn resolve_or_create_pg_department(
    pool: &sqlx::PgPool,
    raw_name: &str,
) -> Result<Option<Uuid>, AppError> {
    let trimmed = raw_name.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }

    if let Some(dept_id) = sqlx::query_scalar::<_, Uuid>(
        "SELECT id FROM departments WHERE LOWER(TRIM(name)) = LOWER($1) LIMIT 1",
    )
    .bind(trimmed)
    .fetch_optional(pool)
    .await
    .map_err(|e| AppError::Internal(e.to_string()))?
    {
        let _ = sqlx::query(
            "UPDATE device_groups SET department_id = $1 WHERE department_id IS NULL AND LOWER(TRIM(name)) = LOWER($2)",
        )
        .bind(dept_id)
        .bind(trimmed)
        .execute(pool)
        .await;
        return Ok(Some(dept_id));
    }

    if let Some(dept_id) = sqlx::query_scalar::<_, Uuid>(
        "SELECT department_id FROM device_groups WHERE LOWER(TRIM(name)) = LOWER($1) AND department_id IS NOT NULL LIMIT 1",
    )
    .bind(trimmed)
    .fetch_optional(pool)
    .await
    .map_err(|e| AppError::Internal(e.to_string()))?
    {
        return Ok(Some(dept_id));
    }

    let new_id = Uuid::now_v7();
    let code = format!(
        "DG_{}",
        new_id.simple().to_string()[..10].to_ascii_uppercase()
    );
    let unit_type = infer_unit_type(trimmed);
    sqlx::query(
        r#"INSERT INTO departments (id, code, name, unit_type, sort_order, is_active, created_at, updated_at)
           VALUES ($1, $2, $3, $4, 100, TRUE, NOW(), NOW())"#,
    )
    .bind(new_id)
    .bind(&code)
    .bind(trimmed)
    .bind(unit_type)
    .execute(pool)
    .await
    .map_err(|e| AppError::Internal(e.to_string()))?;

    let _ = sqlx::query(
        "UPDATE device_groups SET department_id = $1 WHERE department_id IS NULL AND LOWER(TRIM(name)) = LOWER($2)",
    )
    .bind(new_id)
    .bind(trimmed)
    .execute(pool)
    .await;

    Ok(Some(new_id))
}

pub async fn add_user(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<AddUserBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ManageUsers).await?;

    let wants_super = body.is_admin && body.is_super_admin;
    if wants_super && !caller_is_super_admin(&state.store, claims.sub).await? {
        return Err(AppError::Forbidden(
            "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền cấp quyền Super Admin"
                .to_string(),
        ));
    }

    let employee_code = body.username.trim().to_ascii_uppercase();
    if employee_code.is_empty() || employee_code.len() > 64 {
        return Err(AppError::BadRequest(
            "Tên đăng nhập không hợp lệ".to_string(),
        ));
    }
    let password_hash = hash_password_async(body.password).await?;
    let status = status_from_web_int(body.status.unwrap_or(1));

    let (totp_enabled, totp_secret_enc) = if body.login_verify.trim() == "tfa_check" {
        let secret = body
            .tfa_secret
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::BadRequest("TFA_Validate_Err".to_string()))?;
        let code = body.tfa_code.as_deref().unwrap_or("");
        if !verify_totp_code(secret, code) {
            return Err(AppError::BadRequest("TFA_Validate_Err".to_string()));
        }
        (true, Some(encrypt_totp_secret(&state, secret)?))
    } else {
        (false, None)
    };

    let full_name = if body.name.trim().is_empty() {
        employee_code.clone()
    } else {
        body.name.trim().to_string()
    };

    let (legacy_id, user_id) = match &state.store {
        DataStore::Memory(mem) => {
            mem.webadmin_add_user(WebAdminUserAddInput {
                employee_code: employee_code.clone(),
                full_name,
                password_hash,
                email: body.email,
                department_name: body.department,
                note: body.note,
                is_admin: body.is_admin,
                is_super_admin: wants_super,
                it_duty_eligible: body.it_duty_eligible,
                permissions: body.permissions,
                status,
                totp_enabled,
                totp_secret_enc,
            })
            .await?
        }
        DataStore::Postgres(pool) => {
            let dup = sqlx::query_scalar::<_, bool>(
                "SELECT EXISTS (SELECT 1 FROM users WHERE UPPER(employee_code) = $1)",
            )
            .bind(&employee_code)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if dup {
                return Err(AppError::Conflict(format!(
                    "Tài khoản {employee_code} đã tồn tại"
                )));
            }

            let dept_id: Uuid =
                match resolve_or_create_pg_department(pool, &body.department).await? {
                    Some(id) => id,
                    None => sqlx::query_scalar::<_, Uuid>(
                        "SELECT id FROM departments ORDER BY sort_order ASC, name ASC LIMIT 1",
                    )
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?
                    .ok_or_else(|| AppError::BadRequest("no department available".to_string()))?,
                };

            let position_id = if body.is_admin {
                Some(POS_ADMIN_IT)
            } else {
                resolve_or_create_pg_position(pool, &body.permissions).await?
            };
            let role = if body.is_admin {
                UserRole::Admin
            } else {
                UserRole::Staff
            };
            let user_id = Uuid::now_v7();
            let full_norm = normalize_vietnamese(&full_name);

            let legacy_id: i32 = sqlx::query_scalar(
                r#"
                INSERT INTO users (
                    id, employee_code, password_hash, full_name, full_name_normalized,
                    title, department_id, role, is_super_admin, status, totp_secret_enc, totp_enabled,
                    must_change_password, position_id, it_duty_eligible, email, note,
                    created_at, updated_at
                )
                VALUES ($1,$2,$3,$4,$5,'',$6,$7,$8,$9,$10,$11,FALSE,$12,$13,$14,$15,NOW(),NOW())
                RETURNING COALESCE(legacy_remote_user_id, 0)
                "#,
            )
            .bind(user_id)
            .bind(&employee_code)
            .bind(&password_hash)
            .bind(&full_name)
            .bind(&full_norm)
            .bind(dept_id)
            .bind(role.as_str())
            .bind(wants_super)
            .bind(status.as_str())
            .bind(totp_secret_enc.as_deref())
            .bind(totp_enabled)
            .bind(position_id)
            .bind(body.it_duty_eligible)
            .bind(body.email.trim())
            .bind(body.note.trim())
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(format!("create user failed: {e}")))?;
            (legacy_id, user_id)
        }
    };

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "admin.webadmin_user_add",
        AuditCategory::Admin,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "user",
        Some(user_id),
        serde_json::json!({
            "employee_code": employee_code,
            "legacy_id": legacy_id,
            "is_admin": body.is_admin,
            "is_super_admin": wants_super,
        }),
    )
    .await;

    Ok(admin_ok(
        serde_json::json!({ "id": legacy_id, "uuid": user_id }),
        "Đã tạo tài khoản",
    ))
}

#[derive(Debug, Deserialize)]
pub struct EditUserBody {
    pub id: Option<i32>,
    pub username: Option<String>,
    pub name: Option<String>,
    pub password: Option<String>,
    pub email: Option<String>,
    pub department: Option<String>,
    pub note: Option<String>,
    pub is_admin: Option<bool>,
    pub is_super_admin: Option<bool>,
    pub it_duty_eligible: Option<bool>,
    pub permissions: Option<Vec<String>>,
    pub status: Option<i32>,
    pub login_verify: Option<String>,
    pub tfa_secret: Option<String>,
    pub tfa_code: Option<String>,
}

pub async fn edit_user(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<EditUserBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ManageUsers).await?;

    let password_hash = match body.password.as_deref() {
        Some(pw) if !pw.is_empty() => Some(hash_password_async(pw.to_string()).await?),
        _ => None,
    };

    let totp_update: Option<(bool, Option<Vec<u8>>)> =
        match body.login_verify.as_deref().map(str::trim) {
            Some("tfa_check") => {
                if let Some(secret) = body
                    .tfa_secret
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    let code = body.tfa_code.as_deref().unwrap_or("");
                    if !verify_totp_code(secret, code) {
                        return Err(AppError::BadRequest("TFA_Validate_Err".to_string()));
                    }
                    Some((true, Some(encrypt_totp_secret(&state, secret)?)))
                } else {
                    None
                }
            }
            Some(_) => Some((false, None)),
            None => None,
        };

    let status_opt = body.status.map(status_from_web_int);

    let caller_super = caller_is_super_admin(&state.store, claims.sub).await?;
    if body.is_super_admin == Some(true) && !caller_super {
        return Err(AppError::Forbidden(
            "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền cấp quyền Super Admin"
                .to_string(),
        ));
    }

    let (legacy_id, user_id) = match &state.store {
        DataStore::Memory(mem) => {
            if !caller_super {
                let target_is_super =
                    mem.webadmin_list_users()
                        .await
                        .into_iter()
                        .find(|u| {
                            body.id == Some(u.legacy_id)
                                || body.username.as_deref().is_some_and(|e| {
                                    e.trim().eq_ignore_ascii_case(&u.employee_code)
                                })
                        })
                        .is_some_and(|u| u.is_super_admin);
                if target_is_super {
                    return Err(AppError::Forbidden(
                        "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền chỉnh sửa tài khoản Super Admin"
                            .to_string(),
                    ));
                }
            }
            mem.webadmin_edit_user(WebAdminUserEditInput {
                legacy_id: body.id,
                employee_code: body.username.clone(),
                full_name: body.name.clone(),
                password_hash,
                email: body.email.clone(),
                department_name: body.department.clone(),
                note: body.note.clone(),
                is_admin: body.is_admin,
                is_super_admin: body.is_super_admin,
                it_duty_eligible: body.it_duty_eligible,
                permissions: body.permissions.clone(),
                status: status_opt,
                totp_update,
            })
            .await?
        }
        DataStore::Postgres(pool) => {
            let row = if let Some(lid) = body.id {
                sqlx::query(
                    "SELECT id, COALESCE(legacy_remote_user_id, 0) AS legacy_id, employee_code, role, COALESCE(is_super_admin, FALSE) AS is_super_admin FROM users WHERE legacy_remote_user_id = $1 LIMIT 1",
                )
                .bind(lid)
                .fetch_optional(pool)
                .await
            } else if let Some(ref emp) = body.username {
                sqlx::query(
                    "SELECT id, COALESCE(legacy_remote_user_id, 0) AS legacy_id, employee_code, role, COALESCE(is_super_admin, FALSE) AS is_super_admin FROM users WHERE UPPER(employee_code) = $1 LIMIT 1",
                )
                .bind(emp.trim().to_ascii_uppercase())
                .fetch_optional(pool)
                .await
            } else {
                return Err(AppError::BadRequest("id or username required".to_string()));
            }
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("user not found".to_string()))?;

            let user_id: Uuid = row.get("id");
            let legacy_id: i32 = row.get("legacy_id");
            let emp_code: String = row.get("employee_code");
            let cur_role = UserRole::from_db_str(&row.get::<String, _>("role"));
            let is_root = emp_code.eq_ignore_ascii_case("ADMIN001") || legacy_id == 1;
            let cur_is_super: bool = row.get::<bool, _>("is_super_admin") || is_root;

            if cur_is_super && !caller_super {
                return Err(AppError::Forbidden(
                    "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền chỉnh sửa tài khoản Super Admin"
                        .to_string(),
                ));
            }
            if is_root && (body.is_admin == Some(false) || body.is_super_admin == Some(false)) {
                return Err(AppError::BadRequest(
                    "Không thể hạ quyền tài khoản Root/Admin hệ thống".to_string(),
                ));
            }
            if is_root
                && matches!(
                    status_opt,
                    Some(AccountStatus::Suspended | AccountStatus::Deactivated)
                )
            {
                return Err(AppError::BadRequest(
                    "Không thể khóa tài khoản Root/Admin hệ thống".to_string(),
                ));
            }

            let dept_id: Option<Uuid> = match body.department.as_deref() {
                Some(d) => resolve_or_create_pg_department(pool, d).await?,
                None => None,
            };

            let next_is_admin = body.is_admin.unwrap_or(cur_role.is_admin());
            let mut update_pos = false;
            let mut next_pos: Option<Uuid> = None;
            if next_is_admin {
                update_pos = true;
                next_pos = Some(POS_ADMIN_IT);
            } else if let Some(ref perms) = body.permissions {
                update_pos = true;
                next_pos = resolve_or_create_pg_position(pool, perms).await?;
            }

            let name_clean = body
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let name_norm = name_clean.map(normalize_vietnamese);
            let revoke_sessions = password_hash.is_some()
                || matches!(
                    status_opt,
                    Some(AccountStatus::Suspended | AccountStatus::Deactivated)
                );

            let next_is_super = if !next_is_admin {
                false
            } else if is_root {
                true
            } else {
                body.is_super_admin.unwrap_or(cur_is_super)
            };

            sqlx::query(
                r#"
                UPDATE users
                SET full_name = COALESCE($2, full_name),
                    full_name_normalized = COALESCE($3, full_name_normalized),
                    email = COALESCE($4, email),
                    note = COALESCE($5, note),
                    department_id = COALESCE($6, department_id),
                    role = COALESCE($7, role),
                    is_super_admin = $16,
                    it_duty_eligible = COALESCE($8, it_duty_eligible),
                    status = COALESCE($9, status),
                    password_hash = COALESCE($10, password_hash),
                    must_change_password = CASE WHEN $10 IS NOT NULL THEN FALSE ELSE must_change_password END,
                    position_id = CASE WHEN $11 THEN $12 ELSE position_id END,
                    totp_enabled = CASE WHEN $13 THEN $14 ELSE totp_enabled END,
                    totp_secret_enc = CASE WHEN $13 THEN $15 ELSE totp_secret_enc END,
                    updated_at = NOW()
                WHERE id = $1
                "#,
            )
            .bind(user_id)
            .bind(name_clean)
            .bind(name_norm.as_deref())
            .bind(body.email.as_deref().map(str::trim))
            .bind(body.note.as_deref().map(str::trim))
            .bind(dept_id)
            .bind(body.is_admin.map(|a| if a { "admin" } else { "staff" }))
            .bind(body.it_duty_eligible)
            .bind(status_opt.as_ref().map(AccountStatus::as_str))
            .bind(password_hash.as_deref())
            .bind(update_pos)
            .bind(next_pos)
            .bind(totp_update.is_some())
            .bind(totp_update.as_ref().map(|(e, _)| *e).unwrap_or(false))
            .bind(totp_update.as_ref().and_then(|(_, s)| s.as_deref()))
            .bind(next_is_super)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(format!("update user failed: {e}")))?;

            if revoke_sessions {
                let _ = sqlx::query(
                    "UPDATE user_devices SET revoked_at = NOW(), refresh_token_hash = NULL WHERE user_id = $1 AND revoked_at IS NULL",
                )
                .bind(user_id)
                .execute(pool)
                .await;
            }
            (legacy_id, user_id)
        }
    };

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "admin.webadmin_user_edit",
        AuditCategory::Admin,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "user",
        Some(user_id),
        serde_json::json!({ "legacy_id": legacy_id }),
    )
    .await;

    Ok(admin_ok(
        serde_json::json!({ "id": legacy_id }),
        "Đã cập nhật tài khoản",
    ))
}

#[derive(Debug, Deserialize)]
pub struct DeleteUsersBody {
    pub ids: Vec<i32>,
}

pub async fn delete_users(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<DeleteUsersBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ManageUsers).await?;

    let caller_super = caller_is_super_admin(&state.store, claims.sub).await?;
    let deleted = match &state.store {
        DataStore::Memory(mem) => {
            if !caller_super {
                let target_is_super = mem
                    .webadmin_list_users()
                    .await
                    .into_iter()
                    .any(|u| body.ids.contains(&u.legacy_id) && u.is_super_admin);
                if target_is_super {
                    return Err(AppError::Forbidden(
                        "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền xóa tài khoản Super Admin"
                            .to_string(),
                    ));
                }
            }
            mem.webadmin_delete_users(claims.sub, &body.ids).await?
        }
        DataStore::Postgres(pool) => {
            let mut targets = Vec::new();
            for lid in &body.ids {
                if let Some(r) = sqlx::query(
                    "SELECT id, employee_code, COALESCE(legacy_remote_user_id, 0) AS legacy_id, COALESCE(is_super_admin, FALSE) AS is_super_admin FROM users WHERE legacy_remote_user_id = $1 LIMIT 1",
                )
                .bind(*lid)
                .fetch_optional(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?
                {
                    let uid: Uuid = r.get("id");
                    let code: String = r.get("employee_code");
                    let leg: i32 = r.get("legacy_id");
                    let target_super: bool = r.get("is_super_admin");
                    if code.eq_ignore_ascii_case("ADMIN001") || leg == 1 {
                        return Err(AppError::BadRequest(
                            "Không thể xóa tài khoản Root/Admin hệ thống".to_string(),
                        ));
                    }
                    if target_super && !caller_super {
                        return Err(AppError::Forbidden(
                            "Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền xóa tài khoản Super Admin"
                                .to_string(),
                        ));
                    }
                    if uid == claims.sub {
                        return Err(AppError::BadRequest(
                            "Không thể tự xóa tài khoản đang đăng nhập".to_string(),
                        ));
                    }
                    targets.push(uid);
                }
            }
            let mut count = 0usize;
            for uid in targets {
                let _ = sqlx::query(
                    "UPDATE user_devices SET revoked_at = NOW(), refresh_token_hash = NULL WHERE user_id = $1",
                )
                .bind(uid)
                .execute(pool)
                .await;
                match sqlx::query("DELETE FROM users WHERE id = $1")
                    .bind(uid)
                    .execute(pool)
                    .await
                {
                    Ok(res) => count += res.rows_affected() as usize,
                    Err(_) => {
                        // Referenced by audit/message/ticket FKs: deactivate cleanly instead of 500.
                        let res = sqlx::query(
                            "UPDATE users SET status = 'deactivated', updated_at = NOW() WHERE id = $1",
                        )
                        .bind(uid)
                        .execute(pool)
                        .await
                        .map_err(|e| AppError::Internal(e.to_string()))?;
                        count += res.rows_affected() as usize;
                    }
                }
            }
            count
        }
    };

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "admin.webadmin_user_delete",
        AuditCategory::Admin,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "user",
        None,
        serde_json::json!({ "ids": body.ids, "deleted": deleted }),
    )
    .await;

    Ok(admin_ok(
        serde_json::json!({ "deleted": deleted }),
        "Đã xóa tài khoản",
    ))
}

#[derive(Debug, Deserialize)]
pub struct TotpGenerateBody {
    pub username: String,
}

pub async fn generate_totp(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<TotpGenerateBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ManageUsers).await?;

    let mut raw = [0u8; 20];
    rand::thread_rng().fill_bytes(&mut raw);
    let key = base32_encode(&raw);
    let label = url_encode_component(body.username.trim());
    let issuer = url_encode_component("BVDKKH Workspace");
    let url = format!("otpauth://totp/{issuer}:{label}?secret={key}&issuer={issuer}");

    Ok(admin_ok(
        serde_json::json!({ "key": key, "url": url }),
        "ok",
    ))
}
