//! Support Tickets (F8), IT Duty Shift Schedule, and scoped Support TV Tokens (`btv_...`).

use super::user_ref::{
    UserRef, default_compensatory_date, hospital_offset, load_user_directory, monday_of_week,
    parse_hhmm, resolve_user_ref,
};
use super::{
    SUPPORT_TV_TOKEN_PREFIX, admin_ok, require_any_perm, require_perm, validate_safe_device_code,
};
use crate::error::AppError;
use crate::modules::access::resolve_user_access;
use crate::modules::audit::record_audit_event_ex;
use crate::security::{RequireAuth, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{
    ItDutySettingsRecord, ItDutyShiftRecord, ManualTaskRecord, SupportTicketRecord,
    SupportTvTokenRecord,
};
use axum::{
    Json,
    extract::{Path, Query, State},
    http::{HeaderMap, header},
};
use chrono::{DateTime, NaiveDate, TimeZone, Utc};
use rand::RngCore;
use serde::Deserialize;
use shared_protocol::auth::{AuditCategory, AuditOutcome, AuditSeverity, Permission};
use sqlx::Row;
use std::collections::HashMap;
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

#[derive(Debug, Default, Deserialize)]
pub struct TicketFeedQuery {
    pub since_id: Option<i64>,
}

pub async fn ticket_feed(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<TicketFeedQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SupportManage).await?;
    let all = fetch_all_tickets(&state.store).await?;
    let open_count = all.iter().filter(|t| t.status == "open").count();
    let max_id = all
        .iter()
        .map(|t| t.id)
        .max()
        .unwrap_or(0)
        .max(query.since_id.unwrap_or(0));
    let list: Vec<SupportTicketRecord> = all
        .into_iter()
        .filter(|t| match query.since_id {
            Some(since) => t.id > since,
            None => matches!(t.status.as_str(), "open" | "assigned" | "in_progress"),
        })
        .take(50)
        .collect();
    Ok(Json(serde_json::json!({
        "code": 200,
        "data": list,
        "next_since_id": max_id,
        "open_count": open_count,
        "message": "ok",
    })))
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

    let now = Utc::now();
    let offset = hospital_offset();
    let hospital_now = now.with_timezone(&offset);
    let settings = fetch_duty_settings(&state.store).await?;
    let (sh, sm) = parse_hhmm(&settings.shift_start).unwrap_or((7, 0));
    let shifted = hospital_now
        - chrono::Duration::hours(i64::from(sh))
        - chrono::Duration::minutes(i64::from(sm));
    let monday = monday_of_week(shifted.date_naive());
    let week_start_str = monday.format("%Y-%m-%d").to_string();
    let week_end_date = monday + chrono::Duration::days(7);
    let week_start_utc = offset
        .from_local_datetime(&monday.and_hms_opt(0, 0, 0).expect("valid midnight"))
        .single()
        .expect("fixed offset is unambiguous")
        .with_timezone(&Utc);
    let week_end_utc = offset
        .from_local_datetime(&week_end_date.and_hms_opt(0, 0, 0).expect("valid midnight"))
        .single()
        .expect("fixed offset is unambiguous")
        .with_timezone(&Utc);
    let day_str = hospital_now.format("%Y-%m-%d").to_string();

    let dir = load_user_directory(&state.store).await?;
    let tickets = fetch_all_tickets(&state.store).await?;
    let tasks = fetch_all_manual_tasks(&state.store).await?;
    let all_shifts = fetch_duty_shifts(&state.store).await?;

    let mut waiting: Vec<serde_json::Value> = Vec::new();
    let mut active: Vec<serde_json::Value> = Vec::new();
    let mut completed: Vec<(DateTime<Utc>, serde_json::Value)> = Vec::new();

    for t in &tickets {
        let name = t
            .assigned_user_id
            .and_then(|uid| dir.get(&uid))
            .map(|u| u.display_name())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| t.assigned_admin.clone());
        let item = serde_json::json!({
            "id": t.id,
            "kind": "support",
            "task_number": serde_json::Value::Null,
            "title": t.description,
            "status": t.status,
            "name": name,
            "category": t.category,
            "priority": t.priority,
            "created_at": t.created_at,
            "due_at": serde_json::Value::Null,
            "assigned_at": t.assigned_at,
            "started_at": t.started_at,
            "ended_at": t.ended_at.or_else(|| matches!(t.status.as_str(), "resolved" | "closed").then_some(t.updated_at)),
        });
        match t.status.as_str() {
            "open" => waiting.push(item),
            "assigned" | "in_progress" => active.push(item),
            "resolved" | "closed" => {
                let ended = t.ended_at.unwrap_or(t.updated_at);
                if ended.with_timezone(&offset).format("%Y-%m-%d").to_string() == day_str {
                    completed.push((ended, item));
                }
            }
            _ => {}
        }
    }

    for m in &tasks {
        let name = m
            .assignee_user_id
            .and_then(|uid| dir.get(&uid))
            .map(|u| u.display_name())
            .unwrap_or_default();
        let status = if m.status == "completed" {
            "resolved"
        } else {
            m.status.as_str()
        };
        let task_num = format!(
            "{}-{:02}",
            m.created_at.with_timezone(&offset).format("%Y%m%d"),
            m.daily_sequence.max(1)
        );
        let item = serde_json::json!({
            "id": m.id,
            "kind": "manual",
            "task_number": task_num,
            "title": m.title,
            "status": status,
            "name": name,
            "category": "",
            "priority": m.priority,
            "created_at": m.created_at,
            "due_at": m.due_at,
            "assigned_at": serde_json::Value::Null,
            "started_at": m.started_at,
            "ended_at": m.ended_at.or_else(|| matches!(status, "resolved" | "closed").then_some(m.updated_at)),
        });
        match status {
            "open" => waiting.push(item),
            "assigned" | "in_progress" => active.push(item),
            "resolved" | "closed" => {
                let ended = m.ended_at.unwrap_or(m.updated_at);
                if ended.with_timezone(&offset).format("%Y-%m-%d").to_string() == day_str {
                    completed.push((ended, item));
                }
            }
            _ => {}
        }
    }

    completed.sort_by_key(|a| std::cmp::Reverse(a.0));
    let completed_items: Vec<serde_json::Value> = completed
        .into_iter()
        .take(settings.completed_limit.clamp(1, 200) as usize)
        .map(|(_, v)| v)
        .collect();

    let mut week_shifts = Vec::new();
    let mut compensatory_leaves = Vec::new();
    let week_end_str = week_end_date.format("%Y-%m-%d").to_string();
    for s in &all_shifts {
        let name = dir
            .get(&s.user_id)
            .map(|u| u.display_name())
            .unwrap_or_default();
        if s.starts_at < week_end_utc && s.ends_at > week_start_utc {
            week_shifts.push(serde_json::json!({
                "id": s.id,
                "name": name,
                "starts_at": s.starts_at,
                "ends_at": s.ends_at,
            }));
        }
        let comp = if s.compensatory_date.trim().is_empty() {
            default_compensatory_date(s.starts_at)
        } else {
            s.compensatory_date.trim().to_string()
        };
        if comp >= week_start_str && comp < week_end_str {
            compensatory_leaves.push(serde_json::json!({
                "name": name,
                "date": comp,
            }));
        }
    }

    // Preserve legacy keys alongside full WebAdmin SupportTvPage snapshot fields.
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

    Ok(admin_ok(
        serde_json::json!({
            "server_time": now,
            "day": day_str,
            "week_start": week_start_str,
            "shift_start": settings.shift_start,
            "waiting": waiting,
            "active": active,
            "completed": completed_items,
            "shifts": week_shifts,
            "compensatory_leaves": compensatory_leaves,
            "active_tickets": active_tickets,
            "completed_tickets": completed_tickets,
            "duty_shifts": all_shifts,
            "generated_at": now,
        }),
        "ok",
    ))
}

async fn fetch_all_manual_tasks(store: &DataStore) -> Result<Vec<ManualTaskRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<ManualTaskRecord> = ops.manual_tasks.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            Ok(items)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at FROM manual_tasks ORDER BY id DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows
                .into_iter()
                .map(|r| ManualTaskRecord {
                    id: r.get("id"),
                    title: r.get("title"),
                    description: r.get("description"),
                    status: r.get("status"),
                    priority: r.get("priority"),
                    assignee_user_id: r.get("assignee_user_id"),
                    created_by: r.get("created_by"),
                    due_at: r.get("due_at"),
                    daily_sequence: r.get("daily_sequence"),
                    started_at: r.get("started_at"),
                    ended_at: r.get("ended_at"),
                    created_at: r.get("created_at"),
                    updated_at: r.get("updated_at"),
                })
                .collect())
        }
    }
}

async fn fetch_duty_settings(store: &DataStore) -> Result<ItDutySettingsRecord, AppError> {
    match store {
        DataStore::Memory(mem) => Ok(mem.it_ops.read().await.it_duty_settings.clone()),
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT shift_start, completed_limit, updated_at FROM it_duty_settings WHERE id = 1",
            )
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row
                .map(|r| ItDutySettingsRecord {
                    shift_start: r.get("shift_start"),
                    completed_limit: r.get("completed_limit"),
                    updated_at: r.get("updated_at"),
                })
                .unwrap_or_default())
        }
    }
}

async fn fetch_tv_tokens(store: &DataStore) -> Result<Vec<serde_json::Value>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut list: Vec<&SupportTvTokenRecord> = ops.support_tv_tokens.values().collect();
            list.sort_by_key(|t| t.id);
            Ok(list
                .into_iter()
                .map(|t| {
                    serde_json::json!({
                        "id": t.id,
                        "name": t.name,
                        "created_at": t.created_at,
                        "last_used_at": t.last_used_at,
                    })
                })
                .collect())
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, name, created_at, last_used_at FROM support_tv_tokens ORDER BY id ASC",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows
                .into_iter()
                .map(|r| {
                    serde_json::json!({
                        "id": r.get::<i64, _>("id"),
                        "name": r.get::<String, _>("name"),
                        "created_at": r.get::<DateTime<Utc>, _>("created_at"),
                        "last_used_at": r.get::<Option<DateTime<Utc>>, _>("last_used_at"),
                    })
                })
                .collect())
        }
    }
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
                "SELECT id, user_id, starts_at, ends_at, compensatory_date, created_at FROM it_duty_shifts ORDER BY starts_at ASC LIMIT 500",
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

#[derive(Debug, Default, Deserialize)]
pub struct ItDutyWeekQuery {
    pub week: Option<String>,
}

pub async fn get_it_duty_week(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ItDutyWeekQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let access = require_any_perm(
        &state,
        claims.sub,
        &[Permission::ItDutyManage, Permission::SupportManage],
    )
    .await?;

    let offset = hospital_offset();
    let target_date = match query
        .week
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(raw) => NaiveDate::parse_from_str(raw, "%Y-%m-%d")
            .map_err(|_| AppError::BadRequest("Ngày phải có định dạng YYYY-MM-DD".to_string()))?,
        None => Utc::now().with_timezone(&offset).date_naive(),
    };
    let monday = monday_of_week(target_date);
    let week_end_date = monday + chrono::Duration::days(7);
    let week_start_utc = offset
        .from_local_datetime(&monday.and_hms_opt(0, 0, 0).expect("valid midnight"))
        .single()
        .expect("fixed offset is unambiguous")
        .with_timezone(&Utc);
    let week_end_utc = offset
        .from_local_datetime(&week_end_date.and_hms_opt(0, 0, 0).expect("valid midnight"))
        .single()
        .expect("fixed offset is unambiguous")
        .with_timezone(&Utc);

    let settings = fetch_duty_settings(&state.store).await?;
    let dir: HashMap<Uuid, _> = load_user_directory(&state.store).await?;
    let mut staff_entries: Vec<_> = dir
        .values()
        .filter(|u| u.active && u.it_duty_eligible)
        .collect();
    staff_entries.sort_by_key(|u| u.display_name());
    let staff: Vec<serde_json::Value> = staff_entries
        .into_iter()
        .map(|u| serde_json::json!({ "id": u.web_id, "uuid": u.uuid, "name": u.display_name() }))
        .collect();

    let all_shifts = fetch_duty_shifts(&state.store).await?;
    let shifts: Vec<serde_json::Value> = all_shifts
        .into_iter()
        .filter(|s| s.starts_at < week_end_utc && s.ends_at > week_start_utc)
        .map(|s| {
            let entry = dir.get(&s.user_id);
            let web_id = entry.map(|u| u.web_id).unwrap_or(0);
            let name = entry.map(|u| u.display_name()).unwrap_or_default();
            let auto = s.compensatory_date.trim().is_empty();
            let comp = if auto {
                default_compensatory_date(s.starts_at)
            } else {
                s.compensatory_date.trim().to_string()
            };
            serde_json::json!({
                "id": s.id,
                "user_id": web_id,
                "user_uuid": s.user_id,
                "name": name,
                "starts_at": s.starts_at,
                "ends_at": s.ends_at,
                "compensatory_date": comp,
                "compensatory_date_automatic": auto,
            })
        })
        .collect();

    let mut payload = serde_json::json!({
        "week_start": monday.format("%Y-%m-%d").to_string(),
        "shift_start": if parse_hhmm(&settings.shift_start).is_some() { settings.shift_start } else { "07:00".to_string() },
        "completed_limit": settings.completed_limit.clamp(5, 10),
        "staff": staff,
        "shifts": shifts,
    });
    if access.has_permission(Permission::ItDutyManage) {
        let tokens = fetch_tv_tokens(&state.store).await?;
        payload["tv_tokens"] = serde_json::Value::Array(tokens);
    }
    Ok(admin_ok(payload, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct DutyShiftBody {
    pub user_id: UserRef,
    pub starts_at: DateTime<Utc>,
    pub ends_at: DateTime<Utc>,
    #[serde(default)]
    pub compensatory_date: String,
}

fn validate_compensatory_date(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    NaiveDate::parse_from_str(trimmed, "%Y-%m-%d").map_err(|_| {
        AppError::BadRequest("Ngày nghỉ bù phải có định dạng YYYY-MM-DD".to_string())
    })?;
    Ok(trimmed.to_string())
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
    let comp = validate_compensatory_date(&req.compensatory_date)?;
    let user = resolve_user_ref(&state.store, &req.user_id).await?;
    if !user.active {
        return Err(AppError::BadRequest(
            "Tài khoản nhân viên không hoạt động".to_string(),
        ));
    }
    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let overlaps = ops.it_duty_shifts.values().any(|s| {
                s.user_id == user.uuid && s.starts_at < req.ends_at && s.ends_at > req.starts_at
            });
            if overlaps {
                return Err(AppError::Conflict(
                    "Nhân viên đã có ca trực trùng giờ.".to_string(),
                ));
            }
            let id = ops.alloc_id();
            let rec = ItDutyShiftRecord {
                id,
                user_id: user.uuid,
                starts_at: req.starts_at,
                ends_at: req.ends_at,
                compensatory_date: comp,
                created_at: now,
            };
            ops.it_duty_shifts.insert(id, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let overlaps: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM it_duty_shifts WHERE user_id = $1 AND starts_at < $2 AND ends_at > $3)",
            )
            .bind(user.uuid)
            .bind(req.ends_at)
            .bind(req.starts_at)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if overlaps {
                return Err(AppError::Conflict(
                    "Nhân viên đã có ca trực trùng giờ.".to_string(),
                ));
            }
            let id: i64 = sqlx::query_scalar(
                "INSERT INTO it_duty_shifts (user_id, starts_at, ends_at, compensatory_date, created_at) VALUES ($1,$2,$3,$4,$5) RETURNING id",
            )
            .bind(user.uuid)
            .bind(req.starts_at)
            .bind(req.ends_at)
            .bind(&comp)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            ItDutyShiftRecord {
                id,
                user_id: user.uuid,
                starts_at: req.starts_at,
                ends_at: req.ends_at,
                compensatory_date: comp,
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
    let comp = validate_compensatory_date(&req.compensatory_date)?;
    let user = resolve_user_ref(&state.store, &req.user_id).await?;
    if !user.active {
        return Err(AppError::BadRequest(
            "Tài khoản nhân viên không hoạt động".to_string(),
        ));
    }
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if !ops.it_duty_shifts.contains_key(&id) {
                return Err(AppError::NotFound("shift not found".to_string()));
            }
            let overlaps = ops.it_duty_shifts.values().any(|s| {
                s.id != id
                    && s.user_id == user.uuid
                    && s.starts_at < req.ends_at
                    && s.ends_at > req.starts_at
            });
            if overlaps {
                return Err(AppError::Conflict(
                    "Nhân viên đã có ca trực trùng giờ.".to_string(),
                ));
            }
            let s = ops
                .it_duty_shifts
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("shift not found".to_string()))?;
            s.user_id = user.uuid;
            s.starts_at = req.starts_at;
            s.ends_at = req.ends_at;
            s.compensatory_date = comp;
            Ok(admin_ok(s.clone(), "shift updated"))
        }
        DataStore::Postgres(pool) => {
            let overlaps: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM it_duty_shifts WHERE id <> $1 AND user_id = $2 AND starts_at < $3 AND ends_at > $4)",
            )
            .bind(id)
            .bind(user.uuid)
            .bind(req.ends_at)
            .bind(req.starts_at)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if overlaps {
                return Err(AppError::Conflict(
                    "Nhân viên đã có ca trực trùng giờ.".to_string(),
                ));
            }
            let res = sqlx::query(
                "UPDATE it_duty_shifts SET user_id=$1, starts_at=$2, ends_at=$3, compensatory_date=$4 WHERE id=$5",
            )
            .bind(user.uuid)
            .bind(req.starts_at)
            .bind(req.ends_at)
            .bind(&comp)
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
    if parse_hhmm(&req.shift_start).is_none() {
        return Err(AppError::BadRequest(
            "Giờ vào ca phải có định dạng HH:mm".to_string(),
        ));
    }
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
