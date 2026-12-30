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
        Path, Query, State, WebSocketUpgrade,
        ws::{Message, WebSocket},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
};
use chrono::Utc;
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use shared_protocol::auth::{AuditCategory, AuditOutcome, AuditSeverity, Permission};
use sqlx::Row;
use tokio::sync::mpsc;
use uuid::Uuid;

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

#[derive(Debug, Deserialize)]
pub struct PackageUpsertRequest {
    pub name: String,
    pub version: String,
    pub file_name: String,
    #[serde(default)]
    pub file_size: i64,
    pub sha256: String,
    #[serde(default = "default_os")]
    pub os: String,
    #[serde(default = "default_arch")]
    pub architecture: String,
    pub install_command: String,
    #[serde(default)]
    pub uninstall_command: String,
    #[serde(default)]
    pub description: String,
}

fn default_os() -> String {
    "windows".to_string()
}

fn default_arch() -> String {
    "x64".to_string()
}

pub async fn create_package(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<PackageUpsertRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let file_name = validate_safe_filename(&req.file_name)?;
    let sha256 = validate_sha256(&req.sha256)?;
    if req.name.trim().is_empty() || req.version.trim().is_empty() {
        return Err(AppError::BadRequest(
            "name and version are required".to_string(),
        ));
    }
    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = DeploymentPackageRecord {
                id,
                name: req.name.trim().to_string(),
                version: req.version.trim().to_string(),
                file_name: file_name.clone(),
                file_path: file_name,
                file_size: req.file_size.max(0),
                sha256,
                os: req.os,
                architecture: req.architecture,
                install_command: req.install_command,
                uninstall_command: req.uninstall_command,
                description: req.description,
                is_active: true,
                pre_check_reg_key: String::new(),
                pre_check_reg_value: String::new(),
                pre_check_reg_type: String::new(),
                pre_check_reg_compare: String::new(),
                pre_check_reg_expected: String::new(),
                sample_path: String::new(),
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
                    install_command, uninstall_command, description, created_by, created_at, updated_at
                ) VALUES ($1,$2,$3,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$12)
                RETURNING id, name, version, file_name, file_path, file_size, sha256, os, architecture,
                          install_command, uninstall_command, description, is_active, pre_check_reg_key,
                          pre_check_reg_value, pre_check_reg_type, pre_check_reg_compare, pre_check_reg_expected,
                          sample_path, created_by, created_at, updated_at"#,
            )
            .bind(req.name.trim())
            .bind(req.version.trim())
            .bind(&file_name)
            .bind(req.file_size.max(0))
            .bind(&sha256)
            .bind(&req.os)
            .bind(&req.architecture)
            .bind(&req.install_command)
            .bind(&req.uninstall_command)
            .bind(&req.description)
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
    Json(req): Json<PackageUpsertRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::PackagesManage).await?;
    let file_name = validate_safe_filename(&req.file_name)?;
    let sha256 = validate_sha256(&req.sha256)?;
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let rec = ops
                .deployment_packages
                .get_mut(&id)
                .ok_or_else(|| AppError::NotFound("package not found".to_string()))?;
            rec.name = req.name.trim().to_string();
            rec.version = req.version.trim().to_string();
            rec.file_name = file_name.clone();
            rec.file_path = file_name;
            rec.sha256 = sha256;
            rec.install_command = req.install_command;
            rec.updated_at = Utc::now();
            Ok(admin_ok(rec.clone(), "package updated"))
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE deployment_packages SET name=$1, version=$2, file_name=$3, file_path=$3, sha256=$4, install_command=$5, updated_at=NOW() WHERE id=$6",
            )
            .bind(req.name.trim())
            .bind(req.version.trim())
            .bind(&file_name)
            .bind(&sha256)
            .bind(&req.install_command)
            .bind(id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("package not found".to_string()));
            }
            Ok(admin_ok(serde_json::json!({ "id": id }), "package updated"))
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
    let safe_path = resolve_confined_path(&state.config.packages_dir, &pkg.file_name)?;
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
    let list = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut items: Vec<DeploymentJobRecord> =
                ops.deployment_jobs.values().cloned().collect();
            items.sort_by_key(|a| std::cmp::Reverse(a.id));
            items
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, name, package_id, target_type, status, scheduled_at, timeout_seconds, retry_count, reboot_policy, created_by, created_at, updated_at FROM deployment_jobs ORDER BY id DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| DeploymentJobRecord {
                    id: r.get("id"),
                    name: r.get("name"),
                    package_id: r.get("package_id"),
                    target_type: r.get("target_type"),
                    status: r.get("status"),
                    scheduled_at: r.get("scheduled_at"),
                    timeout_seconds: r.get("timeout_seconds"),
                    retry_count: r.get("retry_count"),
                    reboot_policy: r.get("reboot_policy"),
                    created_by: r.get("created_by"),
                    created_at: r.get("created_at"),
                    updated_at: r.get("updated_at"),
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
    match &state.store {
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
            Ok(admin_ok(
                serde_json::json!({ "job": job, "results": results, "logs": logs }),
                "ok",
            ))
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
            Ok(admin_ok(serde_json::json!({ "job": job }), "ok"))
        }
    }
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
