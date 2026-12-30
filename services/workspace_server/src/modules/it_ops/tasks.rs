//! Manual IT Tasks, attachments (path-traversal safe), assignment feed, and
//! LAN-only PDF Document Analysis (`taskpdf` — SenOCR + LAN Ollama with SSRF guard).

use super::{
    admin_ok, require_any_perm, require_perm, resolve_confined_path, validate_safe_filename,
};
use crate::error::AppError;
use crate::security::RequireAuth;
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{
    ManualTaskAssigneeRecord, ManualTaskAttachmentRecord, ManualTaskRecord,
    TaskAssignmentEventRecord, TaskDocumentAnalysisRecord,
};
use axum::{
    Json,
    body::Body,
    extract::{Path, State},
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use shared_protocol::auth::Permission;
use sqlx::Row;
use std::net::IpAddr;
use uuid::Uuid;

const MAX_PDF_BYTES: usize = 10 * 1024 * 1024;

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

pub async fn list_tasks(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;
    let list = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<ManualTaskRecord> = ops.manual_tasks.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            items
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at FROM manual_tasks ORDER BY id DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter().map(row_to_task).collect()
        }
    };
    Ok(admin_ok(
        serde_json::json!({ "list": list, "total": list.len() }),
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
    Ok(admin_ok(serde_json::json!({ "staff": [] }), "ok"))
}

#[derive(Debug, Deserialize)]
pub struct CreateTaskBody {
    pub title: String,
    #[serde(default)]
    pub description: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    pub assignee_user_id: Option<Uuid>,
    pub due_at: Option<DateTime<Utc>>,
}

fn default_priority() -> String {
    "normal".to_string()
}

pub async fn create_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<CreateTaskBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    if req.title.trim().is_empty() {
        return Err(AppError::BadRequest("title is required".to_string()));
    }
    let now = Utc::now();
    let day = now.format("%Y%m%d").to_string();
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
                title: req.title.trim().to_string(),
                description: req.description,
                status: "open".to_string(),
                priority: req.priority,
                assignee_user_id: req.assignee_user_id,
                created_by: Some(claims.sub),
                due_at: req.due_at,
                daily_sequence: seq,
                started_at: None,
                ended_at: None,
                created_at: now,
                updated_at: now,
            };
            ops.manual_tasks.insert(id, rec.clone());
            if let Some(uid) = req.assignee_user_id {
                let aid = ops.alloc_id();
                ops.manual_task_assignees.insert(
                    (id, uid),
                    ManualTaskAssigneeRecord {
                        id: aid,
                        task_id: id,
                        user_id: uid,
                        completed_at: None,
                    },
                );
                let eid = ops.alloc_id();
                ops.task_assignment_events.push(TaskAssignmentEventRecord {
                    id: eid,
                    task_id: id,
                    user_id: uid,
                    title: rec.title.clone(),
                    created_at: now,
                });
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
                   VALUES ($1,$2,'open',$3,$4,$5,$6,$7,$8,$8)
                   RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at"#,
            )
            .bind(req.title.trim())
            .bind(&req.description)
            .bind(&req.priority)
            .bind(req.assignee_user_id)
            .bind(claims.sub)
            .bind(req.due_at)
            .bind(seq)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            let rec = row_to_task(row);
            if let Some(uid) = req.assignee_user_id {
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
            rec
        }
    };
    Ok(admin_ok(rec, "task created"))
}

pub async fn edit_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<CreateTaskBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let t = ops
                .manual_tasks
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            t.title = req.title.trim().to_string();
            t.description = req.description;
            t.priority = req.priority;
            t.due_at = req.due_at;
            t.updated_at = Utc::now();
            Ok(admin_ok(t.clone(), "task updated"))
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "UPDATE manual_tasks SET title=$1, description=$2, priority=$3, due_at=$4, updated_at=NOW() WHERE id=$5 RETURNING id, title, description, status, priority, assignee_user_id, created_by, due_at, daily_sequence, started_at, ended_at, created_at, updated_at",
            )
            .bind(req.title.trim())
            .bind(&req.description)
            .bind(&req.priority)
            .bind(req.due_at)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            Ok(admin_ok(row_to_task(row), "task updated"))
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct AssignTaskBody {
    pub assignee_user_id: Uuid,
}

pub async fn assign_task(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<AssignTaskBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::TasksManage).await?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let title = {
                let t = ops
                    .manual_tasks
                    .get_mut(&id)
                    .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
                t.assignee_user_id = Some(req.assignee_user_id);
                t.updated_at = now;
                t.title.clone()
            };
            let aid = ops.alloc_id();
            ops.manual_task_assignees.insert(
                (id, req.assignee_user_id),
                ManualTaskAssigneeRecord {
                    id: aid,
                    task_id: id,
                    user_id: req.assignee_user_id,
                    completed_at: None,
                },
            );
            let eid = ops.alloc_id();
            ops.task_assignment_events.push(TaskAssignmentEventRecord {
                id: eid,
                task_id: id,
                user_id: req.assignee_user_id,
                title,
                created_at: now,
            });
        }
        DataStore::Postgres(pool) => {
            let title: String = sqlx::query_scalar(
                "UPDATE manual_tasks SET assignee_user_id=$1, updated_at=$2 WHERE id=$3 RETURNING title",
            )
            .bind(req.assignee_user_id)
            .bind(now)
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("task not found".to_string()))?;
            let _ = sqlx::query(
                "INSERT INTO manual_task_assignees (task_id, user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",
            )
            .bind(id)
            .bind(req.assignee_user_id)
            .execute(pool)
            .await;
            let _ = sqlx::query(
                "INSERT INTO task_assignment_events (task_id, user_id, title, created_at) VALUES ($1,$2,$3,$4)",
            )
            .bind(id)
            .bind(req.assignee_user_id)
            .bind(&title)
            .bind(now)
            .execute(pool)
            .await;
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "id": id, "assignee_user_id": req.assignee_user_id }),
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
    transition_task(&state, claims.sub, id, "completed", false).await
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
            if next_status == "completed" {
                t.ended_at = Some(now);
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
                       ended_at = CASE WHEN $1 = 'completed' THEN $4 ELSE ended_at END,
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

pub async fn start_document_analysis(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<StartDocAnalysisBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_any_perm(
        &state,
        claims.sub,
        &[Permission::TasksManage, Permission::TasksWork],
    )
    .await?;
    let file_name = validate_safe_filename(&req.file_name)?;
    if let Some(url) = req.ollama_url.as_ref().or(state.config.ollama_url.as_ref()) {
        validate_lan_ollama_url(url)?;
    }
    let pdf_bytes = STANDARD
        .decode(req.pdf_base64.trim())
        .map_err(|_| AppError::BadRequest("invalid pdf_base64".to_string()))?;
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
        status: "queued".to_string(),
        stage: "validated_pdf".to_string(),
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
    Ok(admin_ok(rec, "document analysis queued"))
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
    Ok(admin_ok(rec, "ok"))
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
