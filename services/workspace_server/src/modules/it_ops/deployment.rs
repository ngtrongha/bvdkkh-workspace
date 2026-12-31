//! Software Deployment (packages, jobs, results, logs), live Agent WebSocket push, and Wake-on-LAN.

use super::{
    admin_ok, require_machine_for_device, require_machine_or_admin_package_download,
    require_machine_token, require_perm, resolve_confined_path, validate_safe_device_code,
    validate_safe_filename,
};
use crate::error::AppError;
use crate::modules::audit::record_audit_event_ex;
use crate::security::RequireAuth;
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{
    AgentHeartbeatRecord, DeploymentJobRecord, DeploymentLogRecord, DeploymentPackageRecord,
    DeploymentResultRecord, DeploymentTargetRecord, WolLogRecord,
};
use axum::{
    Json,
    body::Body,
    extract::{
        FromRequest, Multipart, Path, Query, Request, State, WebSocketUpgrade,
        ws::{Message, WebSocket},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
};
use chrono::Utc;
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use shared_protocol::auth::{AuditCategory, AuditOutcome, AuditSeverity, Permission};
use sqlx::Row;
use std::collections::HashMap;
use tokio::sync::mpsc;
use uuid::Uuid;

const MAX_PACKAGE_BYTES: usize = 128 * 1024 * 1024;

fn sha256_bytes_hex(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    hex::encode(hasher.finalize())
}

fn validate_sha256(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim().to_ascii_lowercase();
    if trimmed.len() != 64 || !trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(AppError::BadRequest(
            "sha256 must be exactly 64 hex characters".to_string(),
        ));
    }
    Ok(trimmed)
}

#[derive(Debug, Deserialize)]
pub struct AgentWsQuery {
    pub device_id: String,
    pub token: Option<String>,
}

pub async fn agent_ws(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<AgentWsQuery>,
) -> Result<impl IntoResponse, AppError> {
    let device_code = validate_safe_device_code(&query.device_id)?;
    require_machine_for_device(&state, &headers, query.token.as_deref(), &device_code)?;
    Ok(ws.on_upgrade(move |socket| handle_agent_ws(socket, state, device_code)))
}

async fn handle_agent_ws(socket: WebSocket, state: AppState, device_code: String) {
    let (mut sink, mut stream) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();
    state.agent_hub.register_agent(device_code.clone(), tx);

    if let DataStore::Memory(mem) = &state.store {
        mem.update_device_telemetry(
            &device_code,
            None,
            None,
            None,
            None,
            None,
            None,
            None,
            None,
            None,
        )
        .await;
    } else if let DataStore::Postgres(pool) = &state.store {
        let _ = sqlx::query(
            "UPDATE devices SET is_online = TRUE, last_seen_at = NOW(), updated_at = NOW() WHERE device_code = $1",
        )
        .bind(&device_code)
        .execute(pool)
        .await;
    }

    let writer = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if sink.send(Message::Text(msg.into())).await.is_err() {
                break;
            }
        }
    });

    while let Some(Ok(msg)) = stream.next().await {
        if matches!(msg, Message::Close(_)) {
            break;
        }
    }

    state.agent_hub.unregister_agent(&device_code);
    writer.abort();
}

#[derive(Debug, Deserialize)]
pub struct HeartbeatBody {
    pub device_id: String,
    #[serde(default)]
    pub agent_version: String,
    #[serde(default)]
    pub os: String,
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub ip_address: String,
}

pub async fn agent_heartbeat(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<HeartbeatBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&req.device_id)?;
    require_machine_for_device(&state, &headers, None, &code)?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.agent_heartbeats.insert(
                code.clone(),
                AgentHeartbeatRecord {
                    device_code: code.clone(),
                    agent_version: req.agent_version.clone(),
                    last_seen_at: now,
                    os: req.os.clone(),
                    hostname: req.hostname.clone(),
                    ip_address: req.ip_address.clone(),
                },
            );
            drop(ops);
            mem.update_device_telemetry(
                &code,
                (!req.hostname.is_empty()).then_some(req.hostname.as_str()),
                (!req.os.is_empty()).then_some(req.os.as_str()),
                None,
                None,
                None,
                (!req.agent_version.is_empty()).then_some(req.agent_version.as_str()),
                (!req.ip_address.is_empty()).then_some(req.ip_address.as_str()),
                None,
                None,
            )
            .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO agent_heartbeats (device_code, agent_version, last_seen_at, os, hostname, ip_address)
                   VALUES ($1, $2, $3, $4, $5, $6)
                   ON CONFLICT (device_code) DO UPDATE SET
                       agent_version = EXCLUDED.agent_version,
                       last_seen_at = EXCLUDED.last_seen_at,
                       os = EXCLUDED.os,
                       hostname = EXCLUDED.hostname,
                       ip_address = EXCLUDED.ip_address"#,
            )
            .bind(&code)
            .bind(&req.agent_version)
            .bind(now)
            .bind(&req.os)
            .bind(&req.hostname)
            .bind(&req.ip_address)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "device_id": code }), "ok"))
}

pub async fn agent_get_jobs(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<AgentWsQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&query.device_id)?;
    require_machine_for_device(&state, &headers, query.token.as_deref(), &code)?;
    let list: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.deployment_results
                .values()
                .filter(|r| r.device_code == code && r.status == "pending")
                .filter_map(|r| {
                    let job = ops.deployment_jobs.get(&r.job_id)?;
                    if job.status == "cancelled" {
                        return None;
                    }
                    let pkg = ops.deployment_packages.get(&job.package_id)?;
                    Some(serde_json::json!({ "job": job, "package": pkg, "status": r.status }))
                })
                .collect()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT j.id AS job_id, j.name, j.package_id, j.reboot_policy, p.file_name, p.sha256, p.install_command
                   FROM deployment_results r
                   JOIN deployment_jobs j ON j.id = r.job_id
                   JOIN deployment_packages p ON p.id = j.package_id
                   WHERE r.device_code = $1 AND r.status = 'pending' AND j.status <> 'cancelled'"#,
            )
            .bind(&code)
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| {
                    serde_json::json!({
                        "job_id": r.get::<i64, _>("job_id"),
                        "name": r.get::<String, _>("name"),
                        "package_id": r.get::<i64, _>("package_id"),
                        "reboot_policy": r.get::<String, _>("reboot_policy"),
                        "file_name": r.get::<String, _>("file_name"),
                        "sha256": r.get::<String, _>("sha256"),
                        "install_command": r.get::<String, _>("install_command"),
                    })
                })
                .collect()
        }
    };
    Ok(admin_ok(list, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct JobStatusUpdateBody {
    pub device_id: String,
    pub status: String,
    #[serde(default)]
    pub exit_code: i32,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub need_reboot: bool,
}

pub async fn agent_post_status(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(job_id): Path<i64>,
    Json(req): Json<JobStatusUpdateBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&req.device_id)?;
    require_machine_for_device(&state, &headers, None, &code)?;
    let now = Utc::now();
    let is_terminal = matches!(req.status.as_str(), "success" | "failed" | "cancelled");
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let res = ops
                .deployment_results
                .get_mut(&(job_id, code.clone()))
                .ok_or_else(|| AppError::NotFound("deployment target not found".to_string()))?;
            res.status = req.status.clone();
            res.exit_code = req.exit_code;
            res.message = req.message.clone();
            res.need_reboot = req.need_reboot;
            if res.started_at.is_none() {
                res.started_at = Some(now);
            }
            if is_terminal {
                res.finished_at = Some(now);
            }
            let all_done = ops
                .deployment_results
                .values()
                .filter(|r| r.job_id == job_id)
                .all(|r| matches!(r.status.as_str(), "success" | "failed" | "cancelled"));
            if all_done
                && let Some(job) = ops.deployment_jobs.get_mut(&job_id)
                && job.status != "cancelled"
            {
                job.status = "completed".to_string();
                job.updated_at = now;
            }
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                r#"UPDATE deployment_results
                   SET status = $1, exit_code = $2, message = $3, need_reboot = $4,
                       started_at = COALESCE(started_at, NOW()),
                       finished_at = CASE WHEN $5 THEN NOW() ELSE finished_at END
                   WHERE job_id = $6 AND device_code = $7"#,
            )
            .bind(&req.status)
            .bind(req.exit_code)
            .bind(&req.message)
            .bind(req.need_reboot)
            .bind(is_terminal)
            .bind(job_id)
            .bind(&code)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound(
                    "deployment target not found".to_string(),
                ));
            }
            let remaining: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM deployment_results WHERE job_id = $1 AND status NOT IN ('success','failed','cancelled')",
            )
            .bind(job_id)
            .fetch_one(pool)
            .await
            .unwrap_or(1);
            if remaining == 0 {
                let _ = sqlx::query(
                    "UPDATE deployment_jobs SET status = 'completed', updated_at = NOW() WHERE id = $1 AND status <> 'cancelled'",
                )
                .bind(job_id)
                .execute(pool)
                .await;
            }
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "job_id": job_id, "device_code": code, "status": req.status }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct JobLogBody {
    pub device_id: String,
    #[serde(default = "default_log_type")]
    pub log_type: String,
    pub content: String,
}

fn default_log_type() -> String {
    "system".to_string()
}

pub async fn agent_post_log(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(job_id): Path<i64>,
    Json(req): Json<JobLogBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&req.device_id)?;
    require_machine_for_device(&state, &headers, None, &code)?;
    let log_type = match req.log_type.as_str() {
        "stdout" | "stderr" | "system" => req.log_type.as_str(),
        _ => return Err(AppError::BadRequest("invalid log_type".to_string())),
    };
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            ops.deployment_logs.push(DeploymentLogRecord {
                id,
                job_id,
                device_code: code,
                log_type: log_type.to_string(),
                content: req.content,
                created_at: now,
            });
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "INSERT INTO deployment_logs (job_id, device_code, log_type, content, created_at) VALUES ($1, $2, $3, $4, $5)",
            )
            .bind(job_id)
            .bind(&code)
            .bind(log_type)
            .bind(&req.content)
            .bind(now)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "ok": true }), "ok"))
}

#[derive(Debug, Deserialize)]
pub struct WolResultBody {
    pub id: i64,
    pub status: String,
    #[serde(default)]
    pub detail: String,
}

pub async fn agent_wol_result(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<WolResultBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_machine_token(&state, &headers, None)?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if let Some(w) = ops.wol_logs.get_mut(&req.id) {
                w.job_status = req.status.clone();
                w.status = req.status.clone();
                w.detail = req.detail.clone();
                w.updated_at = Utc::now();
            }
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "UPDATE wol_logs SET job_status = $1, status = $1, detail = $2, updated_at = NOW() WHERE id = $3",
            )
            .bind(&req.status)
            .bind(&req.detail)
            .bind(req.id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": req.id }), "ok"))
}

pub async fn list_packages(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let list = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<DeploymentPackageRecord> =
                ops.deployment_packages.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            items
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, name, version, file_name, file_path, file_size, sha256, os, architecture, install_command, uninstall_command, description, is_active, pre_check_reg_key, pre_check_reg_value, pre_check_reg_type, pre_check_reg_compare, pre_check_reg_expected, sample_path, created_by, created_at, updated_at FROM deployment_packages ORDER BY id DESC",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter().map(row_to_package).collect()
        }
    };
    Ok(admin_ok(list, "ok"))
}

fn row_to_package(r: sqlx::postgres::PgRow) -> DeploymentPackageRecord {
    DeploymentPackageRecord {
        id: r.get("id"),
        name: r.get("name"),
        version: r.get("version"),
        file_name: r.get("file_name"),
        file_path: r.get("file_path"),
        file_size: r.get("file_size"),
        sha256: r.get("sha256"),
        os: r.get("os"),
        architecture: r.get("architecture"),
        install_command: r.get("install_command"),
        uninstall_command: r.get("uninstall_command"),
        description: r.get("description"),
        is_active: r.get("is_active"),
        pre_check_reg_key: r.get("pre_check_reg_key"),
        pre_check_reg_value: r.get("pre_check_reg_value"),
        pre_check_reg_type: r.get("pre_check_reg_type"),
        pre_check_reg_compare: r.get("pre_check_reg_compare"),
        pre_check_reg_expected: r.get("pre_check_reg_expected"),
        sample_path: r.get("sample_path"),
        created_by: r.get("created_by"),
        created_at: r.get("created_at"),
        updated_at: r.get("updated_at"),
    }
}

#[derive(Debug, Default, Deserialize)]
pub struct PackageUpsertRequest {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub file_name: String,
    #[serde(default)]
    pub file_size: i64,
    #[serde(default)]
    pub sha256: String,
    #[serde(default = "default_os")]
    pub os: String,
    #[serde(default = "default_arch")]
    pub architecture: String,
    #[serde(default)]
    pub install_command: String,
    #[serde(default)]
    pub uninstall_command: String,
    #[serde(default)]
    pub description: String,
    pub is_active: Option<bool>,
    #[serde(default)]
    pub pre_check_reg_key: String,
    #[serde(default)]
    pub pre_check_reg_value: String,
    #[serde(default)]
    pub pre_check_reg_type: String,
    #[serde(default)]
    pub pre_check_reg_compare: String,
    #[serde(default)]
    pub pre_check_reg_expected: String,
    #[serde(default)]
    pub sample_path: String,
    #[serde(default)]
    pub script_content: String,
    #[serde(default)]
    pub script_type: String,
}

fn default_os() -> String {
    "windows".to_string()
}

fn default_arch() -> String {
    "x64".to_string()
}

struct ParsedPackageUpload {
    req: PackageUpsertRequest,
    file_bytes: Option<(String, Vec<u8>)>,
    is_multipart: bool,
}

async fn parse_package_request(req: Request) -> Result<ParsedPackageUpload, AppError> {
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
        let mut body = PackageUpsertRequest {
            os: default_os(),
            architecture: default_arch(),
            ..Default::default()
        };
        let mut file_bytes: Option<(String, Vec<u8>)> = None;

        while let Some(field) = mp
            .next_field()
            .await
            .map_err(|e| AppError::BadRequest(format!("multipart field error: {e}")))?
        {
            let name = field.name().unwrap_or("").to_string();
            if name == "file" {
                let raw_name = field.file_name().unwrap_or("").to_string();
                let safe_name = validate_safe_filename(&raw_name)?;
                let data = field.bytes().await.map_err(|e| {
                    AppError::BadRequest(format!("failed reading package file: {e}"))
                })?;
                if data.len() > MAX_PACKAGE_BYTES {
                    return Err(AppError::BadRequest(
                        "package file exceeds 128 MiB limit".to_string(),
                    ));
                }
                if !data.is_empty() {
                    file_bytes = Some((safe_name, data.to_vec()));
                }
            } else {
                let text = field.text().await.unwrap_or_default();
                match name.as_str() {
                    "name" => body.name = text,
                    "version" => body.version = text,
                    "os" => {
                        if !text.trim().is_empty() {
                            body.os = text.trim().to_string();
                        }
                    }
                    "architecture" => {
                        if !text.trim().is_empty() {
                            body.architecture = text.trim().to_string();
                        }
                    }
                    "install_command" => body.install_command = text,
                    "uninstall_command" => body.uninstall_command = text,
                    "description" => body.description = text,
                    "is_active" => {
                        if !text.trim().is_empty() {
                            body.is_active = Some(!matches!(text.trim(), "false" | "0"));
                        }
                    }
                    "pre_check_reg_key" => body.pre_check_reg_key = text,
                    "pre_check_reg_value" => body.pre_check_reg_value = text,
                    "pre_check_reg_type" => body.pre_check_reg_type = text,
                    "pre_check_reg_compare" => body.pre_check_reg_compare = text,
                    "pre_check_reg_expected" => body.pre_check_reg_expected = text,
                    "sample_path" => body.sample_path = text,
                    "script_content" => body.script_content = text,
                    "script_type" => body.script_type = text,
                    "file_name" => body.file_name = text,
                    "sha256" => body.sha256 = text,
                    _ => {}
                }
            }
        }
        Ok(ParsedPackageUpload {
            req: body,
            file_bytes,
            is_multipart: true,
        })
    } else {
        let bytes = axum::body::to_bytes(req.into_body(), 4 * 1024 * 1024)
            .await
            .map_err(|e| AppError::BadRequest(format!("failed reading body: {e}")))?;
        let parsed: PackageUpsertRequest = serde_json::from_slice(&bytes)
            .map_err(|e| AppError::BadRequest(format!("invalid JSON body: {e}")))?;
        Ok(ParsedPackageUpload {
            req: parsed,
            file_bytes: None,
            is_multipart: false,
        })
    }
}

async fn persist_package_bytes(
    packages_dir: &std::path::Path,
    display_name: &str,
    bytes: &[u8],
) -> Result<(String, String, i64, String), AppError> {
    let safe_name = validate_safe_filename(display_name)?;
    let ext = std::path::Path::new(&safe_name)
        .extension()
        .and_then(|e| e.to_str())
        .filter(|e| e.len() <= 16 && e.bytes().all(|b| b.is_ascii_alphanumeric()))
        .map(|e| format!(".{}", e.to_ascii_lowercase()))
        .unwrap_or_default();
    let disk_name = format!("{}{ext}", Uuid::now_v7());
    tokio::fs::create_dir_all(packages_dir)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;
    tokio::fs::write(packages_dir.join(&disk_name), bytes)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;
    Ok((
        safe_name,
        disk_name,
        bytes.len() as i64,
        sha256_bytes_hex(bytes),
    ))
}

pub async fn create_package(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    raw_req: Request,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let parsed = parse_package_request(raw_req).await?;
    let mut req = parsed.req;
    if req.name.trim().is_empty() || req.version.trim().is_empty() {
        return Err(AppError::BadRequest(
            "name and version are required".to_string(),
        ));
    }

    let (file_name, file_path, file_size, sha256) =
        if let Some((orig_name, bytes)) = parsed.file_bytes {
            persist_package_bytes(&state.config.packages_dir, &orig_name, &bytes).await?
        } else if !req.script_content.trim().is_empty() {
            let st = match req.script_type.trim().to_ascii_lowercase().as_str() {
                "" | "ps1" => "ps1",
                "bat" => "bat",
                "cmd" => "cmd",
                _ => return Err(AppError::BadRequest("invalid script_type".to_string())),
            };
            let short_id = &Uuid::now_v7().simple().to_string()[..8];
            let name = format!("script_{short_id}.{st}");
            if req.install_command.trim().is_empty() {
                req.install_command = if st == "ps1" {
                    "powershell.exe -ExecutionPolicy Bypass -File \"{FILE}\"".to_string()
                } else {
                    "\"{FILE}\"".to_string()
                };
            }
            persist_package_bytes(
                &state.config.packages_dir,
                &name,
                req.script_content.as_bytes(),
            )
            .await?
        } else {
            if parsed.is_multipart {
                return Err(AppError::BadRequest(
                    "package file or script_content is required".to_string(),
                ));
            }
            let fn_clean = validate_safe_filename(&req.file_name)?;
            let sha_clean = validate_sha256(&req.sha256)?;
            (fn_clean.clone(), fn_clean, req.file_size.max(0), sha_clean)
        };

    if req.install_command.trim().is_empty() {
        let lower = file_name.to_ascii_lowercase();
        req.install_command = if lower.ends_with(".bat") || lower.ends_with(".cmd") {
            "{FILE}".to_string()
        } else {
            file_name.clone()
        };
    }

    let is_active = req.is_active.unwrap_or(true);
    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = DeploymentPackageRecord {
                id,
                name: req.name.trim().to_string(),
                version: req.version.trim().to_string(),
                file_name,
                file_path,
                file_size,
                sha256,
                os: req.os,
                architecture: req.architecture,
                install_command: req.install_command,
                uninstall_command: req.uninstall_command,
                description: req.description,
                is_active,
                pre_check_reg_key: req.pre_check_reg_key,
                pre_check_reg_value: req.pre_check_reg_value,
                pre_check_reg_type: req.pre_check_reg_type,
                pre_check_reg_compare: req.pre_check_reg_compare,
                pre_check_reg_expected: req.pre_check_reg_expected,
                sample_path: req.sample_path,
                created_by: Some(claims.sub),
                created_at: now,
                updated_at: now,
            };
            ops.deployment_packages.insert(id, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                r#"INSERT INTO deployment_packages (
                    name, version, file_name, file_path, file_size, sha256, os, architecture,
                    install_command, uninstall_command, description, is_active,
                    pre_check_reg_key, pre_check_reg_value, pre_check_reg_type,
                    pre_check_reg_compare, pre_check_reg_expected, sample_path,
                    created_by, created_at, updated_at
                ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$20)
                RETURNING id, name, version, file_name, file_path, file_size, sha256, os, architecture,
                          install_command, uninstall_command, description, is_active, pre_check_reg_key,
                          pre_check_reg_value, pre_check_reg_type, pre_check_reg_compare, pre_check_reg_expected,
                          sample_path, created_by, created_at, updated_at"#,
            )
            .bind(req.name.trim())
            .bind(req.version.trim())
            .bind(&file_name)
            .bind(&file_path)
            .bind(file_size)
            .bind(&sha256)
            .bind(&req.os)
            .bind(&req.architecture)
            .bind(&req.install_command)
            .bind(&req.uninstall_command)
            .bind(&req.description)
            .bind(is_active)
            .bind(&req.pre_check_reg_key)
            .bind(&req.pre_check_reg_value)
            .bind(&req.pre_check_reg_type)
            .bind(&req.pre_check_reg_compare)
            .bind(&req.pre_check_reg_expected)
            .bind(&req.sample_path)
            .bind(claims.sub)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            row_to_package(row)
        }
    };
    Ok(admin_ok(rec, "package created"))
}

pub async fn get_package(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let pkg = load_package(&state.store, id).await?;
    Ok(admin_ok(pkg, "ok"))
}

async fn load_package(store: &DataStore, id: i64) -> Result<DeploymentPackageRecord, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.deployment_packages
                .get(&id)
                .cloned()
                .ok_or_else(|| AppError::NotFound("package not found".to_string()))
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT id, name, version, file_name, file_path, file_size, sha256, os, architecture, install_command, uninstall_command, description, is_active, pre_check_reg_key, pre_check_reg_value, pre_check_reg_type, pre_check_reg_compare, pre_check_reg_expected, sample_path, created_by, created_at, updated_at FROM deployment_packages WHERE id = $1",
            )
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("package not found".to_string()))?;
            Ok(row_to_package(row))
        }
    }
}

pub async fn update_package(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    raw_req: Request,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let mut existing = load_package(&state.store, id).await?;
    let parsed = parse_package_request(raw_req).await?;
    let req = parsed.req;

    if !req.name.trim().is_empty() {
        existing.name = req.name.trim().to_string();
    }
    if !req.version.trim().is_empty() {
        existing.version = req.version.trim().to_string();
    }
    if !req.os.trim().is_empty() {
        existing.os = req.os.trim().to_string();
    }
    if !req.architecture.trim().is_empty() {
        existing.architecture = req.architecture.trim().to_string();
    }
    if !req.install_command.trim().is_empty() {
        existing.install_command = req.install_command;
    }
    if !req.uninstall_command.trim().is_empty() {
        existing.uninstall_command = req.uninstall_command;
    }
    if !req.description.trim().is_empty() {
        existing.description = req.description;
    }
    if let Some(active) = req.is_active {
        existing.is_active = active;
    }
    if parsed.is_multipart {
        existing.pre_check_reg_key = req.pre_check_reg_key;
        existing.pre_check_reg_value = req.pre_check_reg_value;
        existing.pre_check_reg_type = req.pre_check_reg_type;
        existing.pre_check_reg_compare = req.pre_check_reg_compare;
        existing.pre_check_reg_expected = req.pre_check_reg_expected;
        existing.sample_path = req.sample_path;
    }

    if let Some((orig_name, bytes)) = parsed.file_bytes {
        let (fn_clean, disk_name, fsize, sha) =
            persist_package_bytes(&state.config.packages_dir, &orig_name, &bytes).await?;
        existing.file_name = fn_clean;
        existing.file_path = disk_name;
        existing.file_size = fsize;
        existing.sha256 = sha;
    } else if !parsed.is_multipart {
        if !req.file_name.trim().is_empty() {
            let fn_clean = validate_safe_filename(&req.file_name)?;
            existing.file_name = fn_clean.clone();
            existing.file_path = fn_clean;
        }
        if !req.sha256.trim().is_empty() {
            existing.sha256 = validate_sha256(&req.sha256)?;
        }
    }
    existing.updated_at = Utc::now();

    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.deployment_packages.insert(id, existing.clone());
            Ok(admin_ok(existing, "package updated"))
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"UPDATE deployment_packages
                   SET name=$1, version=$2, file_name=$3, file_path=$4, file_size=$5, sha256=$6,
                       os=$7, architecture=$8, install_command=$9, uninstall_command=$10,
                       description=$11, is_active=$12, pre_check_reg_key=$13,
                       pre_check_reg_value=$14, pre_check_reg_type=$15,
                       pre_check_reg_compare=$16, pre_check_reg_expected=$17,
                       sample_path=$18, updated_at=$19
                   WHERE id=$20"#,
            )
            .bind(&existing.name)
            .bind(&existing.version)
            .bind(&existing.file_name)
            .bind(&existing.file_path)
            .bind(existing.file_size)
            .bind(&existing.sha256)
            .bind(&existing.os)
            .bind(&existing.architecture)
            .bind(&existing.install_command)
            .bind(&existing.uninstall_command)
            .bind(&existing.description)
            .bind(existing.is_active)
            .bind(&existing.pre_check_reg_key)
            .bind(&existing.pre_check_reg_value)
            .bind(&existing.pre_check_reg_type)
            .bind(&existing.pre_check_reg_compare)
            .bind(&existing.pre_check_reg_expected)
            .bind(&existing.sample_path)
            .bind(existing.updated_at)
            .bind(id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(admin_ok(existing, "package updated"))
        }
    }
}

pub async fn delete_package(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.deployment_packages.remove(&id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM deployment_packages WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "deleted"))
}

pub async fn download_package(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(package_id): Path<i64>,
) -> Result<Response, AppError> {
    require_machine_or_admin_package_download(&state, &headers).await?;
    let pkg = load_package(&state.store, package_id).await?;
    let disk_name = if pkg.file_path.is_empty() {
        &pkg.file_name
    } else {
        &pkg.file_path
    };
    let safe_path = resolve_confined_path(&state.config.packages_dir, disk_name)?;
    let bytes = tokio::fs::read(&safe_path)
        .await
        .map_err(|_| AppError::NotFound("package file missing on disk".to_string()))?;
    Ok((
        StatusCode::OK,
        [
            (header::CONTENT_TYPE, "application/octet-stream".to_string()),
            (
                header::CONTENT_DISPOSITION,
                format!("attachment; filename=\"{}\"", pkg.file_name),
            ),
        ],
        Body::from(bytes),
    )
        .into_response())
}

#[derive(Debug, Deserialize)]
pub struct CreateJobRequest {
    pub name: String,
    pub package_id: i64,
    #[serde(default = "default_target_type")]
    pub target_type: String,
    #[serde(default, alias = "device_ids")]
    pub device_codes: Vec<String>,
    #[serde(default)]
    pub group_guids: Vec<String>,
    #[serde(default = "default_reboot_policy")]
    pub reboot_policy: String,
}

fn default_target_type() -> String {
    "device".to_string()
}

fn default_reboot_policy() -> String {
    "none".to_string()
}

pub async fn create_job(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<CreateJobRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    if !matches!(req.target_type.as_str(), "device" | "group" | "all") {
        return Err(AppError::BadRequest("invalid target_type".to_string()));
    }
    let pkg = load_package(&state.store, req.package_id).await?;
    let now = Utc::now();

    let mut targets = Vec::new();
    for raw in &req.device_codes {
        targets.push(validate_safe_device_code(raw)?);
    }

    let job = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if req.target_type == "group" {
                for g in &req.group_guids {
                    for (gg, dc) in &ops.device_group_members {
                        if gg == g && !targets.contains(dc) {
                            targets.push(dc.clone());
                        }
                    }
                }
            }
            let job_id = ops.alloc_id();
            let job = DeploymentJobRecord {
                id: job_id,
                name: req.name.trim().to_string(),
                package_id: req.package_id,
                target_type: req.target_type.clone(),
                status: "running".to_string(),
                scheduled_at: None,
                timeout_seconds: 3600,
                retry_count: 3,
                reboot_policy: req.reboot_policy.clone(),
                created_by: Some(claims.sub),
                created_at: now,
                updated_at: now,
            };
            ops.deployment_jobs.insert(job_id, job.clone());
            for code in &targets {
                let tid = ops.alloc_id();
                ops.deployment_targets.push(DeploymentTargetRecord {
                    id: tid,
                    job_id,
                    device_code: code.clone(),
                    group_guid: String::new(),
                    status: "pending".to_string(),
                    created_at: now,
                });
                let rid = ops.alloc_id();
                ops.deployment_results.insert(
                    (job_id, code.clone()),
                    DeploymentResultRecord {
                        id: rid,
                        job_id,
                        device_code: code.clone(),
                        status: "pending".to_string(),
                        exit_code: 0,
                        message: String::new(),
                        need_reboot: false,
                        started_at: None,
                        finished_at: None,
                        retry_count: 0,
                    },
                );
            }
            job
        }
        DataStore::Postgres(pool) => {
            if req.target_type == "group" {
                for g in &req.group_guids {
                    let members: Vec<String> = sqlx::query_scalar(
                        "SELECT device_code FROM device_group_members WHERE group_guid = $1",
                    )
                    .bind(g)
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
                    for dc in members {
                        if !targets.contains(&dc) {
                            targets.push(dc);
                        }
                    }
                }
            } else if req.target_type == "all" {
                targets =
                    sqlx::query_scalar("SELECT device_code FROM devices WHERE disabled = FALSE")
                        .fetch_all(pool)
                        .await
                        .unwrap_or_default();
            }
            let job_id: i64 = sqlx::query_scalar(
                "INSERT INTO deployment_jobs (name, package_id, target_type, status, reboot_policy, created_by, created_at, updated_at) VALUES ($1,$2,$3,'running',$4,$5,$6,$6) RETURNING id",
            )
            .bind(req.name.trim())
            .bind(req.package_id)
            .bind(&req.target_type)
            .bind(&req.reboot_policy)
            .bind(claims.sub)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            for code in &targets {
                let _ = sqlx::query(
                    "INSERT INTO deployment_targets (job_id, device_code, status) VALUES ($1, $2, 'pending')",
                )
                .bind(job_id)
                .bind(code)
                .execute(pool)
                .await;
                let _ = sqlx::query(
                    "INSERT INTO deployment_results (job_id, device_code, status) VALUES ($1, $2, 'pending') ON CONFLICT DO NOTHING",
                )
                .bind(job_id)
                .bind(code)
                .execute(pool)
                .await;
            }
            DeploymentJobRecord {
                id: job_id,
                name: req.name.trim().to_string(),
                package_id: req.package_id,
                target_type: req.target_type,
                status: "running".to_string(),
                scheduled_at: None,
                timeout_seconds: 3600,
                retry_count: 3,
                reboot_policy: req.reboot_policy,
                created_by: Some(claims.sub),
                created_at: now,
                updated_at: now,
            }
        }
    };

    // Push live job notification to all connected target agents
    let push_msg = serde_json::json!({
        "type": "deployment_job",
        "job_id": job.id,
        "name": job.name,
        "package_id": pkg.id,
        "file_name": pkg.file_name,
        "sha256": pkg.sha256,
        "install_command": pkg.install_command,
    });
    let mut pushed = 0usize;
    for code in &targets {
        if state.agent_hub.push_json(code, &push_msg) {
            pushed += 1;
        }
    }

    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "deployment.job_created",
        AuditCategory::Deployment,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "deployment_job",
        None,
        serde_json::json!({ "job_id": job.id, "targets": targets.len(), "pushed": pushed }),
    )
    .await;

    Ok(admin_ok(
        serde_json::json!({ "job": job, "targets": targets, "pushed_live": pushed }),
        "job created",
    ))
}

pub async fn list_jobs(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    let list: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<DeploymentJobRecord> =
                ops.deployment_jobs.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            items
                .into_iter()
                .map(|j| {
                    let pkg_name = ops
                        .deployment_packages
                        .get(&j.package_id)
                        .map(|p| p.name.clone())
                        .unwrap_or_default();
                    let (mut total, mut succ, mut fail, mut run, mut pend) =
                        (0i64, 0i64, 0i64, 0i64, 0i64);
                    for r in ops.deployment_results.values().filter(|r| r.job_id == j.id) {
                        total += 1;
                        match r.status.as_str() {
                            "success" => succ += 1,
                            "failed" => fail += 1,
                            "running" => run += 1,
                            "pending" => pend += 1,
                            _ => {}
                        }
                    }
                    let mut val = serde_json::to_value(&j).unwrap_or_default();
                    if let Some(obj) = val.as_object_mut() {
                        obj.insert(
                            "package_name".to_string(),
                            serde_json::Value::String(pkg_name),
                        );
                        obj.insert("target_count".to_string(), serde_json::json!(total));
                        obj.insert("success_count".to_string(), serde_json::json!(succ));
                        obj.insert("failed_count".to_string(), serde_json::json!(fail));
                        obj.insert("running_count".to_string(), serde_json::json!(run));
                        obj.insert("pending_count".to_string(), serde_json::json!(pend));
                    }
                    val
                })
                .collect()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT j.id, j.name, j.package_id, j.target_type, j.status, j.scheduled_at,
                          j.timeout_seconds, j.retry_count, j.reboot_policy, j.created_by,
                          j.created_at, j.updated_at,
                          COALESCE(p.name, '') AS package_name,
                          COUNT(r.id)::BIGINT AS target_count,
                          COUNT(r.id) FILTER (WHERE r.status = 'success')::BIGINT AS success_count,
                          COUNT(r.id) FILTER (WHERE r.status = 'failed')::BIGINT AS failed_count,
                          COUNT(r.id) FILTER (WHERE r.status = 'running')::BIGINT AS running_count,
                          COUNT(r.id) FILTER (WHERE r.status = 'pending')::BIGINT AS pending_count
                   FROM deployment_jobs j
                   LEFT JOIN deployment_packages p ON p.id = j.package_id
                   LEFT JOIN deployment_results r ON r.job_id = j.id
                   GROUP BY j.id, p.name
                   ORDER BY j.id DESC
                   LIMIT 200"#,
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| {
                    serde_json::json!({
                        "id": r.get::<i64, _>("id"),
                        "name": r.get::<String, _>("name"),
                        "package_id": r.get::<i64, _>("package_id"),
                        "package_name": r.get::<String, _>("package_name"),
                        "target_type": r.get::<String, _>("target_type"),
                        "status": r.get::<String, _>("status"),
                        "scheduled_at": r.get::<Option<chrono::DateTime<Utc>>, _>("scheduled_at"),
                        "timeout_seconds": r.get::<i32, _>("timeout_seconds"),
                        "retry_count": r.get::<i32, _>("retry_count"),
                        "reboot_policy": r.get::<String, _>("reboot_policy"),
                        "created_by": r.get::<Option<Uuid>, _>("created_by"),
                        "created_at": r.get::<chrono::DateTime<Utc>, _>("created_at"),
                        "updated_at": r.get::<chrono::DateTime<Utc>, _>("updated_at"),
                        "target_count": r.get::<i64, _>("target_count"),
                        "success_count": r.get::<i64, _>("success_count"),
                        "failed_count": r.get::<i64, _>("failed_count"),
                        "running_count": r.get::<i64, _>("running_count"),
                        "pending_count": r.get::<i64, _>("pending_count"),
                    })
                })
                .collect()
        }
    };
    Ok(admin_ok(list, "ok"))
}

pub async fn job_stats(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    let (mut pending, mut running, mut completed, mut cancelled) = (0i64, 0i64, 0i64, 0i64);
    match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            for j in ops.deployment_jobs.values() {
                match j.status.as_str() {
                    "pending" => pending += 1,
                    "running" => running += 1,
                    "completed" => completed += 1,
                    "cancelled" => cancelled += 1,
                    _ => {}
                }
            }
        }
        DataStore::Postgres(pool) => {
            let rows =
                sqlx::query("SELECT status, COUNT(*) AS cnt FROM deployment_jobs GROUP BY status")
                    .fetch_all(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
            for r in rows {
                let s: String = r.get("status");
                let c: i64 = r.get("cnt");
                match s.as_str() {
                    "pending" => pending = c,
                    "running" => running = c,
                    "completed" => completed = c,
                    "cancelled" => cancelled = c,
                    _ => {}
                }
            }
        }
    }
    Ok(admin_ok(
        serde_json::json!({
            "pending": pending,
            "running": running,
            "completed": completed,
            "cancelled": cancelled,
        }),
        "ok",
    ))
}

pub async fn get_job(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    let (job, results, logs, dev_info) = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let job = ops
                .deployment_jobs
                .get(&id)
                .cloned()
                .ok_or_else(|| AppError::NotFound("job not found".to_string()))?;
            let results: Vec<DeploymentResultRecord> = ops
                .deployment_results
                .values()
                .filter(|r| r.job_id == id)
                .cloned()
                .collect();
            let logs: Vec<DeploymentLogRecord> = ops
                .deployment_logs
                .iter()
                .filter(|l| l.job_id == id)
                .cloned()
                .collect();
            drop(ops);
            let devs: HashMap<String, (String, String, String, bool)> = mem
                .list_managed_devices()
                .await
                .into_iter()
                .map(|d| {
                    let online = d.is_online || state.agent_hub.is_connected(&d.device_code);
                    (d.device_code, (d.hostname, d.username, d.os, online))
                })
                .collect();
            (job, results, logs, devs)
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT id, name, package_id, target_type, status, scheduled_at, timeout_seconds, retry_count, reboot_policy, created_by, created_at, updated_at FROM deployment_jobs WHERE id = $1",
            )
            .bind(id)
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?
            .ok_or_else(|| AppError::NotFound("job not found".to_string()))?;
            let job = DeploymentJobRecord {
                id: row.get("id"),
                name: row.get("name"),
                package_id: row.get("package_id"),
                target_type: row.get("target_type"),
                status: row.get("status"),
                scheduled_at: row.get("scheduled_at"),
                timeout_seconds: row.get("timeout_seconds"),
                retry_count: row.get("retry_count"),
                reboot_policy: row.get("reboot_policy"),
                created_by: row.get("created_by"),
                created_at: row.get("created_at"),
                updated_at: row.get("updated_at"),
            };
            let res_rows = sqlx::query(
                "SELECT id, job_id, device_code, status, exit_code, message, need_reboot, started_at, finished_at, retry_count FROM deployment_results WHERE job_id = $1 ORDER BY id ASC",
            )
            .bind(id)
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            let results: Vec<DeploymentResultRecord> = res_rows
                .into_iter()
                .map(|r| DeploymentResultRecord {
                    id: r.get("id"),
                    job_id: r.get("job_id"),
                    device_code: r.get("device_code"),
                    status: r.get("status"),
                    exit_code: r.get("exit_code"),
                    message: r.get("message"),
                    need_reboot: r.get("need_reboot"),
                    started_at: r.get("started_at"),
                    finished_at: r.get("finished_at"),
                    retry_count: r.get("retry_count"),
                })
                .collect();
            let log_rows = sqlx::query(
                "SELECT id, job_id, device_code, log_type, content, created_at FROM deployment_logs WHERE job_id = $1 ORDER BY created_at ASC",
            )
            .bind(id)
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            let logs: Vec<DeploymentLogRecord> = log_rows
                .into_iter()
                .map(|r| DeploymentLogRecord {
                    id: r.get("id"),
                    job_id: r.get("job_id"),
                    device_code: r.get("device_code"),
                    log_type: r.get("log_type"),
                    content: r.get("content"),
                    created_at: r.get("created_at"),
                })
                .collect();
            let dev_rows = sqlx::query(
                "SELECT device_code, COALESCE(hostname,'') AS hostname, COALESCE(username,'') AS username, COALESCE(os,'') AS os, is_online FROM devices",
            )
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            let devs: HashMap<String, (String, String, String, bool)> = dev_rows
                .into_iter()
                .map(|r| {
                    let code: String = r.get("device_code");
                    let online =
                        r.get::<bool, _>("is_online") || state.agent_hub.is_connected(&code);
                    (
                        code,
                        (r.get("hostname"), r.get("username"), r.get("os"), online),
                    )
                })
                .collect();
            (job, results, logs, devs)
        }
    };

    let package = load_package(&state.store, job.package_id).await.ok();
    let mut logs_by_device: HashMap<String, Vec<String>> = HashMap::new();
    for l in &logs {
        logs_by_device
            .entry(l.device_code.clone())
            .or_default()
            .push(format!("[{}] {}", l.log_type, l.content));
    }

    let (mut succ, mut fail, mut run, mut cancel, mut pend) =
        (0usize, 0usize, 0usize, 0usize, 0usize);
    let targets: Vec<serde_json::Value> = results
        .iter()
        .map(|r| {
            match r.status.as_str() {
                "success" => succ += 1,
                "failed" => fail += 1,
                "running" => run += 1,
                "cancelled" => cancel += 1,
                _ => pend += 1,
            }
            let (hostname, username, os, is_online) =
                dev_info.get(&r.device_code).cloned().unwrap_or_default();
            let dur_sec = match (r.started_at, r.finished_at) {
                (Some(s), Some(e)) if e > s => (e - s).num_seconds().max(0),
                _ => 0,
            };
            let log_text = logs_by_device
                .get(&r.device_code)
                .map(|lines| lines.join("\n"))
                .unwrap_or_default();
            serde_json::json!({
                "id": r.id,
                "job_id": r.job_id,
                "device_id": r.device_code,
                "hostname": hostname,
                "username": username,
                "os": os,
                "status": r.status,
                "exit_code": r.exit_code,
                "duration_seconds": dur_sec,
                "log": log_text,
                "message": r.message,
                "started_at": r.started_at,
                "finished_at": r.finished_at,
                "is_online": is_online,
            })
        })
        .collect();

    let total = results.len();
    let mut job_val = serde_json::to_value(&job).unwrap_or_default();
    if let Some(obj) = job_val.as_object_mut() {
        obj.insert(
            "package_name".to_string(),
            serde_json::Value::String(package.as_ref().map(|p| p.name.clone()).unwrap_or_default()),
        );
        obj.insert("target_count".to_string(), serde_json::json!(total));
        obj.insert("success_count".to_string(), serde_json::json!(succ));
        obj.insert("failed_count".to_string(), serde_json::json!(fail));
        obj.insert("running_count".to_string(), serde_json::json!(run));
        obj.insert("pending_count".to_string(), serde_json::json!(pend));
    }

    Ok(admin_ok(
        serde_json::json!({
            "job": job_val,
            "package": package,
            "targets": targets,
            "results": results,
            "logs": logs,
            "total_count": total,
            "success_count": succ,
            "failed_count": fail,
            "running_count": run,
            "pending_count": pend,
            "cancelled_count": cancel,
        }),
        "ok",
    ))
}

pub async fn cancel_job(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    set_job_status(&state, claims.sub, id, "cancelled").await
}

pub async fn retry_job(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    set_job_status(&state, claims.sub, id, "running").await
}

async fn set_job_status(
    state: &AppState,
    actor_id: Uuid,
    id: i64,
    status: &str,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(state, actor_id, Permission::JobsManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let job = ops
                .deployment_jobs
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("job not found".to_string()))?;
            job.status = status.to_string();
            job.updated_at = Utc::now();
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE deployment_jobs SET status = $1, updated_at = NOW() WHERE id = $2",
            )
            .bind(status)
            .bind(id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("job not found".to_string()));
            }
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "id": id, "status": status }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct RetryDeviceBody {
    pub device_id: String,
}

pub async fn retry_job_device(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
    Json(req): Json<RetryDeviceBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    let code = validate_safe_device_code(&req.device_id)?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if let Some(res) = ops.deployment_results.get_mut(&(id, code.clone())) {
                res.status = "pending".to_string();
                res.retry_count += 1;
            }
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "UPDATE deployment_results SET status = 'pending', retry_count = retry_count + 1 WHERE job_id = $1 AND device_code = $2",
            )
            .bind(id)
            .bind(&code)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "job_id": id, "device_code": code }),
        "retry queued",
    ))
}

pub async fn delete_job(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<i64>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::JobsManage).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.deployment_jobs.remove(&id);
            ops.deployment_results.retain(|(jid, _), _| *jid != id);
            ops.deployment_targets.retain(|t| t.job_id != id);
            ops.deployment_logs.retain(|l| l.job_id != id);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM deployment_jobs WHERE id = $1")
                .bind(id)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "id": id }), "deleted"))
}

#[derive(Debug, Default, Deserialize)]
pub struct WolRequestBody {
    #[serde(default)]
    pub macs: Vec<String>,
    #[serde(default)]
    pub subnet: String,
}

pub async fn trigger_wol(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<String>,
    body: Option<Json<WolRequestBody>>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&id)?;
    let req = body.map(|b| b.0).unwrap_or_default();
    let rec = dispatch_wol(
        &state,
        claims.sub,
        claims.dev,
        &code,
        &req.macs,
        &req.subnet,
    )
    .await?;
    Ok(admin_ok(rec, "wol dispatched"))
}

#[derive(Debug, Deserialize)]
pub struct BulkWolRequest {
    #[serde(default, alias = "device_ids")]
    pub device_codes: Vec<String>,
}

pub async fn trigger_bulk_wol(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkWolRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let mut results = Vec::new();
    for raw in &req.device_codes {
        let code = validate_safe_device_code(raw)?;
        results.push(dispatch_wol(&state, claims.sub, claims.dev, &code, &[], "").await?);
    }
    Ok(admin_ok(results, "bulk wol dispatched"))
}

async fn dispatch_wol(
    state: &AppState,
    actor_id: Uuid,
    actor_dev: Uuid,
    device_code: &str,
    macs: &[String],
    subnet: &str,
) -> Result<WolLogRecord, AppError> {
    let access = require_perm(state, actor_id, Permission::DevicesControl).await?;
    let relay = state.agent_hub.pick_online_relay(Some(device_code));
    let relay_status = if relay.is_some() {
        "found_ws"
    } else {
        "no_relay_found"
    };
    let status = if relay.is_some() {
        "dispatched"
    } else {
        "queued"
    };
    let now = Utc::now();
    let macs_str = macs.join(",");
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = WolLogRecord {
                id,
                sender_id: actor_id.to_string(),
                sender_ip: String::new(),
                operator_user_id: Some(actor_id),
                operator_name: access.full_name.clone(),
                device_code: device_code.to_string(),
                hostname: String::new(),
                macs: macs_str.clone(),
                subnet: subnet.to_string(),
                job_status: status.to_string(),
                relay_device_code: relay.clone().unwrap_or_default(),
                relay_hostname: String::new(),
                relay_ip: String::new(),
                relay_status: relay_status.to_string(),
                method: "relay_ws".to_string(),
                sent_count: 0,
                status: status.to_string(),
                boot_status: "pending".to_string(),
                boot_duration_sec: 0,
                woken_at: None,
                detail: String::new(),
                created_at: now,
                updated_at: now,
            };
            ops.wol_logs.insert(id, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let id: i64 = sqlx::query_scalar(
                r#"INSERT INTO wol_logs (sender_id, operator_user_id, operator_name, device_code, macs, subnet, job_status, relay_device_code, relay_status, method, status, boot_status, created_at, updated_at)
                   VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,'relay_ws',$7,'pending',$10,$10) RETURNING id"#,
            )
            .bind(actor_id.to_string())
            .bind(actor_id)
            .bind(&access.full_name)
            .bind(device_code)
            .bind(&macs_str)
            .bind(subnet)
            .bind(status)
            .bind(relay.as_deref().unwrap_or(""))
            .bind(relay_status)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            WolLogRecord {
                id,
                sender_id: actor_id.to_string(),
                sender_ip: String::new(),
                operator_user_id: Some(actor_id),
                operator_name: access.full_name.clone(),
                device_code: device_code.to_string(),
                hostname: String::new(),
                macs: macs_str,
                subnet: subnet.to_string(),
                job_status: status.to_string(),
                relay_device_code: relay.clone().unwrap_or_default(),
                relay_hostname: String::new(),
                relay_ip: String::new(),
                relay_status: relay_status.to_string(),
                method: "relay_ws".to_string(),
                sent_count: 0,
                status: status.to_string(),
                boot_status: "pending".to_string(),
                boot_duration_sec: 0,
                woken_at: None,
                detail: String::new(),
                created_at: now,
                updated_at: now,
            }
        }
    };
    if let Some(ref relay_code) = relay {
        state.agent_hub.push_json(
            relay_code,
            &serde_json::json!({
                "type": "wol_job",
                "id": rec.id,
                "target_device_code": device_code,
                "macs": macs,
            }),
        );
    }
    let _ = record_audit_event_ex(
        &state.store,
        Some(actor_id),
        Some(actor_dev),
        "wol.packet_sent",
        AuditCategory::Deployment,
        AuditSeverity::Info,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "wol_id": rec.id, "device_code": device_code, "relay_status": relay_status }),
    )
    .await;
    Ok(rec)
}

#[derive(Debug, Deserialize)]
pub struct PowerActionBody {
    pub action: String,
}

pub async fn power_action(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<String>,
    Json(req): Json<PowerActionBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesControl).await?;
    let code = validate_safe_device_code(&id)?;
    let action = match req.action.as_str() {
        "restart" | "shutdown" | "lock" => req.action.as_str(),
        _ => return Err(AppError::BadRequest("invalid power action".to_string())),
    };
    let pushed = state.agent_hub.push_json(
        &code,
        &serde_json::json!({ "type": "power_action", "action": action }),
    );
    Ok(admin_ok(
        serde_json::json!({ "device_code": code, "action": action, "pushed": pushed }),
        "ok",
    ))
}

pub async fn list_wol_logs(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let list = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<WolLogRecord> = ops.wol_logs.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            items
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, sender_id, sender_ip, operator_user_id, operator_name, device_code, hostname, macs, subnet, job_status, relay_device_code, relay_hostname, relay_ip, relay_status, method, sent_count, status, boot_status, boot_duration_sec, woken_at, detail, created_at, updated_at FROM wol_logs ORDER BY id DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| WolLogRecord {
                    id: r.get("id"),
                    sender_id: r.get("sender_id"),
                    sender_ip: r.get("sender_ip"),
                    operator_user_id: r.get("operator_user_id"),
                    operator_name: r.get("operator_name"),
                    device_code: r.get("device_code"),
                    hostname: r.get("hostname"),
                    macs: r.get("macs"),
                    subnet: r.get("subnet"),
                    job_status: r.get("job_status"),
                    relay_device_code: r.get("relay_device_code"),
                    relay_hostname: r.get("relay_hostname"),
                    relay_ip: r.get("relay_ip"),
                    relay_status: r.get("relay_status"),
                    method: r.get("method"),
                    sent_count: r.get("sent_count"),
                    status: r.get("status"),
                    boot_status: r.get("boot_status"),
                    boot_duration_sec: r.get("boot_duration_sec"),
                    woken_at: r.get("woken_at"),
                    detail: r.get("detail"),
                    created_at: r.get("created_at"),
                    updated_at: r.get("updated_at"),
                })
                .collect()
        }
    };
    Ok(admin_ok(list, "ok"))
}

pub async fn wol_coverage(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let online_relays = state.agent_hub.online_device_codes().len();
    Ok(admin_ok(
        serde_json::json!({ "online_relays": online_relays }),
        "ok",
    ))
}
