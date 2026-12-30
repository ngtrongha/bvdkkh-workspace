//! Support Tickets (F8), IT Duty Shift Schedule, and scoped Support TV Tokens (`btv_...`).

use super::{
    SUPPORT_TV_TOKEN_PREFIX, admin_ok, require_any_perm, require_perm, validate_safe_device_code,
};
use crate::error::AppError;
use crate::modules::access::resolve_user_access;
use crate::modules::audit::record_audit_event_ex;
use crate::security::{RequireAuth, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{ItDutyShiftRecord, SupportTicketRecord, SupportTvTokenRecord};
use axum::{
    Json,
    extract::{Path, Query, State},
    http::{HeaderMap, header},
};
use chrono::{DateTime, Utc};
use rand::RngCore;
use serde::Deserialize;
use shared_protocol::auth::{AuditCategory, AuditOutcome, AuditSeverity, Permission};
use sqlx::Row;
use uuid::Uuid;

fn extract_bearer(headers: &HeaderMap) -> Option<String> {
    let raw = headers.get(header::AUTHORIZATION)?.to_str().ok()?.trim();
    if let Some((scheme, tok)) = raw.split_once(' ')
        && scheme.eq_ignore_ascii_case("bearer")
    {
        return Some(tok.trim().to_string());
    }
    Some(raw.to_string())
}

#[derive(Debug, Deserialize)]
pub struct CreateTicketRequest {
    #[serde(alias = "device_id")]
    pub device_code: String,
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub ip_address: String,
    #[serde(default)]
    pub os: String,
    #[serde(default = "default_category")]
    pub category: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    pub description: String,
    #[serde(default)]
    pub contact_name: String,
    #[serde(default)]
    pub contact_phone: String,
    #[serde(default)]
    pub logs: String,
}

fn default_category() -> String {
    "general".to_string()
}

fn default_priority() -> String {
    "normal".to_string()
}

pub async fn create_ticket(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<CreateTicketRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&req.device_code)?;
    if req.description.trim().is_empty() {
        return Err(AppError::BadRequest("description is required".to_string()));
    }
    let priority = match req.priority.as_str() {
        "urgent" => "urgent",
        _ => "normal",
    };

    // If an authenticated user JWT is present, auto-populate requester context from the server-verified account.
    let mut requester_user_id: Option<Uuid> = None;
    let mut department_id: Option<Uuid> = None;
    let mut contact_name = req.contact_name.trim().to_string();
    if let Some(tok) = extract_bearer(&headers)
        && !tok.starts_with(SUPPORT_TV_TOKEN_PREFIX)
        && let Ok(claims) = state.security.tokens.verify_access_token(&tok)
        && let Ok(access) = resolve_user_access(&state, claims.sub).await
    {
        requester_user_id = Some(access.user_id);
        department_id = Some(access.department_id);
        if contact_name.is_empty() {
            contact_name = access.full_name;
        }
    }

    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = SupportTicketRecord {
                id,
                device_code: code,
                requester_user_id,
                department_id,
                hostname: req.hostname,
                username: req.username,
                ip_address: req.ip_address,
                os: req.os,
                category: req.category,
                priority: priority.to_string(),
                description: req.description.trim().to_string(),
                contact_name,
                contact_phone: req.contact_phone,
                logs: req.logs,
                status: "open".to_string(),
                assigned_user_id: None,
                assigned_admin: String::new(),
                assigned_at: None,
                session_id: String::new(),
                started_at: None,
                ended_at: None,
                duration_seconds: 0,
                resolution_note: String::new(),
                created_at: now,
                updated_at: now,
            };
            ops.support_tickets.insert(id, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let id: i64 = sqlx::query_scalar(
                r#"INSERT INTO support_tickets (
                    device_code, requester_user_id, department_id, hostname, username, ip_address, os,
                    category, priority, description, contact_name, contact_phone, logs, status, created_at, updated_at
                ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,'open',$14,$14)
                RETURNING id"#,
            )
            .bind(&code)
            .bind(requester_user_id)
            .bind(department_id)
            .bind(&req.hostname)
            .bind(&req.username)
            .bind(&req.ip_address)
            .bind(&req.os)
            .bind(&req.category)
            .bind(priority)
            .bind(req.description.trim())
            .bind(&contact_name)
            .bind(&req.contact_phone)
            .bind(&req.logs)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            SupportTicketRecord {
                id,
                device_code: code,
                requester_user_id,
                department_id,
                hostname: req.hostname,
                username: req.username,
                ip_address: req.ip_address,
                os: req.os,
                category: req.category,
                priority: priority.to_string(),
                description: req.description.trim().to_string(),
                contact_name,
                contact_phone: req.contact_phone,
                logs: req.logs,
                status: "open".to_string(),
                assigned_user_id: None,
                assigned_admin: String::new(),
                assigned_at: None,
                session_id: String::new(),
                started_at: None,
                ended_at: None,
                duration_seconds: 0,
                resolution_note: String::new(),
                created_at: now,
                updated_at: now,
            }
        }
    };
    Ok(admin_ok(rec, "ticket created"))
}

#[derive(Debug, Deserialize)]
pub struct LatestTicketQuery {
    pub device_id: String,
}

pub async fn latest_ticket(
    State(state): State<AppState>,
    Query(query): Query<LatestTicketQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&query.device_id)?;
    let ticket = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.support_tickets
                .values()
                .filter(|t| t.device_code == code)
                .max_by_key(|t| t.id)
                .cloned()
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT id, device_code, requester_user_id, department_id, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_user_id, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at FROM support_tickets WHERE device_code = $1 ORDER BY id DESC LIMIT 1",
            )
            .bind(&code)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            row.map(row_to_ticket)
        }
    };
    Ok(admin_ok(ticket, "ok"))
}

fn row_to_ticket(r: sqlx::postgres::PgRow) -> SupportTicketRecord {
    SupportTicketRecord {
        id: r.get("id"),
        device_code: r.get("device_code"),
        requester_user_id: r.get("requester_user_id"),
        department_id: r.get("department_id"),
        hostname: r.get("hostname"),
        username: r.get("username"),
        ip_address: r.get("ip_address"),
        os: r.get("os"),
        category: r.get("category"),
        priority: r.get("priority"),
        description: r.get("description"),
        contact_name: r.get("contact_name"),
        contact_phone: r.get("contact_phone"),
        logs: r.get("logs"),
        status: r.get("status"),
        assigned_user_id: r.get("assigned_user_id"),
        assigned_admin: r.get("assigned_admin"),
        assigned_at: r.get("assigned_at"),
        session_id: r.get("session_id"),
        started_at: r.get("started_at"),
        ended_at: r.get("ended_at"),
        duration_seconds: r.get("duration_seconds"),
        resolution_note: r.get("resolution_note"),
        created_at: r.get("created_at"),
        updated_at: r.get("updated_at"),
    }
}

async fn fetch_all_tickets(store: &DataStore) -> Result<Vec<SupportTicketRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut list: Vec<SupportTicketRecord> =
                ops.support_tickets.values().cloned().collect();
            list.sort_by_key(|a| std::cmp::Reverse(a.id));
            Ok(list)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, device_code, requester_user_id, department_id, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_user_id, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at FROM support_tickets ORDER BY id DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows.into_iter().map(row_to_ticket).collect())
        }
    }
}

pub async fn list_tickets(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let list = fetch_all_tickets(&state.store).await?;
    Ok(admin_ok(
        serde_json::json!({ "list": list, "total": list.len() }),
        "ok",
    ))
}

pub async fn ticket_feed(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let list: Vec<SupportTicketRecord> = fetch_all_tickets(&state.store)
        .await?
        .into_iter()
        .filter(|t| matches!(t.status.as_str(), "open" | "assigned" | "in_progress"))
        .take(50)
        .collect();
    Ok(admin_ok(list, "ok"))
}

pub async fn ticket_stats(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let list = fetch_all_tickets(&state.store).await?;
    let open = list.iter().filter(|t| t.status == "open").count();
    let in_progress = list
        .iter()
        .filter(|t| matches!(t.status.as_str(), "assigned" | "in_progress"))
        .count();
    let resolved = list
        .iter()
        .filter(|t| matches!(t.status.as_str(), "resolved" | "closed"))
        .count();
    Ok(admin_ok(
        serde_json::json!({
            "total": list.len(),
            "open": open,
            "in_progress": in_progress,
            "resolved": resolved,
        }),
        "ok",
    ))
}

pub async fn get_ticket(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let found = fetch_all_tickets(&state.store)
        .await?
        .into_iter()
        .find(|t| t.id == id)
        .ok_or_else(|| AppError::NotFound("ticket not found".to_string()))?;
    Ok(admin_ok(found, "ok"))
}

pub async fn claim_ticket(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    let access = require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let t = ops
                .support_tickets
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("ticket not found".to_string()))?;
            t.assigned_user_id = Some(access.user_id);
            t.assigned_admin = access.full_name.clone();
            t.assigned_at = Some(now);
            t.status = "assigned".to_string();
            t.updated_at = now;
            Ok(admin_ok(t.clone(), "ticket claimed"))
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "UPDATE support_tickets SET assigned_user_id=$1, assigned_admin=$2, assigned_at=$3, status='assigned', updated_at=$3 WHERE id=$4 RETURNING id, device_code, requester_user_id, department_id, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_user_id, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at",
            )
            .bind(access.user_id)
            .bind(&access.full_name)
            .bind(now)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("ticket not found".to_string()))?;
            Ok(admin_ok(row_to_ticket(row), "ticket claimed"))
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct UpdateTicketStatusBody {
    pub status: String,
    #[serde(default)]
    pub resolution_note: String,
}

pub async fn update_ticket_status(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<UpdateTicketStatusBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    if !matches!(
        req.status.as_str(),
        "open" | "assigned" | "in_progress" | "resolved" | "closed"
    ) {
        return Err(AppError::BadRequest("invalid ticket status".to_string()));
    }
    let now = Utc::now();
    let is_done = matches!(req.status.as_str(), "resolved" | "closed");
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let t = ops
                .support_tickets
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("ticket not found".to_string()))?;
            t.status = req.status.clone();
            if !req.resolution_note.is_empty() {
                t.resolution_note = req.resolution_note.clone();
            }
            if is_done {
                t.ended_at = Some(now);
            }
            t.updated_at = now;
            Ok(admin_ok(t.clone(), "status updated"))
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                r#"UPDATE support_tickets
                   SET status = $1,
                       resolution_note = CASE WHEN $2 <> '' THEN $2 ELSE resolution_note END,
                       ended_at = CASE WHEN $3 THEN $4 ELSE ended_at END,
                       updated_at = $4
                   WHERE id = $5
                   RETURNING id, device_code, requester_user_id, department_id, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_user_id, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at"#,
            )
            .bind(&req.status)
            .bind(&req.resolution_note)
            .bind(is_done)
            .bind(now)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("ticket not found".to_string()))?;
            Ok(admin_ok(row_to_ticket(row), "status updated"))
        }
    }
}

pub async fn delete_ticket(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.support_tickets.remove(&id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM support_tickets WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "deleted"))
}

/// Scoped read-only Support TV dashboard endpoint (`Authorization: Bearer btv_...`).
pub async fn support_tv_snapshot(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, AppError> {
    let raw_tok = extract_bearer(&headers)
        .filter(|t| t.starts_with(SUPPORT_TV_TOKEN_PREFIX))
        .ok_or_else(|| AppError::Unauthorized("missing support TV token".to_string()))?;
    let tok_hash = sha256_hex(raw_tok.as_bytes());
    let now = Utc::now();

    let authorized = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let matched = ops
                .support_tv_tokens
                .values_mut()
                .find(|t| t.token_hash == tok_hash);
            if let Some(t) = matched {
                t.last_used_at = Some(now);
                true
            } else {
                false
            }
        }
        DataStore::Postgres(pool) => {
            let res =
                sqlx::query("UPDATE support_tv_tokens SET last_used_at = $1 WHERE token_hash = $2")
                    .bind(now)
                    .bind(&tok_hash)
                    .execute(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
            res.rows_affected() > 0
        }
    };
    if !authorized {
        return Err(AppError::Unauthorized(
            "invalid or revoked support TV token".to_string(),
        ));
    }

    let tickets = fetch_all_tickets(&state.store).await?;
    let active_tickets: Vec<SupportTicketRecord> = tickets
        .iter()
        .filter(|t| matches!(t.status.as_str(), "open" | "assigned" | "in_progress"))
        .cloned()
        .collect();
    let completed_tickets: Vec<SupportTicketRecord> = tickets
        .into_iter()
        .filter(|t| matches!(t.status.as_str(), "resolved" | "closed"))
        .take(20)
        .collect();
    let shifts = fetch_duty_shifts(&state.store).await?;

    Ok(admin_ok(
        serde_json::json!({
            "active_tickets": active_tickets,
            "completed_tickets": completed_tickets,
            "duty_shifts": shifts,
            "generated_at": now,
        }),
        "ok",
    ))
}

async fn fetch_duty_shifts(store: &DataStore) -> Result<Vec<ItDutyShiftRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut list: Vec<ItDutyShiftRecord> = ops.it_duty_shifts.values().cloned().collect();
            list.sort_by_key(|s| s.starts_at);
            Ok(list)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, user_id, starts_at, ends_at, compensatory_date, created_at FROM it_duty_shifts ORDER BY starts_at ASC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows
                .into_iter()
                .map(|r| ItDutyShiftRecord {
                    id: r.get("id"),
                    user_id: r.get("user_id"),
                    starts_at: r.get("starts_at"),
                    ends_at: r.get("ends_at"),
                    compensatory_date: r.get("compensatory_date"),
                    created_at: r.get("created_at"),
                })
                .collect())
        }
    }
}

pub async fn get_it_duty_week(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::ItDutyManage, Permission::SupportManage],
    )
    .await?;
    let shifts = fetch_duty_shifts(&state.store).await?;
    Ok(admin_ok(serde_json::json!({ "shifts": shifts }), "ok"))
}

#[derive(Debug, Deserialize)]
pub struct DutyShiftBody {
    pub user_id: Uuid,
    pub starts_at: DateTime<Utc>,
    pub ends_at: DateTime<Utc>,
    #[serde(default)]
    pub compensatory_date: String,
}

pub async fn create_duty_shift(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DutyShiftBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    if req.ends_at <= req.starts_at {
        return Err(AppError::BadRequest(
            "ends_at must be after starts_at".to_string(),
        ));
    }
    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = ItDutyShiftRecord {
                id,
                user_id: req.user_id,
                starts_at: req.starts_at,
                ends_at: req.ends_at,
                compensatory_date: req.compensatory_date,
                created_at: now,
            };
            ops.it_duty_shifts.insert(id, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let id: i64 = sqlx::query_scalar(
                "INSERT INTO it_duty_shifts (user_id, starts_at, ends_at, compensatory_date, created_at) VALUES ($1,$2,$3,$4,$5) RETURNING id",
            )
            .bind(req.user_id)
            .bind(req.starts_at)
            .bind(req.ends_at)
            .bind(&req.compensatory_date)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            ItDutyShiftRecord {
                id,
                user_id: req.user_id,
                starts_at: req.starts_at,
                ends_at: req.ends_at,
                compensatory_date: req.compensatory_date,
                created_at: now,
            }
        }
    };
    Ok(admin_ok(rec, "shift created"))
}

pub async fn update_duty_shift(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<DutyShiftBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    if req.ends_at <= req.starts_at {
        return Err(AppError::BadRequest(
            "ends_at must be after starts_at".to_string(),
        ));
    }
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let s = ops
                .it_duty_shifts
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("shift not found".to_string()))?;
            s.user_id = req.user_id;
            s.starts_at = req.starts_at;
            s.ends_at = req.ends_at;
            s.compensatory_date = req.compensatory_date;
            Ok(admin_ok(s.clone(), "shift updated"))
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE it_duty_shifts SET user_id=$1, starts_at=$2, ends_at=$3, compensatory_date=$4 WHERE id=$5",
            )
            .bind(req.user_id)
            .bind(req.starts_at)
            .bind(req.ends_at)
            .bind(&req.compensatory_date)
            .bind(id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("shift not found".to_string()));
            }
            Ok(admin_ok(serde_json::json!({ "id": id }), "shift updated"))
        }
    }
}

pub async fn delete_duty_shift(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.it_duty_shifts.remove(&id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM it_duty_shifts WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "deleted"))
}

#[derive(Debug, Deserialize)]
pub struct DutySettingsBody {
    pub shift_start: String,
    pub completed_limit: i32,
}

pub async fn update_duty_settings(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DutySettingsBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    let limit = req.completed_limit.clamp(1, 200);
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.it_duty_settings.shift_start = req.shift_start.clone();
            ops.it_duty_settings.completed_limit = limit;
            ops.it_duty_settings.updated_at = Utc::now();
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "INSERT INTO it_duty_settings (id, shift_start, completed_limit, updated_at) VALUES (1, $1, $2, NOW()) ON CONFLICT (id) DO UPDATE SET shift_start=$1, completed_limit=$2, updated_at=NOW()",
            )
            .bind(&req.shift_start)
            .bind(limit)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "shift_start": req.shift_start, "completed_limit": limit }),
        "ok",
    ))
}

#[derive(Debug, Default, Deserialize)]
pub struct CreateTvTokenBody {
    #[serde(default = "default_tv_name")]
    pub name: String,
}

fn default_tv_name() -> String {
    "Support TV".to_string()
}

pub async fn create_tv_token(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    body: Option<Json<CreateTvTokenBody>>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    let name = body
        .map(|b| b.0.name)
        .unwrap_or_else(default_tv_name)
        .trim()
        .to_string();
    let mut raw = [0u8; 24];
    rand::thread_rng().fill_bytes(&mut raw);
    let token = format!("{SUPPORT_TV_TOKEN_PREFIX}{}", hex::encode(raw));
    let token_hash = sha256_hex(token.as_bytes());
    let now = Utc::now();

    let id = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            ops.support_tv_tokens.insert(
                id,
                SupportTvTokenRecord {
                    id,
                    name: name.clone(),
                    token_hash,
                    created_by: Some(claims.sub),
                    created_at: now,
                    last_used_at: None,
                },
            );
            id
        }
        DataStore::Postgres(pool) => sqlx::query_scalar(
            "INSERT INTO support_tv_tokens (name, token_hash, created_by, created_at) VALUES ($1,$2,$3,$4) RETURNING id",
        )
        .bind(&name)
        .bind(&token_hash)
        .bind(claims.sub)
        .bind(now)
        .fetch_one(pool)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?,
    };

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "admin.support_tv_token_created",
        AuditCategory::Admin,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "support_tv_token",
        None,
        serde_json::json!({ "id": id, "name": name }),
    )
    .await;

    Ok(admin_ok(
        serde_json::json!({ "id": id, "name": name, "token": token, "created_at": now }),
        "token created",
    ))
}

pub async fn revoke_tv_token_by_id(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.support_tv_tokens.remove(&id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM support_tv_tokens WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "revoked"))
}

pub async fn revoke_all_tv_tokens(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ItDutyManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.support_tv_tokens.clear();
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM support_tv_tokens")
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "revoked_all": true }),
        "revoked",
    ))
}
