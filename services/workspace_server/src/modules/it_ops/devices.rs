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
use shared_protocol::auth::{
    AuditCategory, AuditOutcome, AuditSeverity, Permission, can_control_device,
};
use sqlx::Row;
use std::collections::HashMap;
use tokio::sync::mpsc;
use uuid::Uuid;

#[derive(Debug, Default, Deserialize)]
pub struct ListDevicesQuery {
    pub q: Option<String>,
    pub keyword: Option<String>,
    pub online: Option<String>,
    pub is_online: Option<String>,
    pub status: Option<String>,
    pub vip: Option<String>,
    pub group_guid: Option<String>,
    pub version: Option<String>,
    pub protocol_version: Option<String>,
    pub sort_by: Option<String>,
    pub order: Option<String>,
    pub page: Option<usize>,
    pub current: Option<usize>,
    pub page_size: Option<usize>,
    pub size: Option<usize>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DeviceStatusFilter {
    Online,
    Offline,
    Disabled,
    Enabled,
}

fn parse_opt_bool_filter(raw: Option<&str>, field: &str) -> Result<Option<bool>, AppError> {
    let Some(val) = raw.map(str::trim) else {
        return Ok(None);
    };
    match val.to_ascii_lowercase().as_str() {
        "" | "all" => Ok(None),
        "true" | "1" => Ok(Some(true)),
        "false" | "0" => Ok(Some(false)),
        _ => Err(AppError::BadRequest(format!("invalid {field} filter"))),
    }
}

fn parse_vip_filter(raw: Option<&str>) -> Result<Option<bool>, AppError> {
    let Some(val) = raw.map(str::trim) else {
        return Ok(None);
    };
    match val.to_ascii_lowercase().as_str() {
        "" | "all" => Ok(None),
        "vip" | "true" | "1" => Ok(Some(true)),
        "normal" | "false" | "0" => Ok(Some(false)),
        _ => Err(AppError::BadRequest("invalid vip filter".to_string())),
    }
}

fn parse_status_filter(raw: Option<&str>) -> Result<Option<DeviceStatusFilter>, AppError> {
    let Some(val) = raw.map(str::trim) else {
        return Ok(None);
    };
    match val.to_ascii_lowercase().as_str() {
        "" | "all" => Ok(None),
        "online" | "1" => Ok(Some(DeviceStatusFilter::Online)),
        "offline" | "0" => Ok(Some(DeviceStatusFilter::Offline)),
        "disabled" => Ok(Some(DeviceStatusFilter::Disabled)),
        "enabled" | "active" => Ok(Some(DeviceStatusFilter::Enabled)),
        _ => Err(AppError::BadRequest("invalid status filter".to_string())),
    }
}

struct DeviceListRow {
    id: i64,
    device_code: String,
    machine_guid: String,
    hostname: String,
    os: String,
    cpu: String,
    memory: String,
    username: String,
    agent_version: String,
    protocol_version: String,
    ip_address: String,
    note: String,
    is_online: bool,
    is_vip: bool,
    disabled: bool,
    is_accessible: bool,
    authorized_user_ids: Vec<i64>,
    hardware_info: serde_json::Value,
    network_info: serde_json::Value,
    last_seen_at: Option<chrono::DateTime<Utc>>,
    created_at: chrono::DateTime<Utc>,
    updated_at: chrono::DateTime<Utc>,
    group_guids: Vec<String>,
    group_guid: String,
    group_name: String,
}

impl DeviceListRow {
    fn sort_name(&self) -> String {
        let trimmed = self.hostname.trim();
        if trimmed.is_empty() {
            self.device_code.to_ascii_lowercase()
        } else {
            trimmed.to_ascii_lowercase()
        }
    }

    fn into_json(self) -> serde_json::Value {
        serde_json::json!({
            "id": self.id,
            "device_code": self.device_code,
            "machine_guid": self.machine_guid,
            "hostname": self.hostname,
            "os": self.os,
            "cpu": self.cpu,
            "memory": self.memory,
            "username": self.username,
            "agent_version": self.agent_version,
            "version": self.agent_version,
            "protocol_version": self.protocol_version,
            "ip_address": self.ip_address,
            "ip": self.ip_address,
            "note": self.note,
            "is_online": self.is_online,
            "is_vip": self.is_vip,
            "disabled": self.disabled,
            "is_accessible": self.is_accessible,
            "authorized_user_ids": self.authorized_user_ids,
            "hardware_info": self.hardware_info,
            "network_info": self.network_info,
            "last_seen_at": self.last_seen_at,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
            "group_guid": self.group_guid,
            "group_name": self.group_name,
        })
    }
}

fn synthetic_device_row_id(device_code: &str) -> i64 {
    if let Ok(n) = device_code.trim().parse::<i64>()
        && n > 0
    {
        return n;
    }
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in device_code.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    ((h & 0x7FFF_FFFF_FFFF_FFFF) as i64).max(1)
}

fn resolve_device_groups(
    device_code: &str,
    members_by_device: &HashMap<String, Vec<String>>,
    group_names: &HashMap<String, String>,
) -> (Vec<String>, String, String) {
    let mut guids = members_by_device
        .get(device_code)
        .cloned()
        .unwrap_or_default();
    guids.sort();
    guids.dedup();
    let group_guid = guids.first().cloned().unwrap_or_default();
    let group_name = if group_guid.is_empty() {
        String::new()
    } else {
        group_names.get(&group_guid).cloned().unwrap_or_default()
    };
    (guids, group_guid, group_name)
}

pub async fn list_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListDevicesQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let access = require_perm(&state, claims.sub, Permission::DevicesView).await?;
    let caller_perms = access.permissions_vec();
    let user_dir = super::user_ref::load_user_directory(&state.store)
        .await
        .unwrap_or_default();

    let online_filter = parse_opt_bool_filter(query.online.as_deref(), "online")?;
    let is_online_filter = parse_opt_bool_filter(query.is_online.as_deref(), "is_online")?;
    let status_filter = parse_status_filter(query.status.as_deref())?;
    let vip_filter = parse_vip_filter(query.vip.as_deref())?;

    let sort_by = query
        .sort_by
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    if !matches!(
        sort_by.as_str(),
        "" | "default"
            | "hostname"
            | "name"
            | "device_code"
            | "rustdesk_id"
            | "id"
            | "updated_at"
            | "created_at"
            | "status"
    ) {
        return Err(AppError::BadRequest(
            "invalid sort_by parameter".to_string(),
        ));
    }

    let order = query
        .order
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    if !matches!(order.as_str(), "" | "asc" | "desc") {
        return Err(AppError::BadRequest("invalid order parameter".to_string()));
    }

    let page = query.page.or(query.current).unwrap_or(1).max(1);
    let page_size = query.page_size.or(query.size).unwrap_or(50).clamp(1, 200);
    let needle = query
        .keyword
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| query.q.as_deref().map(str::trim))
        .unwrap_or("")
        .to_ascii_lowercase();
    let group_filter = query.group_guid.as_deref().unwrap_or("").trim();
    let version_filter = query.version.as_deref().unwrap_or("").trim();
    let proto_filter = query
        .protocol_version
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    let all_rows: Vec<DeviceListRow> = match &state.store {
        DataStore::Memory(mem) => {
            let all = mem.list_managed_devices().await;
            let ops = mem.it_ops.read().await;
            let group_names: HashMap<String, String> = ops
                .device_groups
                .iter()
                .map(|(guid, g)| (guid.clone(), g.name.clone()))
                .collect();
            let mut members_by_device: HashMap<String, Vec<String>> = HashMap::new();
            for (gg, dc) in &ops.device_group_members {
                members_by_device
                    .entry(dc.clone())
                    .or_default()
                    .push(gg.clone());
            }
            drop(ops);
            let mut rows = Vec::with_capacity(all.len());
            for d in all {
                let is_online = d.is_online || state.agent_hub.is_connected(&d.device_code);
                let (group_guids, group_guid, group_name) =
                    resolve_device_groups(&d.device_code, &members_by_device, &group_names);
                let allow_uuids = mem.list_device_vip_allowlist(&d.device_code).await;
                let in_allowlist = allow_uuids.contains(&claims.sub);
                let is_accessible = can_control_device(&caller_perms, d.is_vip, in_allowlist);
                let authorized_user_ids: Vec<i64> = allow_uuids
                    .iter()
                    .filter_map(|uid| user_dir.get(uid).map(|e| e.web_id).filter(|&id| id > 0))
                    .collect();
                rows.push(DeviceListRow {
                    id: synthetic_device_row_id(&d.device_code),
                    device_code: d.device_code,
                    machine_guid: d.machine_guid,
                    hostname: d.hostname,
                    os: d.os,
                    cpu: d.cpu,
                    memory: d.memory,
                    username: d.username,
                    agent_version: d.agent_version,
                    protocol_version: d.protocol_version,
                    ip_address: d.ip_address,
                    note: d.note,
                    is_online,
                    is_vip: d.is_vip,
                    disabled: d.disabled,
                    is_accessible,
                    authorized_user_ids,
                    hardware_info: d.hardware_info,
                    network_info: d.network_info,
                    last_seen_at: Some(d.last_seen_at),
                    created_at: d.created_at,
                    updated_at: d.updated_at,
                    group_guids,
                    group_guid,
                    group_name,
                });
            }
            rows
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT id, device_code, machine_guid, hostname, os, cpu, memory, username,
                          agent_version, protocol_version, ip_address, note, is_online, is_vip,
                          disabled, hardware_info, network_info, last_seen_at, created_at, updated_at
                   FROM devices
                   ORDER BY device_code ASC"#,
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            let groups: Vec<(String, String)> =
                sqlx::query_as("SELECT guid, name FROM device_groups")
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
            let group_names: HashMap<String, String> = groups.into_iter().collect();
            let group_members: Vec<(String, String)> =
                sqlx::query_as("SELECT group_guid, device_code FROM device_group_members")
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
            let mut members_by_device: HashMap<String, Vec<String>> = HashMap::new();
            for (gg, dc) in group_members {
                members_by_device.entry(dc).or_default().push(gg);
            }
            let vip_rows: Vec<(String, Uuid)> =
                sqlx::query_as("SELECT device_code, user_id FROM device_admin_access")
                    .fetch_all(pool)
                    .await
                    .unwrap_or_default();
            let mut vip_by_device: HashMap<String, Vec<Uuid>> = HashMap::new();
            for (dc, uid) in vip_rows {
                vip_by_device.entry(dc).or_default().push(uid);
            }
            rows.into_iter()
                .map(|r| {
                    let code: String = r.get("device_code");
                    let is_online: bool =
                        r.get::<bool, _>("is_online") || state.agent_hub.is_connected(&code);
                    let is_vip: bool = r.get("is_vip");
                    let (group_guids, group_guid, group_name) =
                        resolve_device_groups(&code, &members_by_device, &group_names);
                    let allow_uuids = vip_by_device.remove(&code).unwrap_or_default();
                    let in_allowlist = allow_uuids.contains(&claims.sub);
                    let is_accessible = can_control_device(&caller_perms, is_vip, in_allowlist);
                    let authorized_user_ids: Vec<i64> = allow_uuids
                        .iter()
                        .filter_map(|uid| user_dir.get(uid).map(|e| e.web_id).filter(|&id| id > 0))
                        .collect();
                    DeviceListRow {
                        id: r.get("id"),
                        device_code: code,
                        machine_guid: r.get("machine_guid"),
                        hostname: r.get("hostname"),
                        os: r.get("os"),
                        cpu: r.get("cpu"),
                        memory: r.get("memory"),
                        username: r.get("username"),
                        agent_version: r.get("agent_version"),
                        protocol_version: r.get("protocol_version"),
                        ip_address: r.get("ip_address"),
                        note: r.get("note"),
                        is_online,
                        is_vip,
                        disabled: r.get("disabled"),
                        is_accessible,
                        authorized_user_ids,
                        hardware_info: r.get("hardware_info"),
                        network_info: r.get("network_info"),
                        last_seen_at: r.get("last_seen_at"),
                        created_at: r.get("created_at"),
                        updated_at: r.get("updated_at"),
                        group_guids,
                        group_guid,
                        group_name,
                    }
                })
                .collect()
        }
    };

    let mut filtered: Vec<DeviceListRow> = all_rows
        .into_iter()
        .filter(|d| {
            if let Some(online) = online_filter
                && d.is_online != online
            {
                return false;
            }
            if let Some(online) = is_online_filter
                && d.is_online != online
            {
                return false;
            }
            if let Some(status) = status_filter {
                let matched = match status {
                    DeviceStatusFilter::Online => d.is_online,
                    DeviceStatusFilter::Offline => !d.is_online,
                    DeviceStatusFilter::Disabled => d.disabled,
                    DeviceStatusFilter::Enabled => !d.disabled,
                };
                if !matched {
                    return false;
                }
            }
            if let Some(vip) = vip_filter
                && d.is_vip != vip
            {
                return false;
            }
            if !group_filter.is_empty() {
                if matches!(group_filter, "null" | "unassigned") {
                    if !d.group_guids.is_empty() {
                        return false;
                    }
                } else if !d.group_guids.iter().any(|g| g == group_filter) {
                    return false;
                }
            }
            if !version_filter.is_empty() {
                if matches!(version_filter, "unknown" | "empty") {
                    if !d.agent_version.trim().is_empty() {
                        return false;
                    }
                } else if d.agent_version.trim() != version_filter {
                    return false;
                }
            }
            if !proto_filter.is_empty() {
                let row_proto = d.protocol_version.trim().to_ascii_lowercase();
                let matches_proto = row_proto == proto_filter
                    || (proto_filter == "v2-cleanroom" && row_proto == "v2-workspace");
                if !matches_proto {
                    return false;
                }
            }
            needle.is_empty()
                || d.device_code.to_ascii_lowercase().contains(&needle)
                || d.hostname.to_ascii_lowercase().contains(&needle)
                || d.username.to_ascii_lowercase().contains(&needle)
                || d.note.to_ascii_lowercase().contains(&needle)
                || d.ip_address.to_ascii_lowercase().contains(&needle)
        })
        .collect();

    if sort_by.is_empty() || sort_by == "default" {
        filtered.sort_by(|a, b| {
            b.is_online
                .cmp(&a.is_online)
                .then_with(|| a.sort_name().cmp(&b.sort_name()))
                .then_with(|| a.device_code.cmp(&b.device_code))
        });
    } else {
        let is_desc = match order.as_str() {
            "desc" => true,
            "asc" => false,
            _ => matches!(sort_by.as_str(), "updated_at" | "created_at" | "status"),
        };
        filtered.sort_by(|a, b| {
            let cmp = match sort_by.as_str() {
                "hostname" | "name" => a.sort_name().cmp(&b.sort_name()),
                "device_code" | "rustdesk_id" | "id" => a.device_code.cmp(&b.device_code),
                "updated_at" => a.updated_at.cmp(&b.updated_at),
                "created_at" => a.created_at.cmp(&b.created_at),
                "status" => a.is_online.cmp(&b.is_online),
                _ => std::cmp::Ordering::Equal,
            };
            let ordered = if is_desc { cmp.reverse() } else { cmp };
            ordered.then_with(|| a.device_code.cmp(&b.device_code))
        });
    }

    let total = filtered.len() as i64;
    let start = (page - 1) * page_size;
    let items: Vec<serde_json::Value> = if start < filtered.len() {
        let end = (start + page_size).min(filtered.len());
        filtered
            .drain(start..end)
            .map(DeviceListRow::into_json)
            .collect()
    } else {
        Vec::new()
    };

    Ok(admin_ok(
        serde_json::json!({
            "list": items,
            "total": total,
            "page": page,
            "page_size": page_size,
            "current": page,
            "size": page_size,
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
    pub id: Option<serde_json::Value>,
    pub device_code: Option<String>,
}

async fn resolve_target_device_codes(
    state: &AppState,
    req: &BulkDeviceCodesRequest,
) -> Result<Vec<String>, AppError> {
    let mut out = Vec::new();
    for raw in &req.device_codes {
        out.push(validate_safe_device_code(raw)?);
    }
    if let Some(ref dc) = req.device_code
        && !dc.trim().is_empty()
    {
        out.push(validate_safe_device_code(dc)?);
    }
    if let Some(ref id_val) = req.id {
        match id_val {
            serde_json::Value::Number(n) => {
                if let Some(num) = n.as_i64() {
                    let resolved = match &state.store {
                        DataStore::Memory(mem) => mem
                            .list_managed_devices()
                            .await
                            .into_iter()
                            .find(|d| synthetic_device_row_id(&d.device_code) == num)
                            .map(|d| d.device_code),
                        DataStore::Postgres(pool) => sqlx::query_scalar::<_, String>(
                            "SELECT device_code FROM devices WHERE id = $1",
                        )
                        .bind(num)
                        .fetch_optional(pool)
                        .await
                        .ok()
                        .flatten(),
                    };
                    if let Some(code) = resolved {
                        out.push(code);
                    } else {
                        let as_str = num.to_string();
                        if validate_safe_device_code(&as_str).is_ok() {
                            out.push(as_str);
                        }
                    }
                }
            }
            serde_json::Value::String(s) if !s.trim().is_empty() => {
                out.push(validate_safe_device_code(s)?);
            }
            _ => {}
        }
    }
    out.sort();
    out.dedup();
    Ok(out)
}

pub async fn enable_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkDeviceCodesRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let codes = resolve_target_device_codes(&state, &req).await?;
    set_devices_disabled(&state, claims.sub, claims.dev, &codes, false).await
}

pub async fn disable_devices(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<BulkDeviceCodesRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let codes = resolve_target_device_codes(&state, &req).await?;
    set_devices_disabled(&state, claims.sub, claims.dev, &codes, true).await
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
    require_perm(&state, claims.sub, Permission::DevicesVipManage).await?;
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

fn normalize_json_telemetry(raw: Option<serde_json::Value>) -> Option<serde_json::Value> {
    let val = raw?;
    let parsed = match val {
        serde_json::Value::String(s) => {
            let trimmed = s.trim();
            if trimmed.is_empty() {
                return None;
            }
            serde_json::from_str::<serde_json::Value>(trimmed).ok()?
        }
        other => other,
    };
    match &parsed {
        serde_json::Value::Null => None,
        serde_json::Value::Object(map) if map.is_empty() => None,
        serde_json::Value::Array(arr) if arr.is_empty() => None,
        _ => Some(parsed),
    }
}

fn extract_primary_ipv4_from_network_info(net: &serde_json::Value) -> Option<String> {
    let arr = net.as_array()?;
    for iface in arr {
        if let Some(ips) = iface.get("ips").and_then(|v| v.as_array()) {
            for ip in ips {
                let s = ip.as_str().map(str::trim).unwrap_or("");
                if !s.is_empty()
                    && !s.contains(':')
                    && !s.starts_with("127.")
                    && !s.starts_with("169.254.")
                {
                    return Some(s.to_string());
                }
            }
        }
    }
    None
}

fn extract_client_lan_ip(headers: &HeaderMap) -> Option<String> {
    let raw = headers
        .get("x-real-ip")
        .or_else(|| headers.get("x-forwarded-for"))
        .and_then(|v| v.to_str().ok())?;
    let first = raw.split(',').next()?.trim();
    let parsed: std::net::IpAddr = first.parse().ok()?;
    if parsed.is_loopback() || parsed.is_unspecified() {
        return None;
    }
    if let std::net::IpAddr::V4(v4) = parsed {
        let o = v4.octets();
        if o[0] == 169 && o[1] == 254 {
            return None;
        }
    }
    Some(parsed.to_string())
}

pub async fn report_sysinfo(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<SysinfoRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    let code = validate_safe_device_code(req.device_code.as_deref().unwrap_or(""))?;
    require_machine_for_device(&state, &headers, None, &code)?;

    let hw_info = normalize_json_telemetry(req.hardware_info);
    let net_info = normalize_json_telemetry(req.network_info);

    let resolved_ip = req
        .ip_address
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| {
            net_info
                .as_ref()
                .and_then(extract_primary_ipv4_from_network_info)
        })
        .or_else(|| extract_client_lan_ip(&headers));

    let hostname = req
        .hostname
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let os = req.os.as_deref().map(str::trim).filter(|s| !s.is_empty());
    let cpu = req.cpu.as_deref().map(str::trim).filter(|s| !s.is_empty());
    let memory = req
        .memory
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let username = req
        .username
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let version = req
        .version
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    match &state.store {
        DataStore::Memory(mem) => {
            mem.update_device_telemetry(
                &code,
                hostname,
                os,
                cpu,
                memory,
                username,
                version,
                resolved_ip.as_deref(),
                hw_info,
                net_info,
            )
            .await;
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO devices (device_code, hostname, os, cpu, memory, username, agent_version, ip_address, hardware_info, network_info, is_online, last_seen_at, updated_at)
                   VALUES ($1, COALESCE($2,''), COALESCE($3,''), COALESCE($4,''), COALESCE($5,''), COALESCE($6,''), COALESCE($7,''), COALESCE($8,''), COALESCE($9,'{}'::jsonb), COALESCE($10,'[]'::jsonb), TRUE, NOW(), NOW())
                   ON CONFLICT (device_code) DO UPDATE SET
                       hostname = COALESCE(NULLIF($2, ''), devices.hostname),
                       os = COALESCE(NULLIF($3, ''), devices.os),
                       cpu = COALESCE(NULLIF($4, ''), devices.cpu),
                       memory = COALESCE(NULLIF($5, ''), devices.memory),
                       username = COALESCE(NULLIF($6, ''), devices.username),
                       agent_version = COALESCE(NULLIF($7, ''), devices.agent_version),
                       ip_address = COALESCE(NULLIF($8, ''), devices.ip_address),
                       hardware_info = COALESCE($9, devices.hardware_info),
                       network_info = COALESCE($10, devices.network_info),
                       is_online = TRUE,
                       last_seen_at = NOW(),
                       updated_at = NOW()"#,
            )
            .bind(&code)
            .bind(hostname)
            .bind(os)
            .bind(cpu)
            .bind(memory)
            .bind(username)
            .bind(version)
            .bind(resolved_ip.as_deref())
            .bind(hw_info)
            .bind(net_info)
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

#[derive(Debug, Default, Deserialize)]
pub struct ListSessionsQuery {
    pub username: Option<String>,
    pub device_code: Option<String>,
    pub current: Option<usize>,
    pub page: Option<usize>,
    pub size: Option<usize>,
    pub page_size: Option<usize>,
}

pub async fn list_sessions(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<ListSessionsQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SessionsView).await?;
    let user_dir = super::user_ref::load_user_directory(&state.store)
        .await
        .unwrap_or_default();
    let user_filter = query
        .username
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();
    let dev_filter = query
        .device_code
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();
    let page = query.page.or(query.current).unwrap_or(1).max(1);
    let page_size = query.page_size.or(query.size).unwrap_or(50).clamp(1, 200);

    let mut items: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => {
            let devs: HashMap<String, (String, String)> = mem
                .list_managed_devices()
                .await
                .into_iter()
                .map(|d| (d.device_code, (d.hostname, d.os)))
                .collect();
            mem.list_remote_sessions()
                .await
                .into_iter()
                .map(|s| {
                    let username = user_dir
                        .get(&s.actor_user_id)
                        .map(|u| u.display_name())
                        .unwrap_or_default();
                    let (dev_name, dev_os) =
                        devs.get(&s.target_device_code).cloned().unwrap_or_default();
                    serde_json::json!({
                        "id": s.id,
                        "session_code": s.session_code,
                        "actor_user_id": s.actor_user_id,
                        "username": username,
                        "target_device_code": s.target_device_code,
                        "device_code": s.target_device_code,
                        "device_name": dev_name,
                        "device_os": dev_os,
                        "active_target_user_id": s.active_target_user_id,
                        "mode": s.mode,
                        "is_vip_target": s.is_vip_target,
                        "support_ticket_id": s.support_ticket_id,
                        "status": s.status,
                        "started_at": s.started_at,
                        "created_at": s.started_at,
                        "ended_at": s.ended_at,
                        "expired": s.ended_at.map(|d| d.to_rfc3339()).unwrap_or_default(),
                    })
                })
                .collect()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT s.id, s.session_code, s.actor_user_id, s.target_device_code,
                          s.active_target_user_id, s.mode, s.is_vip_target, s.support_ticket_id,
                          s.status, s.started_at, s.ended_at, s.duration_seconds,
                          COALESCE(d.hostname, '') AS device_name, COALESCE(d.os, '') AS device_os
                   FROM remote_sessions s
                   LEFT JOIN devices d ON d.device_code = s.target_device_code
                   ORDER BY s.started_at DESC LIMIT 200"#,
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            rows.into_iter()
                .map(|r| {
                    let actor_id: Uuid = r.get("actor_user_id");
                    let code: String = r.get("target_device_code");
                    let started_at: chrono::DateTime<Utc> = r.get("started_at");
                    let ended_at: Option<chrono::DateTime<Utc>> = r.get("ended_at");
                    let username = user_dir
                        .get(&actor_id)
                        .map(|u| u.display_name())
                        .unwrap_or_default();
                    serde_json::json!({
                        "id": r.get::<Uuid, _>("id"),
                        "session_code": r.get::<String, _>("session_code"),
                        "actor_user_id": actor_id,
                        "username": username,
                        "target_device_code": code,
                        "device_code": code,
                        "device_name": r.get::<String, _>("device_name"),
                        "device_os": r.get::<String, _>("device_os"),
                        "active_target_user_id": r.get::<Option<Uuid>, _>("active_target_user_id"),
                        "mode": r.get::<String, _>("mode"),
                        "is_vip_target": r.get::<bool, _>("is_vip_target"),
                        "support_ticket_id": r.get::<Option<i64>, _>("support_ticket_id"),
                        "status": r.get::<String, _>("status"),
                        "started_at": started_at,
                        "created_at": started_at,
                        "ended_at": ended_at,
                        "expired": ended_at.map(|d| d.to_rfc3339()).unwrap_or_default(),
                        "duration_seconds": r.get::<i32, _>("duration_seconds"),
                    })
                })
                .collect()
        }
    };

    if !user_filter.is_empty() || !dev_filter.is_empty() {
        items.retain(|it| {
            let u_ok = user_filter.is_empty()
                || it["username"]
                    .as_str()
                    .unwrap_or("")
                    .to_ascii_lowercase()
                    .contains(&user_filter);
            let d_ok = dev_filter.is_empty()
                || it["device_code"]
                    .as_str()
                    .unwrap_or("")
                    .to_ascii_lowercase()
                    .contains(&dev_filter);
            u_ok && d_ok
        });
    }

    let total = items.len();
    let start = (page - 1) * page_size;
    let paged: Vec<serde_json::Value> = if start < total {
        items.into_iter().skip(start).take(page_size).collect()
    } else {
        Vec::new()
    };
    Ok(admin_ok(
        serde_json::json!({
            "list": paged,
            "total": total,
            "current": page,
            "size": page_size,
        }),
        "ok",
    ))
}

#[derive(Debug, Default, Deserialize)]
pub struct KillSessionRequest {
    pub session_id: Option<Uuid>,
    #[serde(default)]
    pub ids: Vec<serde_json::Value>,
}

pub async fn kill_session(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<KillSessionRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DevicesControl).await?;
    let mut target_uuids: Vec<Uuid> = Vec::new();
    if let Some(sid) = req.session_id {
        target_uuids.push(sid);
    }
    for v in &req.ids {
        if let Some(s) = v.as_str()
            && let Ok(u) = Uuid::parse_str(s.trim())
        {
            target_uuids.push(u);
        }
    }
    target_uuids.sort();
    target_uuids.dedup();
    if target_uuids.is_empty() {
        return Err(AppError::BadRequest("session_id is required".to_string()));
    }

    let mut killed = Vec::new();
    for sid in target_uuids {
        let ended = match &state.store {
            DataStore::Memory(mem) => mem.end_remote_session(sid).await.is_some(),
            DataStore::Postgres(pool) => {
                let res = sqlx::query(
                    "UPDATE remote_sessions SET status = 'ended', ended_at = NOW(), duration_seconds = GREATEST(0, EXTRACT(EPOCH FROM (NOW() - started_at))::int) WHERE id = $1",
                )
                .bind(sid)
                .execute(pool)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
                res.rows_affected() > 0
            }
        };
        if ended {
            killed.push(sid);
            let _ = record_audit_event_ex(
                &state.store,
                Some(claims.sub),
                Some(claims.dev),
                "remote.session_killed",
                AuditCategory::Remote,
                AuditSeverity::Warning,
                AuditOutcome::Success,
                "remote_session",
                Some(sid),
                serde_json::json!({}),
            )
            .await;
        }
    }
    if killed.is_empty() {
        return Err(AppError::NotFound("session not found".to_string()));
    }
    Ok(admin_ok(
        serde_json::json!({ "session_id": killed[0], "killed": killed, "status": "ended" }),
        "session terminated",
    ))
}

#[derive(Debug, Default, Deserialize)]
pub struct AdminAuditQuery {
    pub current: Option<usize>,
    pub page: Option<usize>,
    pub size: Option<usize>,
    pub page_size: Option<usize>,
    pub device_code: Option<String>,
    pub ip: Option<String>,
    pub session_id: Option<String>,
    pub r#type: Option<String>,
}

pub async fn admin_audit_list(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Query(query): Query<AdminAuditQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::AuditView).await?;
    let page_num = query.page.or(query.current).unwrap_or(1).max(1);
    let page_size = query.page_size.or(query.size).unwrap_or(50).clamp(1, 200);
    let raw_page = query_audit_logs(
        &state.store,
        &AuditQueryFilter {
            limit: 200,
            ..Default::default()
        },
    )
    .await?;
    let dev_f = query
        .device_code
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();
    let ip_f = query
        .ip
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();
    let sess_f = query
        .session_id
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();
    let type_f = query
        .r#type
        .as_deref()
        .map(str::trim)
        .unwrap_or("")
        .to_ascii_lowercase();

    let mut mapped: Vec<serde_json::Value> = raw_page
        .items
        .into_iter()
        .map(|ev| {
            let meta: serde_json::Value =
                serde_json::from_str(&ev.metadata_json).unwrap_or_else(|_| serde_json::json!({}));
            let to_id = meta
                .get("target_device_code")
                .or_else(|| meta.get("device_code"))
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let ip = ev
                .actor_ip
                .clone()
                .or_else(|| {
                    meta.get("ip_address")
                        .or_else(|| meta.get("ip"))
                        .and_then(|v| v.as_str())
                        .map(ToString::to_string)
                })
                .unwrap_or_default();
            let sid = ev.target_id.map(|u| u.to_string()).unwrap_or_default();
            serde_json::json!({
                "id": ev.id,
                "action": ev.action,
                "category": ev.category,
                "severity": ev.severity,
                "outcome": ev.outcome,
                "actor_user_id": ev.actor_user_id,
                "peer_name": ev.actor_full_name.unwrap_or_default(),
                "to_id": to_id,
                "device_code": to_id,
                "ip": ip,
                "session_id": sid,
                "created_at": ev.created_at,
                "metadata": meta,
                "metadata_json": ev.metadata_json,
                "note": ev.metadata_json,
            })
        })
        .collect();

    if !dev_f.is_empty() || !ip_f.is_empty() || !sess_f.is_empty() || !type_f.is_empty() {
        mapped.retain(|row| {
            (dev_f.is_empty()
                || row["device_code"]
                    .as_str()
                    .unwrap_or("")
                    .to_ascii_lowercase()
                    .contains(&dev_f))
                && (ip_f.is_empty()
                    || row["ip"]
                        .as_str()
                        .unwrap_or("")
                        .to_ascii_lowercase()
                        .contains(&ip_f))
                && (sess_f.is_empty()
                    || row["session_id"]
                        .as_str()
                        .unwrap_or("")
                        .to_ascii_lowercase()
                        .contains(&sess_f))
                && (type_f.is_empty()
                    || row["action"]
                        .as_str()
                        .unwrap_or("")
                        .to_ascii_lowercase()
                        .contains(&type_f)
                    || row["category"]
                        .as_str()
                        .unwrap_or("")
                        .to_ascii_lowercase()
                        .contains(&type_f))
        });
    }

    let total = mapped.len();
    let start = (page_num - 1) * page_size;
    let slice: Vec<serde_json::Value> = if start < total {
        mapped.into_iter().skip(start).take(page_size).collect()
    } else {
        Vec::new()
    };

    Ok(admin_ok(
        serde_json::json!({
            "list": slice,
            "items": slice,
            "total": total,
            "current": page_num,
            "size": page_size,
        }),
        "ok",
    ))
}

pub async fn admin_file_transfer_list(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::AuditView).await?;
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
