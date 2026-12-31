//! Devices, Device Groups, Sessions, Audit Views, Telemetry, Peers & LAN-only WebRTC ICE/Signaling.
//! Explicitly excludes legacy static-password endpoints (`control-password`, `auto-password`, `derive-password`).

use super::{
    admin_ok, require_machine_for_device, require_perm, require_webrtc_peer_token,
    validate_safe_device_code,
};
use crate::error::AppError;
use crate::modules::audit::{AuditQueryFilter, query_audit_logs, record_audit_event_ex};
use crate::security::RequireAuth;
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::DeviceGroupRecord;
use axum::{
    Json,
    extract::{
        Path, Query, State, WebSocketUpgrade,
        ws::{Message, WebSocket},
    },
    http::HeaderMap,
    response::IntoResponse,
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::Utc;
use futures_util::{SinkExt, StreamExt};
use hmac::{Hmac, Mac};
use serde::Deserialize;
use sha1::Sha1;
use shared_protocol::auth::{AuditCategory, AuditOutcome, AuditSeverity, Permission};
use sqlx::Row;
use std::collections::HashMap;
use tokio::sync::mpsc;
use uuid::Uuid;

#[derive(Debug, Default, Deserialize)]
pub struct ListDevicesQuery {
    pub q: Option<String>,
    pub online: Option<bool>,
    pub vip: Option<bool>,
    pub group_guid: Option<String>,
    pub page: Option<usize>,
    pub page_size: Option<usize>,
}

pub async fn list_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListDevicesQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let page = query.page.unwrap_or(1).max(1);
    let page_size = query.page_size.unwrap_or(50).clamp(1, 200);
    let needle = query.q.as_deref().unwrap_or("").trim().to_ascii_lowercase();

    let (items, total) = match &state.store {
        DataStore::Memory(mem) => {
            let all = mem.list_managed_devices().await;
            let ops = mem.it_ops.read().await;
            let mut filtered: Vec<serde_json::Value> = all
                .into_iter()
                .filter(|d| {
                    if let Some(online) = query.online
                        && (d.is_online || state.agent_hub.is_connected(&d.device_code)) != online
                    {
                        return false;
                    }
                    if let Some(vip) = query.vip
                        && d.is_vip != vip
                    {
                        return false;
                    }
                    if let Some(ref g) = query.group_guid
                        && !g.trim().is_empty()
                        && !ops
                            .device_group_members
                            .contains(&(g.trim().to_string(), d.device_code.clone()))
                    {
                        return false;
                    }
                    needle.is_empty()
                        || d.device_code.to_ascii_lowercase().contains(&needle)
                        || d.hostname.to_ascii_lowercase().contains(&needle)
                        || d.note.to_ascii_lowercase().contains(&needle)
                        || d.ip_address.to_ascii_lowercase().contains(&needle)
                })
                .map(|mut d| {
                    if state.agent_hub.is_connected(&d.device_code) {
                        d.is_online = true;
                    }
                    serde_json::to_value(d).unwrap_or_default()
                })
                .collect();
            let total = filtered.len();
            let start = (page - 1) * page_size;
            let page_items = if start < total {
                filtered
                    .drain(start..(start + page_size).min(total))
                    .collect()
            } else {
                Vec::new()
            };
            (page_items, total as i64)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT device_code, machine_guid, hostname, os, cpu, memory, username,
                          agent_version, protocol_version, ip_address, note, is_online, is_vip,
                          disabled, hardware_info, network_info, last_seen_at, created_at, updated_at
                   FROM devices
                   ORDER BY device_code ASC"#,
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            let group_members: Vec<(String, String)> = if query.group_guid.is_some() {
                sqlx::query_as("SELECT group_guid, device_code FROM device_group_members")
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default()
            } else {
                Vec::new()
            };
            let mut filtered: Vec<serde_json::Value> = rows
                .into_iter()
                .filter_map(|r| {
                    let code: String = r.get("device_code");
                    let hostname: String = r.get("hostname");
                    let note: String = r.get("note");
                    let ip: String = r.get("ip_address");
                    let is_online: bool =
                        r.get::<bool, _>("is_online") || state.agent_hub.is_connected(&code);
                    let is_vip: bool = r.get("is_vip");
                    if let Some(o) = query.online
                        && is_online != o
                    {
                        return None;
                    }
                    if let Some(v) = query.vip
                        && is_vip != v
                    {
                        return None;
                    }
                    if let Some(ref g) = query.group_guid
                        && !g.trim().is_empty()
                        && !group_members
                            .iter()
                            .any(|(gg, dc)| gg == g.trim() && dc == &code)
                    {
                        return None;
                    }
                    if !needle.is_empty()
                        && !code.to_ascii_lowercase().contains(&needle)
                        && !hostname.to_ascii_lowercase().contains(&needle)
                        && !note.to_ascii_lowercase().contains(&needle)
                        && !ip.to_ascii_lowercase().contains(&needle)
                    {
                        return None;
                    }
                    Some(serde_json::json!({
                        "device_code": code,
                        "machine_guid": r.get::<String, _>("machine_guid"),
                        "hostname": hostname,
                        "os": r.get::<String, _>("os"),
                        "cpu": r.get::<String, _>("cpu"),
                        "memory": r.get::<String, _>("memory"),
                        "username": r.get::<String, _>("username"),
                        "agent_version": r.get::<String, _>("agent_version"),
                        "protocol_version": r.get::<String, _>("protocol_version"),
                        "ip_address": ip,
                        "note": note,
                        "is_online": is_online,
                        "is_vip": is_vip,
                        "disabled": r.get::<bool, _>("disabled"),
                        "hardware_info": r.get::<serde_json::Value, _>("hardware_info"),
                        "network_info": r.get::<serde_json::Value, _>("network_info"),
                        "last_seen_at": r.get::<Option<chrono::DateTime<Utc>>, _>("last_seen_at"),
                        "created_at": r.get::<chrono::DateTime<Utc>, _>("created_at"),
                        "updated_at": r.get::<chrono::DateTime<Utc>, _>("updated_at"),
                    }))
                })
                .collect();
            let total = filtered.len();
            let start = (page - 1) * page_size;
            let page_items = if start < total {
                filtered
                    .drain(start..(start + page_size).min(total))
                    .collect()
            } else {
                Vec::new()
            };
            (page_items, total as i64)
        }
    };

    Ok(admin_ok(
        serde_json::json!({
            "list": items,
            "total": total,
            "page": page,
            "page_size": page_size,
        }),
        "ok",
    ))
}

pub async fn device_versions(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let mut counts: HashMap<String, i64> = HashMap::new();
    match &state.store {
        DataStore::Memory(mem) => {
            for d in mem.list_managed_devices().await {
                let ver = if d.agent_version.is_empty() {
                    "unknown".to_string()
                } else {
                    d.agent_version
                };
                *counts.entry(ver).or_insert(0) += 1;
            }
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT COALESCE(NULLIF(agent_version, ''), 'unknown') AS ver, COUNT(*) AS cnt FROM devices GROUP BY ver",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            for r in rows {
                counts.insert(r.get("ver"), r.get("cnt"));
            }
        }
    }
    let mut list: Vec<serde_json::Value> = counts
        .into_iter()
        .map(|(version, count)| serde_json::json!({ "version": version, "count": count }))
        .collect();
    list.sort_by(|a, b| a["version"].as_str().cmp(&b["version"].as_str()));
    Ok(admin_ok(list, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct UpdateNoteRequest {
    #[serde(alias = "device_id", alias = "id")]
    pub device_code: Option<String>,
    pub note: String,
}

pub async fn update_note(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<UpdateNoteRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(req.device_code.as_deref().unwrap_or(""))?;
    do_update_note(&state, claims.sub, &code, &req.note).await
}

pub async fn update_note_by_path(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<String>,
    Json(req): Json<UpdateNoteRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(&id)?;
    do_update_note(&state, claims.sub, &code, &req.note).await
}

async fn do_update_note(
    state: &AppState,
    actor_id: Uuid,
    device_code: &str,
    note: &str,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(state, actor_id, Permission::DevicesControl).await?;
    match &state.store {
        DataStore::Memory(mem) => {
            mem.update_device_note(device_code, note.trim()).await?;
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE devices SET note = $1, updated_at = NOW() WHERE device_code = $2",
            )
            .bind(note.trim())
            .bind(device_code)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("device not found".to_string()));
            }
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "device_code": device_code, "note": note.trim() }),
        "note updated",
    ))
}

#[derive(Debug, Deserialize)]
pub struct BulkDeviceCodesRequest {
    #[serde(default, alias = "device_ids", alias = "ids")]
    pub device_codes: Vec<String>,
}

pub async fn enable_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkDeviceCodesRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    set_devices_disabled(&state, claims.sub, claims.dev, &req.device_codes, false).await
}

pub async fn disable_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkDeviceCodesRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    set_devices_disabled(&state, claims.sub, claims.dev, &req.device_codes, true).await
}

async fn set_devices_disabled(
    state: &AppState,
    actor_id: Uuid,
    actor_dev: Uuid,
    codes: &[String],
    disabled: bool,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(state, actor_id, Permission::DevicesControl).await?;
    let mut updated = 0usize;
    for raw in codes {
        let code = validate_safe_device_code(raw)?;
        match &state.store {
            DataStore::Memory(mem) => {
                if mem.set_device_disabled(&code, disabled).await.is_ok() {
                    updated += 1;
                }
            }
            DataStore::Postgres(pool) => {
                let res = sqlx::query(
                    "UPDATE devices SET disabled = $1, updated_at = NOW() WHERE device_code = $2",
                )
                .bind(disabled)
                .bind(&code)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
                updated += res.rows_affected() as usize;
            }
        }
    }
    let _ = record_audit_event_ex(
        &state.store,
        Some(actor_id),
        Some(actor_dev),
        if disabled {
            "remote.devices_disabled"
        } else {
            "remote.devices_enabled"
        },
        AuditCategory::Remote,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "device_codes": codes, "updated": updated }),
    )
    .await;
    Ok(admin_ok(serde_json::json!({ "updated": updated }), "ok"))
}

pub async fn delete_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkDeviceCodesRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesControl).await?;
    let mut deleted = 0usize;
    for raw in &req.device_codes {
        let code = validate_safe_device_code(raw)?;
        match &state.store {
            DataStore::Memory(mem) => {
                if mem.delete_managed_device(&code).await {
                    deleted += 1;
                }
            }
            DataStore::Postgres(pool) => {
                let res = sqlx::query("DELETE FROM devices WHERE device_code = $1")
                    .bind(&code)
                    .execute(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
                deleted += res.rows_affected() as usize;
            }
        }
    }
    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.devices_deleted",
        AuditCategory::Remote,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "device_codes": req.device_codes, "deleted": deleted }),
    )
    .await;
    Ok(admin_ok(serde_json::json!({ "deleted": deleted }), "ok"))
}

pub async fn get_vip_access(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<String>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let code = validate_safe_device_code(&id)?;
    let (is_vip, user_uuids) = match &state.store {
        DataStore::Memory(mem) => {
            let dev = mem
                .get_managed_device(&code)
                .await
                .ok_or_else(|| AppError::NotFound("device not found".to_string()))?;
            (dev.is_vip, mem.list_device_vip_allowlist(&code).await)
        }
        DataStore::Postgres(pool) => {
            let is_vip: bool =
                sqlx::query_scalar("SELECT is_vip FROM devices WHERE device_code = $1")
                    .bind(&code)
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?
                    .ok_or_else(|| AppError::NotFound("device not found".to_string()))?;
            let ids: Vec<Uuid> = sqlx::query_scalar(
                "SELECT user_id FROM device_admin_access WHERE device_code = $1",
            )
            .bind(&code)
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            (is_vip, ids)
        }
    };
    let dir = super::user_ref::load_user_directory(&state.store).await?;
    let mut user_ids: Vec<i64> = Vec::new();
    let mut selected_users: Vec<serde_json::Value> = Vec::new();
    for uid in &user_uuids {
        if let Some(entry) = dir.get(uid) {
            if entry.web_id > 0 {
                user_ids.push(entry.web_id);
            }
            selected_users.push(entry.to_webadmin_json());
        }
    }
    Ok(admin_ok(
        serde_json::json!({
            "device_code": code,
            "is_vip": is_vip,
            "user_ids": user_ids,
            "user_uuids": user_uuids,
            "selected_users": selected_users,
        }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct SetVipAccessBody {
    pub is_vip: Option<bool>,
    #[serde(default)]
    pub user_ids: Vec<super::user_ref::UserRef>,
}

pub async fn set_vip_access(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Path(id): Path<String>,
    Json(req): Json<SetVipAccessBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesVipOverride).await?;
    let code = validate_safe_device_code(&id)?;
    let dir = super::user_ref::load_user_directory(&state.store).await?;
    let mut resolved_uuids: Vec<Uuid> = Vec::new();
    for user_ref in &req.user_ids {
        if user_ref.is_zero() {
            continue;
        }
        let entry = super::user_ref::find_in_directory(&dir, user_ref)
            .ok_or_else(|| AppError::BadRequest("Tài khoản nhân viên không tồn tại".to_string()))?;
        if !resolved_uuids.contains(&entry.uuid) {
            resolved_uuids.push(entry.uuid);
        }
    }
    match &state.store {
        DataStore::Memory(mem) => {
            if let Some(is_vip) = req.is_vip {
                mem.set_device_vip(&code, is_vip).await?;
            }
            mem.replace_device_vip_allowlist(&code, &resolved_uuids)
                .await?;
        }
        DataStore::Postgres(pool) => {
            if let Some(is_vip) = req.is_vip {
                let res = sqlx::query(
                    "UPDATE devices SET is_vip = $1, updated_at = NOW() WHERE device_code = $2",
                )
                .bind(is_vip)
                .bind(&code)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
                if res.rows_affected() == 0 {
                    return Err(AppError::NotFound("device not found".to_string()));
                }
            }
            sqlx::query("DELETE FROM device_admin_access WHERE device_code = $1")
                .bind(&code)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
            for uid in &resolved_uuids {
                sqlx::query(
                    "INSERT INTO device_admin_access (device_code, user_id, granted_by) VALUES ($1, $2, $3)",
                )
                .bind(&code)
                .bind(uid)
                .bind(claims.sub)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
            }
        }
    }
    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.vip_access_updated",
        AuditCategory::Remote,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "device",
        None,
        serde_json::json!({ "device_code": code, "is_vip": req.is_vip, "user_ids": resolved_uuids }),
    )
    .await;
    Ok(admin_ok(
        serde_json::json!({ "device_code": code, "user_ids": resolved_uuids }),
        "vip access updated",
    ))
}

#[derive(Debug, Deserialize)]
pub struct AssignGroupRequest {
    pub group_guid: String,
    #[serde(default, alias = "device_ids")]
    pub device_codes: Vec<String>,
}

pub async fn assign_group(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<AssignGroupRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DeviceGroupsManage).await?;
    let group_guid = req.group_guid.trim().to_string();
    if group_guid.is_empty() {
        return Err(AppError::BadRequest("group_guid is required".to_string()));
    }
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            if !ops.device_groups.contains_key(&group_guid) {
                return Err(AppError::NotFound("device group not found".to_string()));
            }
            for raw in &req.device_codes {
                let code = validate_safe_device_code(raw)?;
                ops.device_group_members.insert((group_guid.clone(), code));
            }
        }
        DataStore::Postgres(pool) => {
            for raw in &req.device_codes {
                let code = validate_safe_device_code(raw)?;
                sqlx::query(
                    "INSERT INTO device_group_members (group_guid, device_code) VALUES ($1, $2) ON CONFLICT DO NOTHING",
                )
                .bind(&group_guid)
                .bind(&code)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
            }
        }
    }
    Ok(admin_ok(
        serde_json::json!({ "group_guid": group_guid, "assigned": req.device_codes.len() }),
        "ok",
    ))
}

pub async fn list_device_groups(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let list = fetch_device_groups(&state.store).await?;
    Ok(admin_ok(list, "ok"))
}

pub async fn accessible_device_groups(
    State(state): State<AppState>,
    RequireAuth(_claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    let list = fetch_device_groups(&state.store).await?;
    Ok(admin_ok(list, "ok"))
}

async fn fetch_device_groups(store: &DataStore) -> Result<Vec<DeviceGroupRecord>, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            let mut list: Vec<DeviceGroupRecord> = ops.device_groups.values().cloned().collect();
            list.sort_by(|a, b| a.name.cmp(&b.name));
            Ok(list)
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, guid, name, owner_user_id, department_id, created_at, updated_at FROM device_groups ORDER BY name ASC",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(rows
                .into_iter()
                .map(|r| DeviceGroupRecord {
                    id: r.get("id"),
                    guid: r.get("guid"),
                    name: r.get("name"),
                    owner_user_id: r.get("owner_user_id"),
                    department_id: r.get("department_id"),
                    created_at: r.get("created_at"),
                    updated_at: r.get("updated_at"),
                })
                .collect())
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct DeviceGroupUpsertRequest {
    pub guid: Option<String>,
    pub name: Option<String>,
    pub department_id: Option<Uuid>,
}

pub async fn add_device_group(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DeviceGroupUpsertRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DeviceGroupsManage).await?;
    let name = req.name.unwrap_or_default().trim().to_string();
    if name.is_empty() {
        return Err(AppError::BadRequest("name is required".to_string()));
    }
    let guid = req
        .guid
        .filter(|g| !g.trim().is_empty())
        .unwrap_or_else(|| Uuid::now_v7().to_string());
    let now = Utc::now();
    let rec = match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let id = ops.alloc_id();
            let rec = DeviceGroupRecord {
                id,
                guid: guid.clone(),
                name,
                owner_user_id: Some(claims.sub),
                department_id: req.department_id,
                created_at: now,
                updated_at: now,
            };
            ops.device_groups.insert(guid, rec.clone());
            rec
        }
        DataStore::Postgres(pool) => {
            let id: i64 = sqlx::query_scalar(
                "INSERT INTO device_groups (guid, name, owner_user_id, department_id, created_at, updated_at) VALUES ($1, $2, $3, $4, $5, $5) RETURNING id",
            )
            .bind(&guid)
            .bind(&name)
            .bind(claims.sub)
            .bind(req.department_id)
            .bind(now)
            .fetch_one(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            DeviceGroupRecord {
                id,
                guid,
                name,
                owner_user_id: Some(claims.sub),
                department_id: req.department_id,
                created_at: now,
                updated_at: now,
            }
        }
    };
    Ok(admin_ok(rec, "device group created"))
}

pub async fn edit_device_group(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DeviceGroupUpsertRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DeviceGroupsManage).await?;
    let guid = req.guid.unwrap_or_default().trim().to_string();
    let name = req.name.unwrap_or_default().trim().to_string();
    if guid.is_empty() || name.is_empty() {
        return Err(AppError::BadRequest(
            "guid and name are required".to_string(),
        ));
    }
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            let rec = ops
                .device_groups
                .get_mut(&guid)
                .ok_or_else(|| AppError::NotFound("device group not found".to_string()))?;
            rec.name = name;
            rec.updated_at = Utc::now();
            Ok(admin_ok(rec.clone(), "device group updated"))
        }
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE device_groups SET name = $1, updated_at = NOW() WHERE guid = $2",
            )
            .bind(&name)
            .bind(&guid)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            if res.rows_affected() == 0 {
                return Err(AppError::NotFound("device group not found".to_string()));
            }
            Ok(admin_ok(
                serde_json::json!({ "guid": guid, "name": name }),
                "device group updated",
            ))
        }
    }
}

pub async fn delete_device_group(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<DeviceGroupUpsertRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DeviceGroupsManage).await?;
    let guid = req.guid.unwrap_or_default().trim().to_string();
    if guid.is_empty() {
        return Err(AppError::BadRequest("guid is required".to_string()));
    }
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.device_groups.remove(&guid);
            ops.device_group_members.retain(|(g, _)| g != &guid);
        }
        DataStore::Postgres(pool) => {
            sqlx::query("DELETE FROM device_groups WHERE guid = $1")
                .bind(&guid)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "guid": guid }), "deleted"))
}

pub async fn peers_online(
    State(state): State<AppState>,
    RequireAuth(_claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    let mut online: std::collections::BTreeSet<String> =
        state.agent_hub.online_device_codes().into_iter().collect();
    match &state.store {
        DataStore::Memory(mem) => {
            for d in mem.list_managed_devices().await {
                if d.is_online {
                    online.insert(d.device_code);
                }
            }
        }
        DataStore::Postgres(pool) => {
            let codes: Vec<String> =
                sqlx::query_scalar("SELECT device_code FROM devices WHERE is_online = TRUE")
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
            online.extend(codes);
        }
    }
    let list: Vec<String> = online.into_iter().collect();
    Ok(admin_ok(list, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct SysinfoRequest {
    #[serde(alias = "id", alias = "device_id")]
    pub device_code: Option<String>,
    pub hostname: Option<String>,
    pub os: Option<String>,
    pub cpu: Option<String>,
    pub memory: Option<String>,
    pub username: Option<String>,
    pub version: Option<String>,
    pub ip_address: Option<String>,
    pub hardware_info: Option<serde_json::Value>,
    pub network_info: Option<serde_json::Value>,
}

pub async fn report_sysinfo(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<SysinfoRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(req.device_code.as_deref().unwrap_or(""))?;
    require_machine_for_device(&state, &headers, None, &code)?;
    match &state.store {
        DataStore::Memory(mem) => {
            mem.update_device_telemetry(
                &code,
                req.hostname.as_deref(),
                req.os.as_deref(),
                req.cpu.as_deref(),
                req.memory.as_deref(),
                req.username.as_deref(),
                req.version.as_deref(),
                req.ip_address.as_deref(),
                req.hardware_info,
                req.network_info,
            )
            .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO devices (device_code, hostname, os, cpu, memory, username, agent_version, ip_address, hardware_info, network_info, is_online, last_seen_at, updated_at)
                   VALUES ($1, COALESCE($2,''), COALESCE($3,''), COALESCE($4,''), COALESCE($5,''), COALESCE($6,''), COALESCE($7,''), COALESCE($8,''), COALESCE($9,'{}'::jsonb), COALESCE($10,'{}'::jsonb), TRUE, NOW(), NOW())
                   ON CONFLICT (device_code) DO UPDATE SET
                       hostname = COALESCE($2, devices.hostname),
                       os = COALESCE($3, devices.os),
                       cpu = COALESCE($4, devices.cpu),
                       memory = COALESCE($5, devices.memory),
                       username = COALESCE($6, devices.username),
                       agent_version = COALESCE($7, devices.agent_version),
                       ip_address = COALESCE($8, devices.ip_address),
                       hardware_info = COALESCE($9, devices.hardware_info),
                       network_info = COALESCE($10, devices.network_info),
                       is_online = TRUE,
                       last_seen_at = NOW(),
                       updated_at = NOW()"#,
            )
            .bind(&code)
            .bind(req.hostname.as_deref())
            .bind(req.os.as_deref())
            .bind(req.cpu.as_deref())
            .bind(req.memory.as_deref())
            .bind(req.username.as_deref())
            .bind(req.version.as_deref())
            .bind(req.ip_address.as_deref())
            .bind(req.hardware_info)
            .bind(req.network_info)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(serde_json::json!({ "device_code": code }), "ok"))
}

pub async fn report_heartbeat(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<SysinfoRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    report_sysinfo(State(state), headers, Json(req)).await
}

pub async fn list_sessions(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SessionsView).await?;
    let items: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => mem
            .list_remote_sessions()
            .await
            .into_iter()
            .map(|s| serde_json::to_value(s).unwrap_or_default())
            .collect(),
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, session_code, actor_user_id, target_device_code, active_target_user_id, mode, is_vip_target, support_ticket_id, status, started_at, ended_at, duration_seconds FROM remote_sessions ORDER BY started_at DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| {
                    serde_json::json!({
                        "id": r.get::<Uuid, _>("id"),
                        "session_code": r.get::<String, _>("session_code"),
                        "actor_user_id": r.get::<Uuid, _>("actor_user_id"),
                        "target_device_code": r.get::<String, _>("target_device_code"),
                        "active_target_user_id": r.get::<Option<Uuid>, _>("active_target_user_id"),
                        "mode": r.get::<String, _>("mode"),
                        "is_vip_target": r.get::<bool, _>("is_vip_target"),
                        "support_ticket_id": r.get::<Option<i64>, _>("support_ticket_id"),
                        "status": r.get::<String, _>("status"),
                        "started_at": r.get::<chrono::DateTime<Utc>, _>("started_at"),
                        "ended_at": r.get::<Option<chrono::DateTime<Utc>>, _>("ended_at"),
                        "duration_seconds": r.get::<i32, _>("duration_seconds"),
                    })
                })
                .collect()
        }
    };
    Ok(admin_ok(
        serde_json::json!({ "list": items, "total": items.len() }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct KillSessionRequest {
    pub session_id: Uuid,
}

pub async fn kill_session(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<KillSessionRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesControl).await?;
    let ended = match &state.store {
        DataStore::Memory(mem) => mem.end_remote_session(req.session_id).await.is_some(),
        DataStore::Postgres(pool) => {
            let res = sqlx::query(
                "UPDATE remote_sessions SET status = 'ended', ended_at = NOW(), duration_seconds = GREATEST(0, EXTRACT(EPOCH FROM (NOW() - started_at))::int) WHERE id = $1",
            )
            .bind(req.session_id)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            res.rows_affected() > 0
        }
    };
    if !ended {
        return Err(AppError::NotFound("session not found".to_string()));
    }
    let _ = record_audit_event_ex(
        &state.store,
        Some(claims.sub),
        Some(claims.dev),
        "remote.session_killed",
        AuditCategory::Remote,
        AuditSeverity::Warning,
        AuditOutcome::Success,
        "remote_session",
        Some(req.session_id),
        serde_json::json!({}),
    )
    .await;
    Ok(admin_ok(
        serde_json::json!({ "session_id": req.session_id, "status": "ended" }),
        "session terminated",
    ))
}

pub async fn admin_audit_list(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ViewAuditLogs).await?;
    let page = query_audit_logs(
        &state.store,
        &AuditQueryFilter {
            limit: 100,
            ..Default::default()
        },
    )
    .await?;
    Ok(admin_ok(page, "ok"))
}

pub async fn admin_file_transfer_list(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::ViewAuditLogs).await?;
    let list: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.file_transfer_logs
                .iter()
                .rev()
                .take(200)
                .map(|r| serde_json::to_value(r).unwrap_or_default())
                .collect()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                "SELECT id, remote_session_id, actor_user_id, device_code, direction, is_file, path, size_bytes, info, created_at FROM file_transfer_logs ORDER BY created_at DESC LIMIT 200",
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| {
                    serde_json::json!({
                        "id": r.get::<i64, _>("id"),
                        "remote_session_id": r.get::<Option<Uuid>, _>("remote_session_id"),
                        "actor_user_id": r.get::<Option<Uuid>, _>("actor_user_id"),
                        "device_code": r.get::<String, _>("device_code"),
                        "direction": r.get::<String, _>("direction"),
                        "is_file": r.get::<bool, _>("is_file"),
                        "path": r.get::<String, _>("path"),
                        "size_bytes": r.get::<i64, _>("size_bytes"),
                        "info": r.get::<String, _>("info"),
                        "created_at": r.get::<chrono::DateTime<Utc>, _>("created_at"),
                    })
                })
                .collect()
        }
    };
    Ok(admin_ok(
        serde_json::json!({ "list": list, "total": list.len() }),
        "ok",
    ))
}

/// Returns LAN-only Coturn ICE servers with ephemeral HMAC-SHA1 credentials.
/// Zero public Internet STUN/TURN servers are ever returned.
pub async fn webrtc_ice_servers(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    let mut ice_servers = Vec::new();
    if let Some(ref turn_url) = state.config.turn_url
        && !turn_url.trim().is_empty()
    {
        let expiry = Utc::now().timestamp() + 3600;
        let username = format!("{expiry}:{}", claims.sub);
        let credential = if let Some(ref secret) = state.config.turn_shared_secret {
            let mut mac = Hmac::<Sha1>::new_from_slice(secret.as_bytes())
                .map_err(|e| AppError::Internal(e.to_string()))?;
            mac.update(username.as_bytes());
            STANDARD.encode(mac.finalize().into_bytes())
        } else {
            String::new()
        };
        ice_servers.push(serde_json::json!({
            "urls": [turn_url.trim()],
            "username": username,
            "credential": credential,
        }));
    }
    Ok(admin_ok(
        serde_json::json!({ "ice_servers": ice_servers, "lan_only": true }),
        "ok",
    ))
}

#[derive(Debug, Deserialize)]
pub struct WebRtcSignalQuery {
    pub peer_id: String,
    pub token: Option<String>,
}

pub async fn webrtc_signal_ws(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<WebRtcSignalQuery>,
) -> Result<impl IntoResponse, AppError> {
    let peer_id = validate_safe_device_code(&query.peer_id)?;
    require_webrtc_peer_token(&state, &headers, query.token.as_deref(), &peer_id)?;
    Ok(ws.on_upgrade(move |socket| handle_webrtc_signal(socket, state, peer_id)))
}

async fn handle_webrtc_signal(socket: WebSocket, state: AppState, peer_id: String) {
    let (mut sink, mut stream) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();
    state.agent_hub.register_webrtc_peer(peer_id.clone(), tx);

    let send_task = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if sink.send(Message::Text(msg.into())).await.is_err() {
                break;
            }
        }
    });

    while let Some(Ok(Message::Text(text))) = stream.next().await {
        if let Ok(val) = serde_json::from_str::<serde_json::Value>(&text)
            && let Some(target) = val.get("target").and_then(|v| v.as_str())
        {
            state
                .agent_hub
                .forward_webrtc_signal(target, text.to_string());
        }
    }

    state.agent_hub.unregister_webrtc_peer(&peer_id);
    send_task.abort();
}
