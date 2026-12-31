//! WebAdmin `/admin/users/*` compatibility layer backed by PostgreSQL `users` / `positions`
//! (and `MemoryStore` for tests). Enforces strict role-only RBAC (`users:manage` + hierarchy
//! guards + `users:manage_admin` for privileged accounts), uses Argon2id for passwords,
//! encrypts TOTP secrets via `EnvelopeEncryptor`, and never creates `WA_PERM_*` positions.

use super::{admin_ok, require_perm};
use crate::error::AppError;
use crate::modules::access::{
    assert_can_assign_position, assert_can_manage_target_user, build_connected_user_meta,
    count_active_super_admins, derive_legacy_role_from_position, load_all_departments_cached,
    load_position_by_id, parse_opt_uuid_list_json, parse_permissions_json,
    position_requires_mandatory_2fa, resolve_user_access, uuid_list_to_json,
};
use crate::modules::audit::record_audit_event_ex;
use crate::modules::auth::{encrypt_totp_secret, generate_totp_secret_and_url, verify_totp_code};
use crate::security::{RequireAuth, hash_password_async, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::memory::{WebAdminUserAddInput, WebAdminUserEditInput};
use axum::{
    Json,
    extract::{Query, State},
};
use chrono::{DateTime, Duration, Utc};
use rand::RngCore;
use serde::Deserialize;
use shared_protocol::auth::{
    AccountStatus, AuditCategory, AuditOutcome, AuditSeverity, POS_ADMIN_IT, POS_STAFF,
    POS_SUPER_ADMIN, Permission, VisibilityScope,
};
use shared_protocol::crypto::normalize_vietnamese;
use shared_protocol::documents::{DEFAULT_STORAGE_QUOTA_BYTES, MAX_STORAGE_QUOTA_BYTES};
use sqlx::Row;
use uuid::Uuid;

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

fn generate_activation_code() -> String {
    let mut bytes = [0u8; 6];
    rand::thread_rng().fill_bytes(&mut bytes);
    hex::encode(bytes).to_uppercase()
}

fn parse_opt_visibility_scope(raw: Option<&str>) -> Option<VisibilityScope> {
    raw.map(str::trim)
        .filter(|s| !s.is_empty())
        .map(VisibilityScope::from_db_str)
}

#[derive(serde::Serialize)]
struct WebUserDto {
    id: i32,
    uuid: String,
    username: String,
    name: String,
    title: String,
    email: String,
    department_id: String,
    department: String,
    note: String,
    role: &'static str,
    position_id: Option<String>,
    position_code: String,
    position_name: String,
    position_level: i32,
    visibility_scope_override: Option<&'static str>,
    visible_department_ids_override: Option<Vec<String>>,
    effective_visibility_scope: &'static str,
    storage_quota_bytes: u64,
    storage_used_bytes: u64,
    active_devices: u32,
    avatar_version: i64,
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

pub async fn list_users(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListUsersQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::UsersManage).await?;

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
                let is_super = u.is_super_admin;
                let is_admin = u.position_level <= 10 || is_super;
                WebUserDto {
                    id: u.legacy_id,
                    uuid: u.id.to_string(),
                    username: u.employee_code,
                    name: u.full_name,
                    title: u.title,
                    email: u.email,
                    department_id: u.department_id.to_string(),
                    department: u.department_name,
                    note: u.note,
                    role: u.role.as_str(),
                    position_id: u.position_id.map(|id| id.to_string()),
                    position_code: u.position_code,
                    position_name: u.position_name,
                    position_level: u.position_level,
                    visibility_scope_override: u.visibility_scope_override.map(|s| s.as_str()),
                    visible_department_ids_override: u
                        .visible_department_ids_override
                        .map(|ids| ids.into_iter().map(|id| id.to_string()).collect()),
                    effective_visibility_scope: u.effective_visibility_scope.as_str(),
                    storage_quota_bytes: u.storage_quota_bytes,
                    storage_used_bytes: u.storage_used_bytes,
                    active_devices: u.active_devices,
                    avatar_version: u.avatar_version,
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
                       u.employee_code, u.full_name, COALESCE(u.title, '') AS title,
                       u.email, u.note,
                       u.department_id, COALESCE(d.name, '') AS department_name,
                       u.role, u.position_id,
                       COALESCE(p.code, '') AS position_code,
                       COALESCE(p.name, '') AS position_name,
                       COALESCE(p.level, 100) AS position_level,
                       u.visibility_scope_override, u.visible_department_ids_override,
                       p.default_visibility_scope AS pos_scope,
                       u.storage_quota_bytes,
                       COALESCE((SELECT SUM(pd.size_bytes)::bigint FROM personal_documents pd WHERE pd.owner_id = u.id), 0) AS storage_used_bytes,
                       (SELECT COUNT(*)::int FROM user_devices dv WHERE dv.user_id = u.id AND dv.revoked_at IS NULL) AS active_devices,
                       u.avatar_version,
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
                    let position_code: String = r.get("position_code");
                    let position_level: i32 = r.get("position_level");
                    let role = derive_legacy_role_from_position(&position_code, position_level);
                    let pos_perms: Option<serde_json::Value> = r.get("pos_permissions");
                    let parsed_perms = pos_perms
                        .as_ref()
                        .map(parse_permissions_json)
                        .unwrap_or_default();
                    let is_super = position_code == "SUPER_ADMIN"
                        || parsed_perms.contains(&Permission::UsersManageAdmin);
                    let is_admin = position_level <= 10 || is_super;
                    let has_view_all = parsed_perms.contains(&Permission::DirectoryViewAll);
                    let scope_override = r
                        .get::<Option<String>, _>("visibility_scope_override")
                        .map(|s| VisibilityScope::from_db_str(&s));
                    let pos_scope = r
                        .get::<Option<String>, _>("pos_scope")
                        .map(|s| VisibilityScope::from_db_str(&s));
                    let effective_scope = if has_view_all {
                        VisibilityScope::AllHospital
                    } else {
                        scope_override
                            .or(pos_scope)
                            .unwrap_or(VisibilityScope::SameDepartment)
                    };
                    let override_ids_val: Option<serde_json::Value> =
                        r.get("visible_department_ids_override");
                    let perms: Vec<String> = parsed_perms
                        .into_iter()
                        .map(|p| p.as_str().to_string())
                        .collect();
                    let status = AccountStatus::from_db_str(&r.get::<String, _>("status"));
                    let totp_enabled: bool = r.get("totp_enabled");
                    WebUserDto {
                        id: legacy_id,
                        uuid: r.get::<Uuid, _>("id").to_string(),
                        username: employee_code,
                        name: r.get("full_name"),
                        title: r.get("title"),
                        email: r.get("email"),
                        department_id: r.get::<Uuid, _>("department_id").to_string(),
                        department: r.get("department_name"),
                        note: r.get("note"),
                        role: role.as_str(),
                        position_id: r
                            .get::<Option<Uuid>, _>("position_id")
                            .map(|id| id.to_string()),
                        position_code,
                        position_name: r.get("position_name"),
                        position_level,
                        visibility_scope_override: scope_override.map(|s| s.as_str()),
                        visible_department_ids_override: parse_opt_uuid_list_json(
                            override_ids_val.as_ref(),
                        )
                        .map(|ids| ids.into_iter().map(|id| id.to_string()).collect()),
                        effective_visibility_scope: effective_scope.as_str(),
                        storage_quota_bytes: r.get::<i64, _>("storage_quota_bytes").max(0) as u64,
                        storage_used_bytes: r.get::<i64, _>("storage_used_bytes").max(0) as u64,
                        active_devices: r.get::<i32, _>("active_devices").max(0) as u32,
                        avatar_version: r.get("avatar_version"),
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
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub password: String,
    #[serde(default)]
    pub use_activation_code: bool,
    #[serde(default)]
    pub email: String,
    pub department_id: Option<Uuid>,
    #[serde(default)]
    pub department: String,
    #[serde(default)]
    pub note: String,
    pub role: Option<String>,
    pub position_id: Option<Uuid>,
    pub visibility_scope_override: Option<String>,
    pub visible_department_ids_override: Option<Vec<Uuid>>,
    pub storage_quota_bytes: Option<u64>,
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
    let caller = require_perm(&state, claims.sub, Permission::UsersManage).await?;

    // Strict role-only RBAC: resolve single mandatory position_id; ignore per-user permissions array.
    let target_position_id = body.position_id.unwrap_or({
        if body.is_admin && body.is_super_admin {
            POS_SUPER_ADMIN
        } else if body.is_admin {
            POS_ADMIN_IT
        } else {
            POS_STAFF
        }
    });
    let target_pos = load_position_by_id(&state, target_position_id).await?;
    assert_can_assign_position(&caller, &target_pos)?;
    let derived_role = derive_legacy_role_from_position(&target_pos.code, target_pos.level);
    let target_is_super = target_pos.code == "SUPER_ADMIN";
    let target_is_admin = target_pos.level <= 10 || target_is_super;

    let employee_code = body.username.trim().to_ascii_uppercase();
    if employee_code.is_empty() || employee_code.len() > 64 {
        return Err(AppError::BadRequest(
            "Tên đăng nhập không hợp lệ".to_string(),
        ));
    }
    let storage_quota_bytes = body
        .storage_quota_bytes
        .unwrap_or(DEFAULT_STORAGE_QUOTA_BYTES);
    if storage_quota_bytes > MAX_STORAGE_QUOTA_BYTES {
        return Err(AppError::BadRequest(
            "Hạn mức lưu trữ vượt quá giới hạn tối đa (100 GiB)".to_string(),
        ));
    }
    let scope_override = parse_opt_visibility_scope(body.visibility_scope_override.as_deref());
    let parsed_role = Some(derived_role);

    let (password_hash, activation_plain, activation_hash_pair) = if body.use_activation_code {
        let code = generate_activation_code();
        let hash = sha256_hex(code.as_bytes());
        let expires_at = Utc::now() + Duration::hours(24);
        (None, Some(code), Some((hash, expires_at)))
    } else if body.password.is_empty() {
        return Err(AppError::BadRequest(
            "Mật khẩu không được để trống (hoặc bật chế độ cấp mã kích hoạt)".to_string(),
        ));
    } else {
        (Some(hash_password_async(body.password).await?), None, None)
    };
    let status = if body.use_activation_code {
        AccountStatus::PendingActivation
    } else {
        status_from_web_int(body.status.unwrap_or(1))
    };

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
                title: body.title.clone(),
                password_hash,
                activation_code_hash: activation_hash_pair.clone(),
                email: body.email,
                department_id: body.department_id,
                department_name: body.department,
                note: body.note,
                role: parsed_role,
                position_id: Some(target_position_id),
                visibility_scope_override: scope_override,
                visible_department_ids_override: body.visible_department_ids_override.clone(),
                storage_quota_bytes: Some(storage_quota_bytes),
                is_admin: target_is_admin,
                is_super_admin: target_is_super,
                it_duty_eligible: body.it_duty_eligible,
                permissions: Vec::new(),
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

            let dept_id: Uuid = if let Some(explicit_id) = body.department_id {
                let exists = sqlx::query_scalar::<_, bool>(
                    "SELECT EXISTS (SELECT 1 FROM departments WHERE id = $1)",
                )
                .bind(explicit_id)
                .fetch_one(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
                if !exists {
                    return Err(AppError::BadRequest("Khoa/Phòng không tồn tại".to_string()));
                }
                explicit_id
            } else {
                match resolve_or_create_pg_department(pool, &body.department).await? {
                    Some(id) => id,
                    None => sqlx::query_scalar::<_, Uuid>(
                        "SELECT id FROM departments ORDER BY sort_order ASC, name ASC LIMIT 1",
                    )
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?
                    .ok_or_else(|| AppError::BadRequest("no department available".to_string()))?,
                }
            };

            let position_id = target_position_id;
            let role = derived_role;
            let user_id = Uuid::now_v7();
            let full_norm = normalize_vietnamese(&full_name);
            let scope_ov_str = scope_override.map(|s| s.as_str().to_string());
            let depts_ov_json = body
                .visible_department_ids_override
                .as_ref()
                .map(|ids| uuid_list_to_json(ids));

            let mut tx = pool
                .begin()
                .await
                .map_err(|e| AppError::Internal(format!("begin tx failed: {e}")))?;

            let legacy_id: i32 = sqlx::query_scalar(
                r#"
                INSERT INTO users (
                    id, employee_code, password_hash, full_name, full_name_normalized,
                    title, department_id, role, is_super_admin, status, totp_secret_enc, totp_enabled,
                    must_change_password, position_id, visibility_scope_override,
                    visible_department_ids_override, storage_quota_bytes,
                    it_duty_eligible, email, note, created_at, updated_at
                )
                VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,NOW(),NOW())
                RETURNING COALESCE(legacy_remote_user_id, 0)
                "#,
            )
            .bind(user_id)
            .bind(&employee_code)
            .bind(password_hash.as_deref())
            .bind(&full_name)
            .bind(&full_norm)
            .bind(body.title.trim())
            .bind(dept_id)
            .bind(role.as_str())
            .bind(target_is_super)
            .bind(status.as_str())
            .bind(totp_secret_enc.as_deref())
            .bind(totp_enabled)
            .bind(body.use_activation_code)
            .bind(position_id)
            .bind(&scope_ov_str)
            .bind(&depts_ov_json)
            .bind(storage_quota_bytes as i64)
            .bind(body.it_duty_eligible)
            .bind(body.email.trim())
            .bind(body.note.trim())
            .fetch_one(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("create user failed: {e}")))?;

            if let Some((ref code_hash, expires_at)) = activation_hash_pair {
                sqlx::query(
                    r#"
                    INSERT INTO activation_codes (id, user_id, code_hash, expires_at, created_by)
                    VALUES ($1, $2, $3, $4, $5)
                    "#,
                )
                .bind(Uuid::now_v7())
                .bind(user_id)
                .bind(code_hash)
                .bind(expires_at)
                .bind(claims.sub)
                .execute(&mut *tx)
                .await
                .map_err(|e| AppError::Internal(format!("create activation code failed: {e}")))?;
            }

            // Auto-join hospital announcement room and the user's own department room
            sqlx::query(
                r#"
                INSERT INTO conversation_members (conversation_id, user_id, role)
                SELECT id, $1, 'member' FROM conversations
                WHERE type = 'department'
                  AND (title = 'Thông báo toàn viện' OR department_id = $2)
                ON CONFLICT DO NOTHING
                "#,
            )
            .bind(user_id)
            .bind(dept_id)
            .execute(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("auto-join default rooms failed: {e}")))?;

            tx.commit()
                .await
                .map_err(|e| AppError::Internal(format!("commit create user failed: {e}")))?;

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
            "position_id": target_position_id,
            "position_code": target_pos.code,
            "use_activation_code": body.use_activation_code,
        }),
    )
    .await;

    let mut payload = serde_json::json!({
        "id": legacy_id,
        "uuid": user_id,
        "employee_code": employee_code,
    });
    if let (Some(code), Some((_, exp))) = (activation_plain, activation_hash_pair) {
        payload["activation_code"] = serde_json::Value::String(code);
        payload["expires_at"] = serde_json::Value::String(exp.to_rfc3339());
    }
    Ok(admin_ok(payload, "Đã tạo tài khoản"))
}

#[derive(Debug, Deserialize)]
pub struct EditUserBody {
    pub id: Option<i32>,
    pub username: Option<String>,
    pub name: Option<String>,
    pub title: Option<String>,
    pub password: Option<String>,
    pub email: Option<String>,
    pub department_id: Option<Uuid>,
    pub department: Option<String>,
    pub note: Option<String>,
    pub role: Option<String>,
    pub position_id: Option<Uuid>,
    pub clear_visibility_override: Option<bool>,
    pub visibility_scope_override: Option<String>,
    pub visible_department_ids_override: Option<Vec<Uuid>>,
    pub storage_quota_bytes: Option<u64>,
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
    let caller = require_perm(&state, claims.sub, Permission::UsersManage).await?;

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

    if let Some(quota) = body.storage_quota_bytes
        && quota > MAX_STORAGE_QUOTA_BYTES
    {
        return Err(AppError::BadRequest(
            "Hạn mức lưu trữ vượt quá giới hạn tối đa (100 GiB)".to_string(),
        ));
    }

    // Resolve target user UUID for unified hierarchy, SUPER_ADMIN, and mandatory-2FA checks.
    let target_user_id: Uuid = match &state.store {
        DataStore::Memory(mem) => {
            let users = mem.webadmin_list_users().await;
            users
                .into_iter()
                .find(|u| {
                    body.id == Some(u.legacy_id)
                        || body
                            .username
                            .as_deref()
                            .is_some_and(|e| e.trim().eq_ignore_ascii_case(&u.employee_code))
                })
                .map(|u| u.id)
                .ok_or_else(|| AppError::NotFound("user not found".to_string()))?
        }
        DataStore::Postgres(pool) => if let Some(lid) = body.id {
            sqlx::query_scalar("SELECT id FROM users WHERE legacy_remote_user_id = $1 LIMIT 1")
                .bind(lid)
                .fetch_optional(pool)
                .await
        } else if let Some(ref emp) = body.username {
            sqlx::query_scalar("SELECT id FROM users WHERE UPPER(employee_code) = $1 LIMIT 1")
                .bind(emp.trim().to_ascii_uppercase())
                .fetch_optional(pool)
                .await
        } else {
            return Err(AppError::BadRequest("id or username required".to_string()));
        }
        .map_err(|e| AppError::Internal(e.to_string()))?
        .ok_or_else(|| AppError::NotFound("user not found".to_string()))?,
    };

    let target_access = resolve_user_access(&state, target_user_id).await?;
    assert_can_manage_target_user(&caller, &target_access)?;

    // Determine effective next position (strict role-only RBAC: ignore per-user `permissions`).
    let requested_pos_id = body.position_id.or_else(|| {
        if body.is_admin == Some(true) && body.is_super_admin == Some(true) {
            Some(POS_SUPER_ADMIN)
        } else if body.is_admin == Some(true) {
            Some(POS_ADMIN_IT)
        } else if body.is_admin == Some(false) && target_access.is_admin_role() {
            Some(POS_STAFF)
        } else {
            None
        }
    });
    let next_pos_dto = if let Some(pid) = requested_pos_id {
        let pos = load_position_by_id(&state, pid).await?;
        assert_can_assign_position(&caller, &pos)?;
        Some(pos)
    } else {
        None
    };

    // Protect last active SUPER_ADMIN from demotion or lockout.
    if target_access.position_code == "SUPER_ADMIN" {
        let demoting = next_pos_dto
            .as_ref()
            .is_some_and(|p| p.code != "SUPER_ADMIN");
        let locking = matches!(
            status_opt,
            Some(AccountStatus::Suspended | AccountStatus::Deactivated)
        );
        if (demoting || locking) && count_active_super_admins(&state).await? <= 1 {
            return Err(AppError::BadRequest(
                "Không thể hạ quyền hoặc khóa Quản trị viên cấp cao (SUPER_ADMIN) cuối cùng"
                    .to_string(),
            ));
        }
    }

    // Enforce mandatory 2FA: privileged roles cannot disable 2FA.
    let next_requires_2fa = if let Some(ref pos) = next_pos_dto {
        let perm_set = pos.permissions.iter().copied().collect();
        position_requires_mandatory_2fa(&pos.code, pos.level, &perm_set)
    } else {
        target_access.requires_mandatory_2fa()
    };
    if next_requires_2fa && matches!(totp_update, Some((false, _))) && target_access.totp_enabled {
        return Err(AppError::BadRequest(
            "Không thể tắt xác thực 2FA đối với tài khoản Quản trị viên (Admin / Super Admin)"
                .to_string(),
        ));
    }

    let update_vis_override =
        body.clear_visibility_override == Some(true) || body.visibility_scope_override.is_some();
    let vis_override_val = if body.clear_visibility_override == Some(true) {
        None
    } else {
        parse_opt_visibility_scope(body.visibility_scope_override.as_deref())
    };
    let vis_override_patch = update_vis_override.then_some(vis_override_val);
    let vis_depts_patch = if body.clear_visibility_override == Some(true) {
        Some(None)
    } else {
        body.visible_department_ids_override.clone().map(Some)
    };
    let position_patch = next_pos_dto.as_ref().map(|p| Some(p.id));
    let next_role = next_pos_dto
        .as_ref()
        .map(|p| derive_legacy_role_from_position(&p.code, p.level));
    let next_is_super = next_pos_dto
        .as_ref()
        .map(|p| p.code == "SUPER_ADMIN")
        .unwrap_or_else(|| target_access.position_code == "SUPER_ADMIN");

    let (legacy_id, user_id) = match &state.store {
        DataStore::Memory(mem) => {
            mem.webadmin_edit_user(WebAdminUserEditInput {
                legacy_id: body.id,
                employee_code: body.username.clone(),
                full_name: body.name.clone(),
                title: body.title.clone(),
                password_hash,
                email: body.email.clone(),
                department_id: body.department_id,
                department_name: body.department.clone(),
                note: body.note.clone(),
                role: next_role,
                position_id: position_patch,
                visibility_scope_override: vis_override_patch,
                visible_department_ids_override: vis_depts_patch,
                storage_quota_bytes: body.storage_quota_bytes,
                is_admin: None,
                is_super_admin: Some(next_is_super),
                it_duty_eligible: body.it_duty_eligible,
                permissions: None,
                status: status_opt,
                totp_update,
            })
            .await?
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT id, COALESCE(legacy_remote_user_id, 0) AS legacy_id, employee_code, department_id FROM users WHERE id = $1 LIMIT 1",
            )
            .bind(target_user_id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("user not found".to_string()))?;

            let user_id: Uuid = row.get("id");
            let legacy_id: i32 = row.get("legacy_id");
            let emp_code: String = row.get("employee_code");
            let old_dept_id: Uuid = row.get("department_id");
            let is_root = emp_code.eq_ignore_ascii_case("ADMIN001") || legacy_id == 1;

            if is_root
                && next_pos_dto
                    .as_ref()
                    .is_some_and(|p| p.code != "SUPER_ADMIN")
            {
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

            let dept_id: Option<Uuid> = if let Some(explicit_id) = body.department_id {
                let exists = sqlx::query_scalar::<_, bool>(
                    "SELECT EXISTS (SELECT 1 FROM departments WHERE id = $1)",
                )
                .bind(explicit_id)
                .fetch_one(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
                if !exists {
                    return Err(AppError::BadRequest("Khoa/Phòng không tồn tại".to_string()));
                }
                Some(explicit_id)
            } else {
                match body.department.as_deref() {
                    Some(d) => resolve_or_create_pg_department(pool, d).await?,
                    None => None,
                }
            };

            let update_pos = next_pos_dto.is_some();
            let next_pos_id = next_pos_dto.as_ref().map(|p| p.id);
            let next_role_str = next_role.map(|r| r.as_str());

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

            let vis_ov_str = vis_override_val.map(|s| s.as_str().to_string());
            let update_vis_depts = vis_depts_patch.is_some();
            let vis_depts_json = vis_depts_patch
                .as_ref()
                .and_then(|o| o.as_ref())
                .map(|ids| uuid_list_to_json(ids));

            let mut tx = pool
                .begin()
                .await
                .map_err(|e| AppError::Internal(format!("begin edit tx failed: {e}")))?;

            sqlx::query(
                r#"
                UPDATE users
                SET full_name = COALESCE($2, full_name),
                    full_name_normalized = COALESCE($3, full_name_normalized),
                    title = COALESCE($17, title),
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
                    visibility_scope_override = CASE WHEN $18 THEN $19 ELSE visibility_scope_override END,
                    visible_department_ids_override = CASE WHEN $20 THEN $21 ELSE visible_department_ids_override END,
                    storage_quota_bytes = COALESCE($22, storage_quota_bytes),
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
            .bind(next_role_str)
            .bind(body.it_duty_eligible)
            .bind(status_opt.as_ref().map(AccountStatus::as_str))
            .bind(password_hash.as_deref())
            .bind(update_pos)
            .bind(next_pos_id)
            .bind(totp_update.is_some())
            .bind(totp_update.as_ref().map(|(e, _)| *e).unwrap_or(false))
            .bind(totp_update.as_ref().and_then(|(_, s)| s.as_deref()))
            .bind(next_is_super)
            .bind(body.title.as_deref().map(str::trim))
            .bind(update_vis_override)
            .bind(&vis_ov_str)
            .bind(update_vis_depts)
            .bind(&vis_depts_json)
            .bind(body.storage_quota_bytes.map(|q| q as i64))
            .execute(&mut *tx)
            .await
            .map_err(|e| AppError::Internal(format!("update user failed: {e}")))?;

            if let Some(new_dept_id) = dept_id
                && new_dept_id != old_dept_id
            {
                let _ = sqlx::query(
                    r#"
                    DELETE FROM conversation_members
                    WHERE user_id = $1
                      AND conversation_id IN (
                        SELECT id FROM conversations
                        WHERE type = 'department'
                          AND department_id = $2
                          AND COALESCE(title, '') <> 'Thông báo toàn viện'
                      )
                    "#,
                )
                .bind(user_id)
                .bind(old_dept_id)
                .execute(&mut *tx)
                .await;

                let _ = sqlx::query(
                    r#"
                    INSERT INTO conversation_members (conversation_id, user_id, role)
                    SELECT id, $1, 'member' FROM conversations
                    WHERE type = 'department' AND department_id = $2
                    ON CONFLICT DO NOTHING
                    "#,
                )
                .bind(user_id)
                .bind(new_dept_id)
                .execute(&mut *tx)
                .await;
            }

            if revoke_sessions {
                let _ = sqlx::query(
                    "UPDATE user_devices SET revoked_at = NOW(), refresh_token_hash = NULL WHERE user_id = $1 AND revoked_at IS NULL",
                )
                .bind(user_id)
                .execute(&mut *tx)
                .await;
            }

            tx.commit()
                .await
                .map_err(|e| AppError::Internal(format!("commit update user failed: {e}")))?;
            (legacy_id, user_id)
        }
    };

    if let Ok(access) = resolve_user_access(&state, user_id).await {
        let all_depts = load_all_departments_cached(&state).await;
        let meta = build_connected_user_meta(&access, &all_depts);
        state.hub.update_user_meta(user_id, meta).await;
    }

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
    let caller = require_perm(&state, claims.sub, Permission::UsersManage).await?;

    let mut super_admin_delete_count = 0i64;
    let deleted = match &state.store {
        DataStore::Memory(mem) => {
            let users = mem.webadmin_list_users().await;
            for u in users.iter().filter(|u| body.ids.contains(&u.legacy_id)) {
                let target_access = resolve_user_access(&state, u.id).await?;
                assert_can_manage_target_user(&caller, &target_access)?;
                if target_access.position_code == "SUPER_ADMIN" {
                    super_admin_delete_count += 1;
                }
            }
            if super_admin_delete_count > 0
                && count_active_super_admins(&state).await? - super_admin_delete_count < 1
            {
                return Err(AppError::BadRequest(
                    "Không thể xóa Quản trị viên cấp cao (SUPER_ADMIN) cuối cùng của hệ thống"
                        .to_string(),
                ));
            }
            mem.webadmin_delete_users(claims.sub, &body.ids).await?
        }
        DataStore::Postgres(pool) => {
            let mut targets = Vec::new();
            for lid in &body.ids {
                if let Some(r) = sqlx::query(
                    "SELECT id, employee_code, COALESCE(legacy_remote_user_id, 0) AS legacy_id FROM users WHERE legacy_remote_user_id = $1 LIMIT 1",
                )
                .bind(*lid)
                .fetch_optional(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?
                {
                    let uid: Uuid = r.get("id");
                    let code: String = r.get("employee_code");
                    let leg: i32 = r.get("legacy_id");
                    let target_access = resolve_user_access(&state, uid).await?;
                    assert_can_manage_target_user(&caller, &target_access)?;
                    if code.eq_ignore_ascii_case("ADMIN001") || leg == 1 {
                        return Err(AppError::BadRequest(
                            "Không thể xóa tài khoản Root/Admin hệ thống".to_string(),
                        ));
                    }
                    if uid == claims.sub {
                        return Err(AppError::BadRequest(
                            "Không thể tự xóa tài khoản đang đăng nhập".to_string(),
                        ));
                    }
                    if target_access.position_code == "SUPER_ADMIN" {
                        super_admin_delete_count += 1;
                    }
                    targets.push(uid);
                }
            }
            if super_admin_delete_count > 0
                && count_active_super_admins(&state).await? - super_admin_delete_count < 1
            {
                return Err(AppError::BadRequest(
                    "Không thể xóa Quản trị viên cấp cao (SUPER_ADMIN) cuối cùng của hệ thống"
                        .to_string(),
                ));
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
    require_perm(&state, claims.sub, Permission::UsersManage).await?;

    let (key, url) = generate_totp_secret_and_url(&body.username);

    Ok(admin_ok(
        serde_json::json!({ "key": key, "url": url }),
        "ok",
    ))
}
