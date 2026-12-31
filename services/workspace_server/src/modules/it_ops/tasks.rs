//! Unified IT Tasks (manual tasks + F8 support tickets), multi-assignee workflows,
//! multipart attachments (path-traversal safe), assignment feed, and LAN-only PDF
//! Document Analysis (`taskpdf` — SenOCR + LAN Ollama with SSRF guard).

use super::user_ref::{
    UserDirEntry, UserRef, find_in_directory, hospital_offset, load_user_directory,
};
use super::{
    admin_ok, require_any_perm, require_perm, resolve_confined_path, validate_safe_filename,
};
use crate::error::AppError;
use crate::security::RequireAuth;
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{
    ManualTaskAssigneeRecord, ManualTaskAttachmentRecord, ManualTaskRecord, SupportTicketRecord,
    TaskAssignmentEventRecord, TaskDocumentAnalysisRecord,
};
use axum::{
    Json,
    body::Body,
    extract::{FromRequest, Multipart, Path, Query, Request, State},
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use shared_protocol::auth::Permission;
use sqlx::Row;
use std::collections::{HashMap, HashSet};
use std::net::IpAddr;
use uuid::Uuid;

const TASK_PAGE_SIZE: usize = 25;
const MAX_PDF_BYTES: usize = 10 * 1024 * 1024;
const MAX_ATTACHMENTS: usize = 20;
const MAX_ATTACHMENT_BYTES: usize = 100 * 1024 * 1024;

/// Strict SSRF guard for local Ollama/SenOCR HTTP endpoints: allows ONLY loopback,
/// RFC1918 private LAN IPs, or `.local` internal hostnames over HTTP/HTTPS.
pub fn validate_lan_ollama_url(raw: &str) -> Result<url::Url, AppError> {
    let parsed = url::Url::parse(raw.trim())
        .map_err(|_| AppError::BadRequest("invalid ollama url".to_string()))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err(AppError::Forbidden(
            "only http/https LAN endpoints are allowed for OCR/Ollama".to_string(),
        ));
    }
    let host = parsed
        .host_str()
        .ok_or_else(|| AppError::BadRequest("missing host in ollama url".to_string()))?;
    let host_lower = host.to_ascii_lowercase();
    let allowed = if host_lower == "localhost" || host_lower.ends_with(".local") {
        true
    } else if let Ok(ip) = host.trim_matches(['[', ']']).parse::<IpAddr>() {
        match ip {
            IpAddr::V4(v4) => v4.is_loopback() || v4.is_private(),
            IpAddr::V6(v6) => v6.is_loopback(),
        }
    } else {
        false
    };
    if !allowed {
        return Err(AppError::Forbidden(
            "public Internet hosts are blocked for task PDF analysis".to_string(),
        ));
    }
    Ok(parsed)
}

fn format_task_number(daily_seq: i32, created_at: DateTime<Utc>) -> String {
    let local = created_at.with_timezone(&hospital_offset());
    format!("{}-{:02}", local.format("%Y%m%d"), daily_seq.max(1))
}

fn normalize_status(raw: &str) -> &str {
    if raw == "completed" { "resolved" } else { raw }
}

fn is_closed_status(raw: &str) -> bool {
    matches!(raw, "resolved" | "closed" | "completed")
}

#[derive(Debug, Default, Deserialize)]
pub struct ListTasksQuery {
    pub page: Option<usize>,
    pub kind: Option<String>,
    pub scope: Option<String>,
    pub status: Option<String>,
    pub overdue: Option<String>,
}

async fn load_manual_tasks(store: &DataStore) -> Result<Vec<ManualTaskRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<ManualTaskRecord> = ops.manual_tasks.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            Ok(items)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at FROM manual_tasks ORDER BY id DESC LIMIT 500",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows.into_iter().map(row_to_task).collect())
        }
    }
}

async fn load_task_assignees_map(
    store: &DataStore,
) -> Result<HashMap<i64, Vec<ManualTaskAssigneeRecord>>, AppError> {
    let mut map: HashMap<i64, Vec<ManualTaskAssigneeRecord>> = HashMap::new();
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            for rec in ops.manual_task_assignees.values() {
                map.entry(rec.task_id).or_default().push(rec.clone());
            }
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, task_id, user_id, completed_at FROM manual_task_assignees ORDER BY id ASC",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            for r in rows {
                let rec = ManualTaskAssigneeRecord {
                    id: r.get("id"),
                    task_id: r.get("task_id"),
                    user_id: r.get("user_id"),
                    completed_at: r.get("completed_at"),
                };
                map.entry(rec.task_id).or_default().push(rec);
            }
        }
    }
    for list in map.values_mut() {
        list.sort_by_key(|a| a.id);
    }
    Ok(map)
}

async fn load_support_tickets(store: &DataStore) -> Result<Vec<SupportTicketRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut list: Vec<SupportTicketRecord> =
                ops.support_tickets.values().cloned().collect();
            list.sort_by_key(|t| std::cmp::Reverse(t.id));
            Ok(list)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, device_code, requester_user_id, department_id, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_user_id, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at FROM support_tickets ORDER BY id DESC LIMIT 500",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows
                .into_iter()
                .map(|r| SupportTicketRecord {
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
                })
                .collect())
        }
    }
}

pub async fn list_tasks(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListTasksQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let access = require_any_perm(
        &state,
        claims.sub,
        &[
            Permission::TasksManage,
            Permission::TasksWork,
            Permission::SupportManage,
        ],
    )
    .await?;

    let kind = query.kind.as_deref().unwrap_or("all");
    let scope = query.scope.as_deref().unwrap_or("all");
    let status_filter = query.status.as_deref().unwrap_or("all");
    let overdue_only = match query.overdue.as_deref().unwrap_or("false") {
        "true" | "1" => true,
        "false" | "0" => false,
        _ => {
            return Err(AppError::BadRequest(
                "Bộ lọc công việc không hợp lệ".to_string(),
            ));
        }
    };
    if !matches!(kind, "all" | "manual" | "support")
        || !matches!(scope, "all" | "mine" | "available")
        || !matches!(
            status_filter,
            "all" | "open" | "assigned" | "in_progress" | "resolved" | "closed"
        )
    {
        return Err(AppError::BadRequest(
            "Bộ lọc công việc không hợp lệ".to_string(),
        ));
    }
    let page = query.page.unwrap_or(1).max(1);
    let can_manage = access.has_permission(Permission::TasksManage);
    let can_work = can_manage || access.has_permission(Permission::TasksWork);
    let now = Utc::now();

    let dir = load_user_directory(&state.store).await?;
    let manual_tasks = if kind == "support" {
        Vec::new()
    } else {
        load_manual_tasks(&state.store).await?
    };
    let assignees_map = load_task_assignees_map(&state.store).await?;
    let support_tickets = if kind == "manual" {
        Vec::new()
    } else {
        load_support_tickets(&state.store).await?
    };

    let mut combined: Vec<(DateTime<Utc>, i64, serde_json::Value)> = Vec::new();

    type ResolvedAssignee = (i64, String, bool, Option<DateTime<Utc>>, Uuid);

    for t in manual_tasks {
        let status = normalize_status(&t.status);
        let raw_assignees = assignees_map.get(&t.id).cloned().unwrap_or_default();
        let assignees_resolved: Vec<ResolvedAssignee> = if !raw_assignees.is_empty() {
            raw_assignees
                .into_iter()
                .map(|a| {
                    let entry = dir.get(&a.user_id);
                    (
                        entry.map(|u| u.web_id).unwrap_or(0),
                        entry.map(|u| u.display_name()).unwrap_or_default(),
                        a.completed_at.is_some() || is_closed_status(status),
                        a.completed_at,
                        a.user_id,
                    )
                })
                .collect()
        } else if let Some(uid) = t.assignee_user_id {
            let entry = dir.get(&uid);
            vec![(
                entry.map(|u| u.web_id).unwrap_or(0),
                entry.map(|u| u.display_name()).unwrap_or_default(),
                is_closed_status(status),
                t.ended_at,
                uid,
            )]
        } else {
            Vec::new()
        };

        let is_mine = assignees_resolved
            .iter()
            .any(|(_, _, _, _, uid)| *uid == claims.sub);
        let user_completed = assignees_resolved
            .iter()
            .any(|(_, _, done, _, uid)| *uid == claims.sub && *done);
        let assignee_count = assignees_resolved.len();
        let completed_count = assignees_resolved.iter().filter(|a| a.2).count();
        let overdue = t
            .due_at
            .is_some_and(|d| d < now && !is_closed_status(status));

        if scope == "mine" && !is_mine {
            continue;
        }
        if scope == "available" && (status != "open" || assignee_count > 0) {
            continue;
        }
        if status_filter != "all" && status != status_filter {
            continue;
        }
        if overdue_only && !overdue {
            continue;
        }

        let first_id = assignees_resolved.first().map(|a| a.0).unwrap_or(0);
        let first_name = assignees_resolved
            .first()
            .map(|a| a.1.clone())
            .unwrap_or_default();
        let assignee_ids: Vec<i64> = assignees_resolved
            .iter()
            .map(|a| a.0)
            .filter(|id| *id > 0)
            .collect();
        let assignees_json: Vec<serde_json::Value> = assignees_resolved
            .iter()
            .map(|(id, name, completed, completed_at, _)| {
                serde_json::json!({
                    "id": id,
                    "name": name,
                    "completed": completed,
                    "completed_at": completed_at,
                })
            })
            .collect();

        let can_claim = can_work && status == "open";
        let can_start = can_work && (is_mine || can_manage) && status == "assigned";
        let can_complete =
            can_work && (is_mine || can_manage) && status == "in_progress" && !user_completed;

        combined.push((
            t.created_at,
            t.id,
            serde_json::json!({
                "id": t.id,
                "kind": "manual",
                "task_number": format_task_number(t.daily_sequence, t.created_at),
                "title": t.title,
                "description": t.description,
                "status": status,
                "priority": t.priority,
                "assignee_id": first_id,
                "assignee_name": first_name,
                "assignee_ids": assignee_ids,
                "assignees": assignees_json,
                "assignee_count": assignee_count,
                "completed_count": completed_count,
                "user_completed": user_completed,
                "due_at": t.due_at,
                "overdue": overdue,
                "created_at": t.created_at,
                "started_at": t.started_at,
                "ended_at": t.ended_at,
                "can_claim": can_claim,
                "can_start": can_start,
                "can_complete": can_complete,
            }),
        ));
    }

    for s in support_tickets {
        let status = s.status.as_str();
        let is_mine = s.assigned_user_id == Some(claims.sub);
        let entry = s.assigned_user_id.and_then(|uid| dir.get(&uid));
        let assignee_id = entry.map(|u| u.web_id).unwrap_or(0);
        let assignee_name = entry
            .map(|u| u.display_name())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| s.assigned_admin.clone());
        let assignee_count = usize::from(s.assigned_user_id.is_some());
        let completed_count = usize::from(assignee_count > 0 && is_closed_status(status));

        if scope == "mine" && !is_mine {
            continue;
        }
        if scope == "available" && status != "open" {
            continue;
        }
        if status_filter != "all" && status != status_filter {
            continue;
        }
        if overdue_only {
            continue;
        }

        let assignees_json = if assignee_count > 0 {
            vec![serde_json::json!({
                "id": assignee_id,
                "name": assignee_name,
                "completed": is_closed_status(status),
                "completed_at": if is_closed_status(status) { s.ended_at } else { None },
            })]
        } else {
            Vec::new()
        };
        let title = if !s.hostname.trim().is_empty() {
            format!("{} — {}", s.hostname.trim(), s.description.trim())
        } else {
            s.description.trim().to_string()
        };
        combined.push((
            s.created_at,
            s.id,
            serde_json::json!({
                "id": s.id,
                "kind": "support",
                "task_number": serde_json::Value::Null,
                "title": title,
                "description": s.description,
                "status": status,
                "priority": s.priority,
                "assignee_id": assignee_id,
                "assignee_name": assignee_name,
                "assignee_ids": if assignee_id > 0 { vec![assignee_id] } else { vec![] },
                "assignees": assignees_json,
                "assignee_count": assignee_count,
                "completed_count": completed_count,
                "user_completed": is_mine && is_closed_status(status),
                "due_at": serde_json::Value::Null,
                "overdue": false,
                "created_at": s.created_at,
                "started_at": s.started_at,
                "ended_at": s.ended_at,
                "can_claim": can_work && status == "open",
                "can_start": can_work && (is_mine || can_manage) && status == "assigned",
                "can_complete": can_work && (is_mine || can_manage) && status == "in_progress",
            }),
        ));
    }

    combined.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
    let total = combined.len();
    let start = (page - 1) * TASK_PAGE_SIZE;
    let list: Vec<serde_json::Value> = if start < total {
        combined
            .into_iter()
            .skip(start)
            .take(TASK_PAGE_SIZE)
            .map(|(_, _, v)| v)
            .collect()
    } else {
        Vec::new()
    };

    Ok(admin_ok(
        serde_json::json!({
            "list": list,
            "total": total,
            "page": page,
            "page_size": TASK_PAGE_SIZE,
            "can_manage": can_manage,
            "document_analysis_enabled": can_manage && state.config.ollama_url.is_some(),
        }),
        "ok",
    ))
}

fn row_to_task(r: sqlx::postgres::PgRow) -> ManualTaskRecord {
    ManualTaskRecord {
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
    }
}

pub async fn list_task_staff(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;
    let dir = load_user_directory(&state.store).await?;
    let mut staff_entries: Vec<&UserDirEntry> =
        dir.values().filter(|u| u.can_work_tasks()).collect();
    staff_entries.sort_by_key(|u| u.display_name());
    let staff: Vec<serde_json::Value> = staff_entries
        .into_iter()
        .map(|u| serde_json::json!({ "id": u.web_id, "uuid": u.uuid, "name": u.display_name() }))
        .collect();
    Ok(admin_ok(staff, "ok"))
}

#[derive(Debug, Default, Deserialize)]
struct TaskAttachmentInput {
    pub id: Option<i64>,
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub value: String,
}

#[derive(Debug, Default, Deserialize)]
struct TaskPayload {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub description: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    pub assignee_user_id: Option<Uuid>,
    pub assignee_id: Option<UserRef>,
    pub assignee_ids: Option<Vec<UserRef>>,
    pub due_at: Option<DateTime<Utc>>,
    pub attachments: Option<Vec<TaskAttachmentInput>>,
}

struct UploadedFile {
    file_name: String,
    bytes: Vec<u8>,
}

fn default_priority() -> String {
    "normal".to_string()
}

fn resolve_assignee_uuids(
    dir: &HashMap<Uuid, UserDirEntry>,
    payload: &TaskPayload,
) -> Result<Vec<Uuid>, AppError> {
    let mut out = Vec::new();
    let mut push_unique = |uid: Uuid| {
        if !out.contains(&uid) {
            out.push(uid);
        }
    };
    if let Some(uid) = payload.assignee_user_id {
        push_unique(uid);
    }
    if let Some(ref refs) = payload.assignee_ids {
        for r in refs {
            if r.is_zero() {
                continue;
            }
            let entry = find_in_directory(dir, r).ok_or_else(|| {
                AppError::BadRequest(
                    "Tài khoản nhân viên không tồn tại hoặc không hoạt động".to_string(),
                )
            })?;
            push_unique(entry.uuid);
        }
    } else if let Some(ref single) = payload.assignee_id
        && !single.is_zero()
    {
        let entry = find_in_directory(dir, single).ok_or_else(|| {
            AppError::BadRequest(
                "Tài khoản nhân viên không tồn tại hoặc không hoạt động".to_string(),
            )
        })?;
        push_unique(entry.uuid);
    }
    Ok(out)
}

async fn parse_task_request(req: Request) -> Result<(TaskPayload, Vec<UploadedFile>), AppError> {
    let ctype = req
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_ascii_lowercase();

    if ctype.starts_with("multipart/form-data") {
        let mut mp = Multipart::from_request(req, &())
            .await
            .map_err(|e| AppError::BadRequest(format!("invalid multipart body: {e}")))?;
        let mut payload_raw: Option<String> = None;
        let mut files: Vec<UploadedFile> = Vec::new();
        let mut total_bytes = 0usize;

        while let Some(field) = mp
            .next_field()
            .await
            .map_err(|e| AppError::BadRequest(format!("multipart field error: {e}")))?
        {
            let name = field.name().unwrap_or("").to_string();
            if name == "task" {
                let text = field
                    .text()
                    .await
                    .map_err(|e| AppError::BadRequest(format!("invalid task JSON field: {e}")))?;
                payload_raw = Some(text);
            } else if name == "files" || name == "file" {
                if files.len() >= MAX_ATTACHMENTS {
                    return Err(AppError::BadRequest(
                        "Quá số lượng tệp đính kèm tối đa (20)".to_string(),
                    ));
                }
                let orig_name = field.file_name().unwrap_or("attachment").to_string();
                let safe_name = validate_safe_filename(&orig_name)?;
                let data = field
                    .bytes()
                    .await
                    .map_err(|e| AppError::BadRequest(format!("failed reading upload: {e}")))?;
                total_bytes = total_bytes.saturating_add(data.len());
                if total_bytes > MAX_ATTACHMENT_BYTES {
                    return Err(AppError::BadRequest(
                        "Tổng dung lượng tệp đính kèm vượt quá 100 MiB".to_string(),
                    ));
                }
                files.push(UploadedFile {
                    file_name: safe_name,
                    bytes: data.to_vec(),
                });
            }
        }
        let raw = payload_raw
            .ok_or_else(|| AppError::BadRequest("missing 'task' JSON field".to_string()))?;
        let payload: TaskPayload = serde_json::from_str(&raw)
            .map_err(|e| AppError::BadRequest(format!("invalid task JSON: {e}")))?;
        Ok((payload, files))
    } else {
        let bytes = axum::body::to_bytes(req.into_body(), 4 * 1024 * 1024)
            .await
            .map_err(|e| AppError::BadRequest(format!("failed reading body: {e}")))?;
        let payload: TaskPayload = serde_json::from_slice(&bytes)
            .map_err(|e| AppError::BadRequest(format!("invalid JSON body: {e}")))?;
        Ok((payload, Vec::new()))
    }
}

async fn save_uploaded_task_files(
    dir: &std::path::Path,
    files: Vec<UploadedFile>,
) -> Result<Vec<(String, String)>, AppError> {
    if files.is_empty() {
        return Ok(Vec::new());
    }
    tokio::fs::create_dir_all(dir)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;
    let mut saved = Vec::with_capacity(files.len());
    for f in files {
        let ext = std::path::Path::new(&f.file_name)
            .extension()
            .and_then(|e| e.to_str())
            .filter(|e| e.len() <= 16 && e.bytes().all(|b| b.is_ascii_alphanumeric()))
            .map(|e| format!(".{}", e.to_ascii_lowercase()))
            .unwrap_or_default();
        let disk_name = format!("{}{ext}", Uuid::now_v7());
        let path = dir.join(&disk_name);
        tokio::fs::write(&path, &f.bytes)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        saved.push((f.file_name, disk_name));
    }
    Ok(saved)
}

fn validate_priority(raw: &str) -> Result<String, AppError> {
    match raw.trim() {
        "" | "normal" => Ok("normal".to_string()),
        "urgent" => Ok("urgent".to_string()),
        "high" => Ok("high".to_string()),
        _ => Err(AppError::BadRequest("Mức ưu tiên không hợp lệ".to_string())),
    }
}

pub async fn create_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    req: Request,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    let (payload, files) = parse_task_request(req).await?;
    let title = payload.title.trim().to_string();
    if title.is_empty() {
        return Err(AppError::BadRequest("title is required".to_string()));
    }
    let priority = validate_priority(&payload.priority)?;
    let dir = load_user_directory(&state.store).await?;
    let assignees = resolve_assignee_uuids(&dir, &payload)?;
    let first_assignee = assignees.first().copied();
    let status = if assignees.is_empty() {
        "open"
    } else {
        "assigned"
    };
    let saved_files = save_uploaded_task_files(&state.config.task_attachments_dir, files).await?;
    let non_file_atts: Vec<(String, String)> = payload
        .attachments
        .unwrap_or_default()
        .into_iter()
        .filter(|a| {
            matches!(a.kind.as_str(), "url" | "phone" | "text") && !a.value.trim().is_empty()
        })
        .map(|a| (a.kind, a.value.trim().to_string()))
        .collect();

    let now = Utc::now();
    let day = now
        .with_timezone(&hospital_offset())
        .format("%Y%m%d")
        .to_string();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let seq = {
                let entry = ops.manual_task_daily_sequences.entry(day).or_insert(0);
                *entry += 1;
                *entry
            };
            let id = ops.alloc_id();
            let rec = ManualTaskRecord {
                id,
                title: title.clone(),
                description: payload.description,
                status: status.to_string(),
                priority,
                assignee_user_id: first_assignee,
                created_by: Some(claims.sub),
                due_at: payload.due_at,
                daily_sequence: seq,
                started_at: None,
                ended_at: None,
                created_at: now,
                updated_at: now,
            };
            ops.manual_tasks.insert(id, rec.clone());
            for uid in &assignees {
                let aid = ops.alloc_id();
                ops.manual_task_assignees.insert(
                    (id, *uid),
                    ManualTaskAssigneeRecord {
                        id: aid,
                        task_id: id,
                        user_id: *uid,
                        completed_at: None,
                    },
                );
                let eid = ops.alloc_id();
                ops.task_assignment_events.push(TaskAssignmentEventRecord {
                    id: eid,
                    task_id: id,
                    user_id: *uid,
                    title: rec.title.clone(),
                    created_at: now,
                });
            }
            for (kind, value) in non_file_atts {
                let att_id = ops.alloc_id();
                ops.manual_task_attachments.insert(
                    att_id,
                    ManualTaskAttachmentRecord {
                        id: att_id,
                        task_id: id,
                        kind,
                        value,
                        file_name: String::new(),
                        disk_name: String::new(),
                        created_at: now,
                    },
                );
            }
            for (file_name, disk_name) in saved_files {
                let att_id = ops.alloc_id();
                ops.manual_task_attachments.insert(
                    att_id,
                    ManualTaskAttachmentRecord {
                        id: att_id,
                        task_id: id,
                        kind: "file".to_string(),
                        value: String::new(),
                        file_name,
                        disk_name,
                        created_at: now,
                    },
                );
            }
            rec
        }
        DataStore::Postgres(pool) => {
            let seq: i32 = sqlx::query_scalar(
                "INSERT INTO manual_task_daily_sequences (day, sequence) VALUES ($1, 1) ON CONFLICT (day) DO UPDATE SET sequence = manual_task_daily_sequences.sequence + 1 RETURNING sequence",
            )
            .bind(&day)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            let row = sqlx::query(
                r#"INSERT INTO manual_tasks (title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, created_at, updated_at)
                   VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$9)
                   RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at"#,
            )
            .bind(&title)
            .bind(&payload.description)
            .bind(status)
            .bind(&priority)
            .bind(first_assignee)
            .bind(claims.sub)
            .bind(payload.due_at)
            .bind(seq)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            let rec = row_to_task(row);
            for uid in &assignees {
                let _ = sqlx::query(
                    "INSERT INTO manual_task_assignees (task_id, user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",
                )
                .bind(rec.id)
                .bind(uid)
                .execute(pool)
                .await;
                let _ = sqlx::query(
                    "INSERT INTO task_assignment_events (task_id, user_id, title, created_at) VALUES ($1,$2,$3,$4)",
                )
                .bind(rec.id)
                .bind(uid)
                .bind(&rec.title)
                .bind(now)
                .execute(pool)
                .await;
            }
            for (kind, value) in non_file_atts {
                let _ = sqlx::query(
                    "INSERT INTO manual_task_attachments (task_id, kind, value, file_name, disk_name, created_at) VALUES ($1,$2,$3,'','',$4)",
                )
                .bind(rec.id)
                .bind(&kind)
                .bind(&value)
                .bind(now)
                .execute(pool)
                .await;
            }
            for (file_name, disk_name) in saved_files {
                let _ = sqlx::query(
                    "INSERT INTO manual_task_attachments (task_id, kind, value, file_name, disk_name, created_at) VALUES ($1,'file','',$2,$3,$4)",
                )
                .bind(rec.id)
                .bind(&file_name)
                .bind(&disk_name)
                .bind(now)
                .execute(pool)
                .await;
            }
            rec
        }
    };
    let mut val = serde_json::to_value(&rec).unwrap_or_default();
    if let Some(obj) = val.as_object_mut() {
        obj.insert(
            "task_number".to_string(),
            serde_json::Value::String(format_task_number(rec.daily_sequence, rec.created_at)),
        );
    }
    Ok(admin_ok(val, "task created"))
}

pub async fn edit_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    req: Request,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    let (payload, files) = parse_task_request(req).await?;
    let title = payload.title.trim().to_string();
    if title.is_empty() {
        return Err(AppError::BadRequest("title is required".to_string()));
    }
    let priority = validate_priority(&payload.priority)?;
    let saved_files = save_uploaded_task_files(&state.config.task_attachments_dir, files).await?;
    let now = Utc::now();

    let updated = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let t = ops
                .manual_tasks
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            t.title = title;
            t.description = payload.description;
            t.priority = priority;
            t.due_at = payload.due_at;
            t.updated_at = now;
            let cloned = t.clone();

            if let Some(atts) = payload.attachments {
                let keep_ids: HashSet<i64> = atts.iter().filter_map(|a| a.id).collect();
                let removed_disk: Vec<String> = ops
                    .manual_task_attachments
                    .values()
                    .filter(|a| a.task_id == id && !keep_ids.contains(&a.id))
                    .map(|a| a.disk_name.clone())
                    .filter(|d| !d.is_empty())
                    .collect();
                ops.manual_task_attachments
                    .retain(|_, a| a.task_id != id || keep_ids.contains(&a.id));
                for disk in removed_disk {
                    let _ =
                        tokio::fs::remove_file(state.config.task_attachments_dir.join(disk)).await;
                }
                for a in atts {
                    if a.id.is_none()
                        && matches!(a.kind.as_str(), "url" | "phone" | "text")
                        && !a.value.trim().is_empty()
                    {
                        let att_id = ops.alloc_id();
                        ops.manual_task_attachments.insert(
                            att_id,
                            ManualTaskAttachmentRecord {
                                id: att_id,
                                task_id: id,
                                kind: a.kind,
                                value: a.value.trim().to_string(),
                                file_name: String::new(),
                                disk_name: String::new(),
                                created_at: now,
                            },
                        );
                    }
                }
                for (file_name, disk_name) in saved_files {
                    let att_id = ops.alloc_id();
                    ops.manual_task_attachments.insert(
                        att_id,
                        ManualTaskAttachmentRecord {
                            id: att_id,
                            task_id: id,
                            kind: "file".to_string(),
                            value: String::new(),
                            file_name,
                            disk_name,
                            created_at: now,
                        },
                    );
                }
            }
            cloned
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "UPDATE manual_tasks SET title=$1, description=$2, priority=$3, due_at=$4, updated_at=NOW() WHERE id=$5 RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at",
            )
            .bind(&title)
            .bind(&payload.description)
            .bind(&priority)
            .bind(payload.due_at)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            let rec = row_to_task(row);

            if let Some(atts) = payload.attachments {
                let keep_ids: Vec<i64> = atts.iter().filter_map(|a| a.id).collect();
                let removed: Vec<(i64, String)> = sqlx::query_as(
                    "SELECT id, disk_name FROM manual_task_attachments WHERE task_id = $1 AND NOT (id = ANY($2))",
                )
                .bind(id)
                .bind(&keep_ids)
                .fetch_all(pool)
                .await
                .unwrap_or_default();
                for (att_id, disk_name) in removed {
                    let _ = sqlx::query("DELETE FROM manual_task_attachments WHERE id = $1")
                        .bind(att_id)
                        .execute(pool)
                        .await;
                    if !disk_name.is_empty() {
                        let _ = tokio::fs::remove_file(
                            state.config.task_attachments_dir.join(disk_name),
                        )
                        .await;
                    }
                }
                for a in atts {
                    if a.id.is_none()
                        && matches!(a.kind.as_str(), "url" | "phone" | "text")
                        && !a.value.trim().is_empty()
                    {
                        let _ = sqlx::query(
                            "INSERT INTO manual_task_attachments (task_id, kind, value, file_name, disk_name, created_at) VALUES ($1,$2,$3,'','',$4)",
                        )
                        .bind(id)
                        .bind(&a.kind)
                        .bind(a.value.trim())
                        .bind(now)
                        .execute(pool)
                        .await;
                    }
                }
                for (file_name, disk_name) in saved_files {
                    let _ = sqlx::query(
                        "INSERT INTO manual_task_attachments (task_id, kind, value, file_name, disk_name, created_at) VALUES ($1,'file','',$2,$3,$4)",
                    )
                    .bind(id)
                    .bind(&file_name)
                    .bind(&disk_name)
                    .bind(now)
                    .execute(pool)
                    .await;
                }
            }
            rec
        }
    };
    Ok(admin_ok(updated, "task updated"))
}

#[derive(Debug, Default, Deserialize)]
pub struct AssignTaskBody {
    pub assignee_user_id: Option<Uuid>,
    pub assignee_id: Option<UserRef>,
    pub assignee_ids: Option<Vec<UserRef>>,
}

pub async fn assign_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<AssignTaskBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    let dir = load_user_directory(&state.store).await?;
    let payload = TaskPayload {
        assignee_user_id: req.assignee_user_id,
        assignee_id: req.assignee_id,
        assignee_ids: req.assignee_ids,
        ..Default::default()
    };
    let new_uuids = resolve_assignee_uuids(&dir, &payload)?;
    let first_uuid = new_uuids.first().copied();
    let now = Utc::now();

    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let (title, status) = {
                let t = ops
                    .manual_tasks
                    .get(&id)
                    .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
                (t.title.clone(), t.status.clone())
            };
            if status == "in_progress" && new_uuids.is_empty() {
                return Err(AppError::BadRequest(
                    "Công việc đang xử lý cần có ít nhất 1 người phụ trách".to_string(),
                ));
            }
            let existing: HashSet<Uuid> = ops
                .manual_task_assignees
                .keys()
                .filter(|(tid, _)| *tid == id)
                .map(|(_, uid)| *uid)
                .collect();
            let new_set: HashSet<Uuid> = new_uuids.iter().copied().collect();
            ops.manual_task_assignees
                .retain(|(tid, uid), _| *tid != id || new_set.contains(uid));
            for uid in &new_uuids {
                if !existing.contains(uid) {
                    let aid = ops.alloc_id();
                    ops.manual_task_assignees.insert(
                        (id, *uid),
                        ManualTaskAssigneeRecord {
                            id: aid,
                            task_id: id,
                            user_id: *uid,
                            completed_at: None,
                        },
                    );
                    let eid = ops.alloc_id();
                    ops.task_assignment_events.push(TaskAssignmentEventRecord {
                        id: eid,
                        task_id: id,
                        user_id: *uid,
                        title: title.clone(),
                        created_at: now,
                    });
                }
            }
            if let Some(t) = ops.manual_tasks.get_mut(&id) {
                t.assignee_user_id = first_uuid;
                if status != "in_progress" && !is_closed_status(&status) {
                    t.status = if new_uuids.is_empty() {
                        "open".to_string()
                    } else {
                        "assigned".to_string()
                    };
                }
                t.updated_at = now;
            }
        }
        DataStore::Postgres(pool) => {
            let cur: Option<(String, String)> =
                sqlx::query_as("SELECT title, status FROM manual_tasks WHERE id = $1")
                    .bind(id)
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
            let (title, status) =
                cur.ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            if status == "in_progress" && new_uuids.is_empty() {
                return Err(AppError::BadRequest(
                    "Công việc đang xử lý cần có ít nhất 1 người phụ trách".to_string(),
                ));
            }
            let existing: Vec<Uuid> =
                sqlx::query_scalar("SELECT user_id FROM manual_task_assignees WHERE task_id = $1")
                    .bind(id)
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
            let existing_set: HashSet<Uuid> = existing.into_iter().collect();
            let new_set: HashSet<Uuid> = new_uuids.iter().copied().collect();
            for old_uid in &existing_set {
                if !new_set.contains(old_uid) {
                    let _ = sqlx::query(
                        "DELETE FROM manual_task_assignees WHERE task_id = $1 AND user_id = $2",
                    )
                    .bind(id)
                    .bind(old_uid)
                    .execute(pool)
                    .await;
                }
            }
            for uid in &new_uuids {
                if !existing_set.contains(uid) {
                    let _ = sqlx::query(
                        "INSERT INTO manual_task_assignees (task_id, user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",
                    )
                    .bind(id)
                    .bind(uid)
                    .execute(pool)
                    .await;
                    let _ = sqlx::query(
                        "INSERT INTO task_assignment_events (task_id, user_id, title, created_at) VALUES ($1,$2,$3,$4)",
                    )
                    .bind(id)
                    .bind(uid)
                    .bind(&title)
                    .bind(now)
                    .execute(pool)
                    .await;
                }
            }
            let next_status = if status != "in_progress" && !is_closed_status(&status) {
                if new_uuids.is_empty() {
                    "open"
                } else {
                    "assigned"
                }
            } else {
                status.as_str()
            };
            sqlx::query(
                "UPDATE manual_tasks SET assignee_user_id=$1, status=$2, updated_at=$3 WHERE id=$4",
            )
            .bind(first_uuid)
            .bind(next_status)
            .bind(now)
            .bind(id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "id": id, "assignee_user_id": first_uuid, "assignee_uuids": new_uuids }),
        "assigned",
    ))
}

pub async fn claim_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    transition_task(&state, claims.sub, id, "assigned", true).await
}

pub async fn start_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    transition_task(&state, claims.sub, id, "in_progress", false).await
}

pub async fn complete_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksWork, Permission::TasksManage],
    )
    .await?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if !ops.manual_tasks.contains_key(&id) {
                return Err(AppError::NotFound("task not found".to_string()));
            }
            let assignee_keys: Vec<(i64, Uuid)> = ops
                .manual_task_assignees
                .keys()
                .filter(|(tid, _)| *tid == id)
                .copied()
                .collect();
            let all_done = if assignee_keys.len() > 1 {
                if let Some(mine) = ops.manual_task_assignees.get_mut(&(id, claims.sub)) {
                    mine.completed_at = Some(now);
                }
                assignee_keys.iter().all(|k| {
                    ops.manual_task_assignees
                        .get(k)
                        .is_some_and(|a| a.completed_at.is_some())
                })
            } else {
                for k in assignee_keys {
                    if let Some(a) = ops.manual_task_assignees.get_mut(&k) {
                        a.completed_at = Some(now);
                    }
                }
                true
            };
            let t = ops
                .manual_tasks
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            if all_done {
                t.status = "resolved".to_string();
                t.ended_at = Some(now);
            } else {
                t.status = "in_progress".to_string();
            }
            t.updated_at = now;
            Ok(admin_ok(t.clone(), "ok"))
        }
        DataStore::Postgres(pool) => {
            let assignee_count: i64 =
                sqlx::query_scalar("SELECT COUNT(*) FROM manual_task_assignees WHERE task_id = $1")
                    .bind(id)
                    .fetch_one(pool)
                    .await
                    .unwrap_or(0);
            let all_done = if assignee_count > 1 {
                let _ = sqlx::query(
                    "UPDATE manual_task_assignees SET completed_at = COALESCE(completed_at, $1) WHERE task_id = $2 AND user_id = $3",
                )
                .bind(now)
                .bind(id)
                .bind(claims.sub)
                .execute(pool)
                .await;
                let remaining: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM manual_task_assignees WHERE task_id = $1 AND completed_at IS NULL",
                )
                .bind(id)
                .fetch_one(pool)
                .await
                .unwrap_or(0);
                remaining == 0
            } else {
                let _ = sqlx::query(
                    "UPDATE manual_task_assignees SET completed_at = COALESCE(completed_at, $1) WHERE task_id = $2",
                )
                .bind(now)
                .bind(id)
                .execute(pool)
                .await;
                true
            };
            let next_status = if all_done { "resolved" } else { "in_progress" };
            let row = sqlx::query(
                r#"UPDATE manual_tasks
                   SET status = $1,
                       ended_at = CASE WHEN $1 = 'resolved' THEN $2 ELSE ended_at END,
                       updated_at = $2
                   WHERE id = $3
                   RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at"#,
            )
            .bind(next_status)
            .bind(now)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            Ok(admin_ok(row_to_task(row), "ok"))
        }
    }
}

async fn transition_task(
    state: &AppState,
    actor_id: Uuid,
    id: i64,
    next_status: &str,
    set_assignee: bool,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        state,
        actor_id,
        &[Permission::TasksWork, Permission::TasksManage],
    )
    .await?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if set_assignee && !ops.manual_task_assignees.contains_key(&(id, actor_id)) {
                let aid = ops.alloc_id();
                ops.manual_task_assignees.insert(
                    (id, actor_id),
                    ManualTaskAssigneeRecord {
                        id: aid,
                        task_id: id,
                        user_id: actor_id,
                        completed_at: None,
                    },
                );
            }
            let t = ops
                .manual_tasks
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            t.status = next_status.to_string();
            if set_assignee {
                t.assignee_user_id = Some(actor_id);
            }
            if next_status == "in_progress" && t.started_at.is_none() {
                t.started_at = Some(now);
            }
            t.updated_at = now;
            Ok(admin_ok(t.clone(), "ok"))
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                r#"UPDATE manual_tasks
                   SET status = $1,
                       assignee_user_id = CASE WHEN $2 THEN $3 ELSE assignee_user_id END,
                       started_at = CASE WHEN $1 = 'in_progress' THEN COALESCE(started_at, $4) ELSE started_at END,
                       updated_at = $4
                   WHERE id = $5
                   RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at"#,
            )
            .bind(next_status)
            .bind(set_assignee)
            .bind(actor_id)
            .bind(now)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            if set_assignee {
                let _ = sqlx::query(
                    "INSERT INTO manual_task_assignees (task_id, user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",
                )
                .bind(id)
                .bind(actor_id)
                .execute(pool)
                .await;
            }
            Ok(admin_ok(row_to_task(row), "ok"))
        }
    }
}

pub async fn list_task_attachments(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksWork, Permission::TasksManage],
    )
    .await?;
    let list = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.manual_task_attachments
                .values()
                .filter(|a| a.task_id == id)
                .cloned()
                .collect::<Vec<_>>()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, task_id, kind, value, file_name, disk_name, created_at FROM manual_task_attachments WHERE task_id = $1 ORDER BY id ASC",
            )
            .bind(id)
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| ManualTaskAttachmentRecord {
                    id: r.get("id"),
                    task_id: r.get("task_id"),
                    kind: r.get("kind"),
                    value: r.get("value"),
                    file_name: r.get("file_name"),
                    disk_name: r.get("disk_name"),
                    created_at: r.get("created_at"),
                })
                .collect()
        }
    };
    Ok(admin_ok(list, "ok"))
}

pub async fn download_task_attachment(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path((task_id, att_id)): Path<(i64, i64)>,
) -> Result<Response, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksWork, Permission::TasksManage],
    )
    .await?;
    let (file_name, disk_name) = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let att = ops
                .manual_task_attachments
                .get(&att_id)
                .filter(|a| a.task_id == task_id)
                .ok_or_else(|| AppError::NotFound("attachment not found".to_string()))?;
            (att.file_name.clone(), att.disk_name.clone())
        }
        DataStore::Postgres(pool) => {
            sqlx::query_as::<_, (String, String)>(
                "SELECT file_name, disk_name FROM manual_task_attachments WHERE id = $1 AND task_id = $2",
            )
            .bind(att_id)
            .bind(task_id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("attachment not found".to_string()))?
        }
    };
    let safe_path = resolve_confined_path(&state.config.task_attachments_dir, &disk_name)?;
    let bytes = tokio::fs::read(&safe_path)
        .await
        .map_err(|_| AppError::NotFound("attachment missing on disk".to_string()))?;
    Ok((
        StatusCode::OK,
        [
            (header::CONTENT_TYPE, "application/octet-stream".to_string()),
            (
                header::CONTENT_DISPOSITION,
                format!("attachment; filename=\"{file_name}\""),
            ),
        ],
        Body::from(bytes),
    )
        .into_response())
}

pub async fn assignment_feed(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksWork, Permission::TasksManage],
    )
    .await?;
    let events = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.task_assignment_events
                .iter()
                .filter(|e| e.user_id == claims.sub)
                .rev()
                .take(50)
                .cloned()
                .collect::<Vec<_>>()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, task_id, user_id, title, created_at FROM task_assignment_events WHERE user_id = $1 ORDER BY id DESC LIMIT 50",
            )
            .bind(claims.sub)
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| TaskAssignmentEventRecord {
                    id: r.get("id"),
                    task_id: r.get("task_id"),
                    user_id: r.get("user_id"),
                    title: r.get("title"),
                    created_at: r.get("created_at"),
                })
                .collect()
        }
    };
    Ok(admin_ok(events, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct StartDocAnalysisBody {
    pub file_name: String,
    pub pdf_base64: String,
    pub ollama_url: Option<String>,
}

async fn update_analysis_record(
    store: &DataStore,
    id: Uuid,
    status: &str,
    stage: &str,
    result_json: Option<serde_json::Value>,
    error_message: Option<&str>,
) {
    let now = Utc::now();
    match store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if let Some(rec) = ops.task_document_analyses.get_mut(&id) {
                rec.status = status.to_string();
                rec.stage = stage.to_string();
                if let Some(r) = result_json {
                    rec.result_json = r;
                }
                if let Some(e) = error_message {
                    rec.error_message = e.to_string();
                }
                rec.updated_at = now;
            }
        }
        DataStore::Postgres(pool) => {
            let _ = sqlx::query(
                r#"UPDATE task_document_analyses
                   SET status = $1,
                       stage = $2,
                       result_json = COALESCE($3, result_json),
                       error_message = COALESCE($4, error_message),
                       updated_at = $5
                   WHERE id = $6"#,
            )
            .bind(status)
            .bind(stage)
            .bind(result_json)
            .bind(error_message)
            .bind(now)
            .bind(id)
            .execute(pool)
            .await;
        }
    }
}

fn extract_subject_from_text(text: &str) -> String {
    for line in text.lines() {
        let trimmed = line.trim();
        let low = trimmed.to_ascii_lowercase();
        if (low.starts_with("v/v") || low.starts_with("về việc") || low.starts_with("trích yếu"))
            && trimmed.len() > 6
        {
            return trimmed.chars().take(180).collect();
        }
    }
    text.lines()
        .map(str::trim)
        .find(|l| l.len() >= 10)
        .unwrap_or("")
        .chars()
        .take(180)
        .collect()
}

fn run_pdf_tool(tool: &str, args: &[&str]) -> Option<String> {
    let out = std::process::Command::new(tool).args(args).output().ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    Some(text)
}

async fn call_lan_ollama_extract(
    ollama_url: &str,
    model: &str,
    page_text: &str,
) -> Option<serde_json::Value> {
    let validated = validate_lan_ollama_url(ollama_url).ok()?;
    let endpoint = format!("{}/api/generate", validated.as_str().trim_end_matches('/'));
    let snippet: String = page_text.chars().take(4000).collect();
    let prompt = format!(
        "Hãy đọc văn bản hành chính bệnh viện dưới đây và trả về ĐÚNG 1 JSON object có các khóa: \"title\" (tiêu đề ngắn gọn), \"description\" (tóm tắt nội dung công việc). Không giải thích thêm.\n\nVăn bản:\n{snippet}"
    );
    let client = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(std::time::Duration::from_secs(60))
        .build()
        .ok()?;
    let resp = client
        .post(&endpoint)
        .json(&serde_json::json!({
            "model": model,
            "prompt": prompt,
            "format": "json",
            "stream": false,
        }))
        .send()
        .await
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let body: serde_json::Value = resp.json().await.ok()?;
    let raw_reply = body.get("response").and_then(|v| v.as_str())?;
    serde_json::from_str::<serde_json::Value>(raw_reply.trim()).ok()
}

async fn run_document_analysis_pipeline(
    store: DataStore,
    id: Uuid,
    pdf_bytes: Vec<u8>,
    ollama_url: Option<String>,
) {
    update_analysis_record(&store, id, "running", "reading", None, None).await;

    let tmp_dir = std::env::temp_dir().join(format!("bvdkkh_taskpdf_{id}"));
    if tokio::fs::create_dir_all(&tmp_dir).await.is_err() {
        update_analysis_record(
            &store,
            id,
            "failed",
            "failed",
            None,
            Some("Không thể tạo thư mục tạm để đọc PDF."),
        )
        .await;
        return;
    }
    let pdf_path = tmp_dir.join("document.pdf");
    if tokio::fs::write(&pdf_path, &pdf_bytes).await.is_err() {
        let _ = tokio::fs::remove_dir_all(&tmp_dir).await;
        update_analysis_record(
            &store,
            id,
            "failed",
            "failed",
            None,
            Some("Không thể ghi tệp PDF tạm."),
        )
        .await;
        return;
    }

    let pdf_path_str = pdf_path.to_string_lossy().to_string();
    let pdf_path_clone = pdf_path_str.clone();
    let extracted_text = tokio::task::spawn_blocking(move || {
        if let Some(info) = run_pdf_tool("pdfinfo", &["-f", "1", "-l", "1", &pdf_path_clone])
            && info.lines().any(|l| {
                l.starts_with("Encrypted:")
                    && l.trim_start_matches("Encrypted:").trim().starts_with("yes")
            })
        {
            return Err("PDF có mật khẩu hoặc mã hóa. Vui lòng nhập thủ công.");
        }
        Ok(run_pdf_tool(
            "pdftotext",
            &[
                "-f",
                "1",
                "-l",
                "1",
                "-enc",
                "UTF-8",
                "-layout",
                &pdf_path_clone,
                "-",
            ],
        )
        .unwrap_or_default())
    })
    .await
    .unwrap_or(Ok(String::new()));

    let _ = tokio::fs::remove_dir_all(&tmp_dir).await;

    let text = match extracted_text {
        Ok(t) => t,
        Err(msg) => {
            update_analysis_record(&store, id, "failed", "failed", None, Some(msg)).await;
            return;
        }
    };

    if text.trim().is_empty() {
        update_analysis_record(
            &store,
            id,
            "failed",
            "failed",
            None,
            Some("Không đọc được nội dung chữ từ trang đầu PDF (cần pdftotext/SenOCR trên máy chủ). Vui lòng nhập thủ công."),
        )
        .await;
        return;
    }

    update_analysis_record(&store, id, "running", "extracting", None, None).await;
    let model = std::env::var("OLLAMA_MODEL").unwrap_or_else(|_| "gemma4:e2b-it-qat".to_string());
    let llm_res = if let Some(ref url) = ollama_url {
        call_lan_ollama_extract(url, &model, &text).await
    } else {
        None
    };

    let fallback_title = extract_subject_from_text(&text);
    let fallback_desc: String = text.trim().chars().take(600).collect();
    let title = llm_res
        .as_ref()
        .and_then(|v| v.get("title"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&fallback_title)
        .to_string();
    let description = llm_res
        .as_ref()
        .and_then(|v| v.get("description"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&fallback_desc)
        .to_string();

    let result = serde_json::json!({
        "title": title,
        "description": description,
        "evidence": [{ "page": 1, "text": fallback_desc }],
        "deadline_candidates": [],
        "warnings": if llm_res.is_none() { vec!["Trích xuất cục bộ từ văn bản PDF (Ollama LAN không khả dụng)."] } else { vec![] },
    });

    update_analysis_record(&store, id, "succeeded", "completed", Some(result), Some("")).await;
}

fn format_doc_analysis_response(rec: &TaskDocumentAnalysisRecord) -> serde_json::Value {
    serde_json::json!({
        "id": rec.id,
        "requester_user_id": rec.requester_user_id,
        "file_name": rec.file_name,
        "status": rec.status,
        "stage": rec.stage,
        "result": rec.result_json,
        "result_json": rec.result_json,
        "error": rec.error_message,
        "error_message": rec.error_message,
        "created_at": rec.created_at,
        "updated_at": rec.updated_at,
    })
}

pub async fn start_document_analysis(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    raw_req: Request,
) -> Result<Response, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;

    let ctype = raw_req
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_ascii_lowercase();

    let (file_name, pdf_bytes, ollama_override, is_multipart) =
        if ctype.starts_with("multipart/form-data") {
            let mut mp = Multipart::from_request(raw_req, &())
                .await
                .map_err(|e| AppError::BadRequest(format!("invalid multipart body: {e}")))?;
            let mut fname = "document.pdf".to_string();
            let mut bytes = Vec::new();
            let mut ollama = None;
            while let Some(field) = mp
                .next_field()
                .await
                .map_err(|e| AppError::BadRequest(format!("multipart field error: {e}")))?
            {
                match field.name().unwrap_or("") {
                    "file" => {
                        if let Some(raw_fn) = field.file_name() {
                            fname = validate_safe_filename(raw_fn)?;
                        }
                        let data = field.bytes().await.map_err(|e| {
                            AppError::BadRequest(format!("failed reading PDF: {e}"))
                        })?;
                        bytes = data.to_vec();
                    }
                    "ollama_url" => {
                        let t = field.text().await.unwrap_or_default();
                        if !t.trim().is_empty() {
                            ollama = Some(t.trim().to_string());
                        }
                    }
                    _ => {}
                }
            }
            (fname, bytes, ollama, true)
        } else {
            let body_bytes = axum::body::to_bytes(raw_req.into_body(), 15 * 1024 * 1024)
                .await
                .map_err(|e| AppError::BadRequest(format!("failed reading body: {e}")))?;
            let req: StartDocAnalysisBody = serde_json::from_slice(&body_bytes)
                .map_err(|e| AppError::BadRequest(format!("invalid JSON body: {e}")))?;
            let fname = validate_safe_filename(&req.file_name)?;
            let bytes = STANDARD
                .decode(req.pdf_base64.trim())
                .map_err(|_| AppError::BadRequest("invalid pdf_base64".to_string()))?;
            (fname, bytes, req.ollama_url, false)
        };

    let effective_ollama = ollama_override
        .or_else(|| state.config.ollama_url.clone())
        .filter(|s| !s.trim().is_empty());
    if let Some(ref url) = effective_ollama {
        validate_lan_ollama_url(url)?;
    }
    if pdf_bytes.is_empty() || pdf_bytes.len() > MAX_PDF_BYTES || !pdf_bytes.starts_with(b"%PDF-") {
        return Err(AppError::BadRequest(
            "file must be a valid PDF (<= 10 MiB, %PDF- magic header)".to_string(),
        ));
    }

    let id = Uuid::now_v7();
    let now = Utc::now();
    let rec = TaskDocumentAnalysisRecord {
        id,
        requester_user_id: Some(claims.sub),
        file_name,
        status: "running".to_string(),
        stage: "reading".to_string(),
        result_json: serde_json::json!({ "size_bytes": pdf_bytes.len() }),
        error_message: String::new(),
        created_at: now,
        updated_at: now,
    };
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.task_document_analyses.insert(id, rec.clone());
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "INSERT INTO task_document_analyses (id, requester_user_id, file_name, status, stage, result_json, error_message, created_at, updated_at) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$8)",
            )
            .bind(rec.id)
            .bind(rec.requester_user_id)
            .bind(&rec.file_name)
            .bind(&rec.status)
            .bind(&rec.stage)
            .bind(&rec.result_json)
            .bind(&rec.error_message)
            .bind(now)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }

    let store_bg = state.store.clone();
    tokio::spawn(async move {
        run_document_analysis_pipeline(store_bg, id, pdf_bytes, effective_ollama).await;
    });

    let http_status = if is_multipart {
        StatusCode::ACCEPTED
    } else {
        StatusCode::OK
    };
    let envelope_code = http_status.as_u16();
    Ok((
        http_status,
        Json(serde_json::json!({
            "code": envelope_code,
            "data": format_doc_analysis_response(&rec),
            "message": "document analysis started",
        })),
    )
        .into_response())
}

pub async fn get_document_analysis(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<Uuid>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.task_document_analyses
                .get(&id)
                .cloned()
                .ok_or_else(|| AppError::NotFound("analysis not found".to_string()))?
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT id, requester_user_id, file_name, status, stage, result_json, error_message, created_at, updated_at FROM task_document_analyses WHERE id = $1",
            )
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("analysis not found".to_string()))?;
            TaskDocumentAnalysisRecord {
                id: row.get("id"),
                requester_user_id: row.get("requester_user_id"),
                file_name: row.get("file_name"),
                status: row.get("status"),
                stage: row.get("stage"),
                result_json: row.get("result_json"),
                error_message: row.get("error_message"),
                created_at: row.get("created_at"),
                updated_at: row.get("updated_at"),
            }
        }
    };
    Ok(admin_ok(format_doc_analysis_response(&rec), "ok"))
}

pub async fn cancel_document_analysis(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<Uuid>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.task_document_analyses.remove(&id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM task_document_analyses WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "cancelled"))
}
