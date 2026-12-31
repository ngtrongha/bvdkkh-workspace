//! Wallpaper Policy (JSON + multipart), Privacy Screen Config (full hospital fields),
//! Security Settings, Admin UserInfo & Air-Gapped Dashboard (full WebAdmin chart/stat parity).

use super::user_ref::{hospital_offset, load_user_directory};
use super::{admin_ok, require_perm, validate_safe_device_code};
use crate::error::AppError;
use crate::modules::access::resolve_user_access;
use crate::security::{RequireAuth, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{PrivacyScreenConfigRecord, WallpaperConfigRecord};
use axum::{
    Json,
    body::Body,
    extract::{FromRequest, Multipart, Query, Request, State},
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::{Duration, Utc};
use serde::Deserialize;
use shared_protocol::auth::Permission;
use sqlx::Row;
use std::collections::{BTreeMap, HashMap, HashSet};

const MAX_WALLPAPER_BYTES: usize = 10 * 1024 * 1024;

fn validate_hex_color(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim();
    if trimmed.len() == 7
        && trimmed.starts_with('#')
        && trimmed[1..].bytes().all(|b| b.is_ascii_hexdigit())
    {
        Ok(trimmed.to_ascii_uppercase())
    } else {
        Err(AppError::BadRequest(
            "text_color must be #RRGGBB hex".to_string(),
        ))
    }
}

fn detect_image_mime(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Some("image/jpeg")
    } else if bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        Some("image/png")
    } else {
        None
    }
}

async fn load_wallpaper_cfg(store: &DataStore) -> Result<WallpaperConfigRecord, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            Ok(ops.wallpaper_config.clone())
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT image_url, file_path, file_hash, image_width, image_height, pos_x, pos_y, max_width, font_size, text_color, updated_by, updated_at FROM wallpaper_configs WHERE id = 1",
            )
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row
                .map(|r| WallpaperConfigRecord {
                    image_url: r.get("image_url"),
                    file_path: r.get("file_path"),
                    file_hash: r.get("file_hash"),
                    image_width: r.get("image_width"),
                    image_height: r.get("image_height"),
                    pos_x: r.get("pos_x"),
                    pos_y: r.get("pos_y"),
                    max_width: r.get("max_width"),
                    font_size: r.get("font_size"),
                    text_color: r.get("text_color"),
                    updated_by: r.get("updated_by"),
                    updated_at: r.get("updated_at"),
                })
                .unwrap_or_default())
        }
    }
}

pub async fn get_wallpaper_public(
    State(state): State<AppState>,
) -> Result<Json<serde_json::Value>, AppError> {
    let cfg = load_wallpaper_cfg(&state.store).await?;
    Ok(admin_ok(cfg, "ok"))
}

pub async fn get_wallpaper_image(State(state): State<AppState>) -> Result<Response, AppError> {
    let found = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.wallpaper_bytes.clone()
        }
        DataStore::Postgres(_) => {
            let cfg = load_wallpaper_cfg(&state.store).await?;
            if cfg.file_path.is_empty() {
                None
            } else {
                let p = super::resolve_confined_path(&state.config.wallpaper_dir, &cfg.file_path)?;
                let bytes = tokio::fs::read(&p)
                    .await
                    .map_err(|_| AppError::NotFound("wallpaper image missing".to_string()))?;
                let mime = detect_image_mime(&bytes)
                    .unwrap_or("image/jpeg")
                    .to_string();
                Some((mime, bytes))
            }
        }
    };
    let (mime, bytes) =
        found.ok_or_else(|| AppError::NotFound("wallpaper image not uploaded".to_string()))?;
    Ok((
        StatusCode::OK,
        [(header::CONTENT_TYPE, mime)],
        Body::from(bytes),
    )
        .into_response())
}

pub async fn admin_get_wallpaper(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::WallpaperManage).await?;
    get_wallpaper_public(State(state)).await
}

#[derive(Debug, Default, Deserialize)]
pub struct WallpaperUpdateBody {
    pub image_base64: Option<String>,
    pub pos_x: Option<f64>,
    pub pos_y: Option<f64>,
    pub max_width: Option<f64>,
    pub font_size: Option<f64>,
    pub text_color: Option<String>,
}

async fn apply_wallpaper_update(
    state: &AppState,
    actor_id: uuid::Uuid,
    body: WallpaperUpdateBody,
    raw_image_bytes: Option<Vec<u8>>,
) -> Result<WallpaperConfigRecord, AppError> {
    let mut cfg = load_wallpaper_cfg(&state.store).await?;

    let image_bytes = if let Some(raw) = raw_image_bytes {
        Some(raw)
    } else if let Some(ref b64) = body.image_base64
        && !b64.trim().is_empty()
    {
        Some(
            STANDARD
                .decode(b64.trim())
                .map_err(|_| AppError::BadRequest("invalid image_base64".to_string()))?,
        )
    } else {
        None
    };

    if let Some(bytes) = image_bytes {
        if bytes.is_empty() || bytes.len() > MAX_WALLPAPER_BYTES {
            return Err(AppError::BadRequest(
                "wallpaper image must be 1 byte..10 MiB".to_string(),
            ));
        }
        let mime = detect_image_mime(&bytes).ok_or_else(|| {
            AppError::BadRequest("wallpaper must be JPEG or PNG (magic bytes checked)".to_string())
        })?;
        cfg.file_hash = sha256_hex(&bytes);
        match &state.store {
            DataStore::Memory(mem) => {
                let mut ops = mem.it_ops.write().await;
                ops.wallpaper_bytes = Some((mime.to_string(), bytes));
            }
            DataStore::Postgres(_) => {
                let ext = if mime == "image/png" { "png" } else { "jpg" };
                let fname = format!("wallpaper_template.{ext}");
                tokio::fs::create_dir_all(&state.config.wallpaper_dir)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
                tokio::fs::write(state.config.wallpaper_dir.join(&fname), &bytes)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
                cfg.file_path = fname;
            }
        }
    }

    if let Some(x) = body.pos_x {
        cfg.pos_x = x;
    }
    if let Some(y) = body.pos_y {
        cfg.pos_y = y;
    }
    if let Some(w) = body.max_width {
        cfg.max_width = w;
    }
    if let Some(fs) = body.font_size {
        cfg.font_size = fs.clamp(8.0, 96.0);
    }
    if let Some(ref c) = body.text_color {
        cfg.text_color = validate_hex_color(c)?;
    }
    cfg.updated_by = Some(actor_id);
    cfg.updated_at = Utc::now();

    persist_wallpaper_cfg(&state.store, &cfg).await?;
    Ok(cfg)
}

pub async fn admin_update_wallpaper(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    req: Request,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::WallpaperManage).await?;
    let ctype = req
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_ascii_lowercase();

    let (body, image_bytes) = if ctype.starts_with("multipart/form-data") {
        let mut mp = Multipart::from_request(req, &())
            .await
            .map_err(|e| AppError::BadRequest(format!("invalid multipart body: {e}")))?;
        let mut body = WallpaperUpdateBody::default();
        let mut img: Option<Vec<u8>> = None;
        while let Some(field) = mp
            .next_field()
            .await
            .map_err(|e| AppError::BadRequest(format!("multipart field error: {e}")))?
        {
            match field.name().unwrap_or("") {
                "file" | "image" => {
                    let bytes = field
                        .bytes()
                        .await
                        .map_err(|e| AppError::BadRequest(format!("failed reading image: {e}")))?;
                    img = Some(bytes.to_vec());
                }
                "pos_x" => body.pos_x = field.text().await.ok().and_then(|s| s.parse().ok()),
                "pos_y" => body.pos_y = field.text().await.ok().and_then(|s| s.parse().ok()),
                "max_width" => {
                    body.max_width = field.text().await.ok().and_then(|s| s.parse().ok())
                }
                "font_size" => {
                    body.font_size = field.text().await.ok().and_then(|s| s.parse().ok())
                }
                "text_color" => body.text_color = field.text().await.ok().filter(|s| !s.is_empty()),
                _ => {}
            }
        }
        (body, img)
    } else {
        let bytes = axum::body::to_bytes(req.into_body(), 15 * 1024 * 1024)
            .await
            .map_err(|e| AppError::BadRequest(format!("failed reading body: {e}")))?;
        let body: WallpaperUpdateBody = serde_json::from_slice(&bytes)
            .map_err(|e| AppError::BadRequest(format!("invalid JSON body: {e}")))?;
        (body, None)
    };

    let cfg = apply_wallpaper_update(&state, claims.sub, body, image_bytes).await?;
    Ok(admin_ok(cfg, "wallpaper updated"))
}

pub async fn admin_update_wallpaper_config(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<WallpaperUpdateBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::WallpaperManage).await?;
    let cfg = apply_wallpaper_update(&state, claims.sub, body, None).await?;
    Ok(admin_ok(cfg, "wallpaper updated"))
}

pub async fn admin_reset_wallpaper(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::WallpaperManage).await?;
    let cfg = WallpaperConfigRecord {
        updated_by: Some(claims.sub),
        ..Default::default()
    };
    persist_wallpaper_cfg(&state.store, &cfg).await?;
    Ok(admin_ok(cfg, "wallpaper reset"))
}

async fn persist_wallpaper_cfg(
    store: &DataStore,
    cfg: &WallpaperConfigRecord,
) -> Result<(), AppError> {
    match store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.wallpaper_config = cfg.clone();
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO wallpaper_configs (id, image_url, file_path, file_hash, image_width, image_height, pos_x, pos_y, max_width, font_size, text_color, updated_by, updated_at)
                   VALUES (1,$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)
                   ON CONFLICT (id) DO UPDATE SET
                       image_url=$1, file_path=$2, file_hash=$3, image_width=$4, image_height=$5,
                       pos_x=$6, pos_y=$7, max_width=$8, font_size=$9, text_color=$10,
                       updated_by=$11, updated_at=$12"#,
            )
            .bind(&cfg.image_url)
            .bind(&cfg.file_path)
            .bind(&cfg.file_hash)
            .bind(cfg.image_width)
            .bind(cfg.image_height)
            .bind(cfg.pos_x)
            .bind(cfg.pos_y)
            .bind(cfg.max_width)
            .bind(cfg.font_size)
            .bind(&cfg.text_color)
            .bind(cfg.updated_by)
            .bind(cfg.updated_at)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(())
}

async fn load_privacy_cfg(store: &DataStore) -> Result<PrivacyScreenConfigRecord, AppError> {
    match store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            Ok(ops.privacy_screen_config.clone())
        }
        DataStore::Postgres(pool) => {
            let row = sqlx::query(
                "SELECT enabled, default_reason, organization_title, message_template, subtitle, default_department, auto_enable_mode, updated_by, updated_at FROM privacy_screen_configs WHERE id = 1",
            )
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row
                .map(|r| PrivacyScreenConfigRecord {
                    enabled: r.get("enabled"),
                    default_reason: r.get("default_reason"),
                    organization_title: r.get("organization_title"),
                    message_template: r.get("message_template"),
                    subtitle: r.get("subtitle"),
                    default_department: r.get("default_department"),
                    auto_enable_mode: r.get("auto_enable_mode"),
                    updated_by: r.get("updated_by"),
                    updated_at: r.get("updated_at"),
                })
                .unwrap_or_default())
        }
    }
}

#[derive(Debug, Default, Deserialize)]
pub struct PrivacyScreenPublicQuery {
    pub device_id: Option<String>,
}

pub async fn get_privacy_screen_public(
    State(state): State<AppState>,
    Query(query): Query<PrivacyScreenPublicQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let cfg = load_privacy_cfg(&state.store).await?;
    let mut val = serde_json::to_value(&cfg).unwrap_or_default();
    if let Some(raw_id) = query
        .device_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let code = validate_safe_device_code(raw_id)?;
        let is_vip = match &state.store {
            DataStore::Memory(mem) => mem
                .get_managed_device(&code)
                .await
                .is_some_and(|d| d.is_vip),
            DataStore::Postgres(pool) => {
                sqlx::query_scalar::<_, bool>("SELECT is_vip FROM devices WHERE device_code = $1")
                    .bind(&code)
                    .fetch_optional(pool)
                    .await
                    .ok()
                    .flatten()
                    .unwrap_or(false)
            }
        };
        if let Some(obj) = val.as_object_mut() {
            obj.insert("device_is_vip".to_string(), serde_json::Value::Bool(is_vip));
        }
    }
    Ok(admin_ok(val, "ok"))
}

pub async fn admin_get_privacy_screen(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SettingsManage).await?;
    Ok(admin_ok(load_privacy_cfg(&state.store).await?, "ok"))
}

#[derive(Debug, Deserialize)]
pub struct PrivacyScreenBody {
    pub enabled: bool,
    #[serde(default)]
    pub default_reason: String,
    #[serde(default)]
    pub organization_title: Option<String>,
    #[serde(default)]
    pub message_template: Option<String>,
    #[serde(default)]
    pub subtitle: Option<String>,
    #[serde(default)]
    pub default_department: Option<String>,
    #[serde(default)]
    pub auto_enable_mode: Option<String>,
}

pub async fn admin_update_privacy_screen(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<PrivacyScreenBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SettingsManage).await?;
    let mut cfg = load_privacy_cfg(&state.store).await?;
    cfg.enabled = req.enabled;
    cfg.default_reason = req.default_reason;
    if let Some(v) = req.organization_title {
        cfg.organization_title = v;
    }
    if let Some(v) = req.message_template {
        cfg.message_template = v;
    }
    if let Some(v) = req.subtitle {
        cfg.subtitle = v;
    }
    if let Some(v) = req.default_department {
        cfg.default_department = v;
    }
    if let Some(mode) = req.auto_enable_mode {
        cfg.auto_enable_mode = match mode.trim() {
            "vip_only" | "all" => mode.trim().to_string(),
            _ => "manual".to_string(),
        };
    }
    cfg.updated_by = Some(claims.sub);
    cfg.updated_at = Utc::now();

    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.privacy_screen_config = cfg.clone();
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                r#"INSERT INTO privacy_screen_configs (
                    id, enabled, default_reason, organization_title, message_template,
                    subtitle, default_department, auto_enable_mode, updated_by, updated_at
                ) VALUES (1,$1,$2,$3,$4,$5,$6,$7,$8,$9)
                ON CONFLICT (id) DO UPDATE SET
                    enabled=$1, default_reason=$2, organization_title=$3, message_template=$4,
                    subtitle=$5, default_department=$6, auto_enable_mode=$7, updated_by=$8, updated_at=$9"#,
            )
            .bind(cfg.enabled)
            .bind(&cfg.default_reason)
            .bind(&cfg.organization_title)
            .bind(&cfg.message_template)
            .bind(&cfg.subtitle)
            .bind(&cfg.default_department)
            .bind(&cfg.auto_enable_mode)
            .bind(cfg.updated_by)
            .bind(cfg.updated_at)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(cfg, "privacy screen updated"))
}

pub async fn admin_reset_privacy_screen(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    let defaults = PrivacyScreenConfigRecord::default();
    admin_update_privacy_screen(
        State(state),
        RequireAuth(claims),
        Json(PrivacyScreenBody {
            enabled: defaults.enabled,
            default_reason: defaults.default_reason,
            organization_title: Some(defaults.organization_title),
            message_template: Some(defaults.message_template),
            subtitle: Some(defaults.subtitle),
            default_department: Some(defaults.default_department),
            auto_enable_mode: Some(defaults.auto_enable_mode),
        }),
    )
    .await
}

pub async fn admin_get_security_settings(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SettingsManage).await?;
    let val = match &state.store {
        DataStore::Memory(mem) => {
            let ops = mem.it_ops.read().await;
            ops.system_settings
                .get("security")
                .and_then(|s| serde_json::from_str::<serde_json::Value>(&s.value).ok())
                .unwrap_or_else(|| {
                    serde_json::json!({
                        "session_duration_hours": 12,
                        "air_gapped": true,
                        "ed25519_jwt": true,
                        "manual_confirm_required": false,
                    })
                })
        }
        DataStore::Postgres(pool) => {
            let raw: Option<String> =
                sqlx::query_scalar("SELECT value FROM system_settings WHERE key = 'security'")
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
            raw.and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
                .unwrap_or_else(|| {
                    serde_json::json!({
                        "session_duration_hours": 12,
                        "air_gapped": true,
                        "ed25519_jwt": true,
                        "manual_confirm_required": false,
                    })
                })
        }
    };
    Ok(admin_ok(val, "ok"))
}

pub async fn admin_update_security_settings(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(body): Json<serde_json::Value>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SettingsManage).await?;
    let serialized =
        serde_json::to_string(&body).map_err(|e| AppError::BadRequest(e.to_string()))?;
    let now = Utc::now();
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.system_settings.insert(
                "security".to_string(),
                crate::store::it_ops_memory::SystemSettingRecord {
                    key: "security".to_string(),
                    name: "Security Settings".to_string(),
                    value: serialized,
                    updated_by: Some(claims.sub),
                    updated_at: now,
                },
            );
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "INSERT INTO system_settings (key, name, value, updated_by, created_at, updated_at) VALUES ('security','Security Settings',$1,$2,$3,$3) ON CONFLICT (key) DO UPDATE SET value=$1, updated_by=$2, updated_at=$3",
            )
            .bind(&serialized)
            .bind(claims.sub)
            .bind(now)
            .execute(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
        }
    }
    Ok(admin_ok(body, "security settings updated"))
}

pub async fn admin_userinfo(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    let access = resolve_user_access(&state, claims.sub).await?;
    let dir = load_user_directory(&state.store).await?;
    let is_super = dir.get(&claims.sub).is_some_and(|u| u.is_super_admin);
    Ok(admin_ok(
        serde_json::json!({
            "user_id": access.user_id,
            "employee_code": access.employee_code,
            "username": access.employee_code,
            "full_name": access.full_name,
            "role": access.role,
            "is_admin": access.role.is_admin(),
            "is_super_admin": is_super,
            "position_name": access.position_name,
            "permissions": access.permissions_vec(),
        }),
        "ok",
    ))
}

fn classify_os_label(raw: &str) -> &'static str {
    let lower = raw.to_ascii_lowercase();
    if lower.contains("windows 11") {
        "Windows 11"
    } else if lower.contains("windows 10") {
        "Windows 10"
    } else if lower.contains("windows") {
        "Windows"
    } else if lower.contains("linux") || lower.contains("ubuntu") {
        "Linux"
    } else if lower.contains("mac") || lower.contains("darwin") {
        "macOS"
    } else if lower.contains("android") {
        "Android"
    } else {
        "Khác"
    }
}

fn extract_subnet_prefix(ip: &str) -> Option<String> {
    let parts: Vec<&str> = ip.trim().split('.').collect();
    if parts.len() == 4 && parts.iter().all(|p| p.parse::<u8>().is_ok()) {
        Some(format!("{}.{}.{}", parts[0], parts[1], parts[2]))
    } else {
        None
    }
}

pub async fn dashboard_stat(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let offset = hospital_offset();
    let today_str = Utc::now()
        .with_timezone(&offset)
        .format("%Y-%m-%d")
        .to_string();
    let online_ws = state.agent_hub.online_device_codes().len() as i64;

    let (
        total_users,
        total_devices,
        online_devices,
        vip_devices,
        open_tickets,
        active_sessions,
        visits_count,
        today_sessions,
        total_wol,
        today_wol,
        success_wol,
        online_relays,
    ) = match &state.store {
        DataStore::Memory(mem) => {
            let users = mem.webadmin_list_users().await.len() as i64;
            let devs = mem.list_managed_devices().await;
            let total_d = devs.len() as i64;
            let online_d = devs
                .iter()
                .filter(|d| d.is_online || state.agent_hub.is_connected(&d.device_code))
                .count() as i64;
            let vip = devs.iter().filter(|d| d.is_vip).count() as i64;
            let sessions = mem.list_remote_sessions().await;
            let visits = sessions.len() as i64;
            let active_s = sessions.iter().filter(|s| s.status != "ended").count() as i64;
            let today_s = sessions
                .iter()
                .filter(|s| {
                    s.started_at
                        .with_timezone(&offset)
                        .format("%Y-%m-%d")
                        .to_string()
                        == today_str
                })
                .count() as i64;
            let ops = mem.it_ops.read().await;
            let open_t = ops
                .support_tickets
                .values()
                .filter(|t| matches!(t.status.as_str(), "open" | "assigned" | "in_progress"))
                .count() as i64;
            let total_w = ops.wol_logs.len() as i64;
            let today_w = ops
                .wol_logs
                .values()
                .filter(|w| {
                    w.created_at
                        .with_timezone(&offset)
                        .format("%Y-%m-%d")
                        .to_string()
                        == today_str
                })
                .count() as i64;
            let succ_w = ops
                .wol_logs
                .values()
                .filter(|w| {
                    w.boot_status == "success" || w.status == "dispatched" || w.status == "sent"
                })
                .count() as i64;
            let cutoff = Utc::now() - Duration::minutes(3);
            let relays = ops
                .agent_heartbeats
                .values()
                .filter(|h| h.last_seen_at > cutoff)
                .count() as i64;
            (
                users,
                total_d,
                online_d,
                vip,
                open_t,
                active_s,
                visits,
                today_s,
                total_w,
                today_w,
                succ_w,
                relays.max(online_ws),
            )
        }
        DataStore::Postgres(pool) => {
            let users: i64 =
                sqlx::query_scalar("SELECT COUNT(*) FROM users WHERE status <> 'deactivated'")
                    .fetch_one(pool)
                    .await
                    .unwrap_or(0);
            let total_d: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM devices")
                .fetch_one(pool)
                .await
                .unwrap_or(0);
            let online_d: i64 =
                sqlx::query_scalar("SELECT COUNT(*) FROM devices WHERE is_online = TRUE")
                    .fetch_one(pool)
                    .await
                    .unwrap_or(0);
            let vip: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM devices WHERE is_vip = TRUE")
                .fetch_one(pool)
                .await
                .unwrap_or(0);
            let open_t: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM support_tickets WHERE status IN ('open','assigned','in_progress')",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            let active_s: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM remote_sessions WHERE status IN ('issued','active')",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            let visits: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM remote_sessions")
                .fetch_one(pool)
                .await
                .unwrap_or(0);
            let today_s: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM remote_sessions WHERE (started_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date = (NOW() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            let total_w: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM wol_logs")
                .fetch_one(pool)
                .await
                .unwrap_or(0);
            let today_w: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM wol_logs WHERE (created_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date = (NOW() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            let succ_w: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM wol_logs WHERE boot_status = 'success' OR status IN ('sent','dispatched')",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            let relays: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM agent_heartbeats WHERE last_seen_at > NOW() - INTERVAL '3 minutes'",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            (
                users,
                total_d,
                online_d.max(online_ws),
                vip,
                open_t,
                active_s,
                visits,
                today_s,
                total_w,
                today_w,
                succ_w,
                relays.max(online_ws),
            )
        }
    };

    let wol_rate = if total_wol > 0 {
        (success_wol as f64 / total_wol as f64) * 100.0
    } else {
        0.0
    };

    Ok(admin_ok(
        serde_json::json!({
            "userCount": total_users,
            "deviceCount": total_devices,
            "onlineCount": online_devices,
            "visitsCount": visits_count,
            "todayAudits": today_sessions,
            "todaySessions": today_sessions,
            "activeSessions": active_sessions,
            "totalWol": total_wol,
            "todayWol": today_wol,
            "wolSuccessRate": wol_rate,
            "onlineRelays": online_relays,
            "total_devices": total_devices,
            "online_devices": online_devices,
            "vip_devices": vip_devices,
            "open_tickets": open_tickets,
            "active_sessions": active_sessions,
            "air_gapped": true,
        }),
        "ok",
    ))
}

pub async fn dashboard_line_charts(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let offset = hospital_offset();
    let today = Utc::now().with_timezone(&offset).date_naive();
    let days: Vec<String> = (0..7)
        .rev()
        .map(|i| (today - Duration::days(i)).format("%Y-%m-%d").to_string())
        .collect();
    let mut sess_by_day: HashMap<String, i64> = HashMap::new();
    let mut file_by_day: HashMap<String, i64> = HashMap::new();
    let mut total_duration_sec: i64 = 0;
    let mut completed_count: i64 = 0;

    match &state.store {
        DataStore::Memory(mem) => {
            let cutoff_date = today - Duration::days(6);
            for s in mem.list_remote_sessions().await {
                let d = s.started_at.with_timezone(&offset).date_naive();
                if d >= cutoff_date {
                    *sess_by_day
                        .entry(d.format("%Y-%m-%d").to_string())
                        .or_insert(0) += 1;
                    let dur_sec = s
                        .ended_at
                        .map(|end| (end - s.started_at).num_seconds().max(0))
                        .unwrap_or(0);
                    if dur_sec > 0 && dur_sec < 86_400 {
                        total_duration_sec += dur_sec;
                        completed_count += 1;
                    }
                }
            }
            let ops = mem.it_ops.read().await;
            for f in &ops.file_transfer_logs {
                let d = f.created_at.with_timezone(&offset).date_naive();
                if d >= cutoff_date {
                    *file_by_day
                        .entry(d.format("%Y-%m-%d").to_string())
                        .or_insert(0) += 1;
                }
            }
        }
        DataStore::Postgres(pool) => {
            let sess_rows = sqlx::query(
                r#"SELECT (started_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date::text AS day,
                          COUNT(*) AS cnt,
                          COALESCE(SUM(CASE WHEN duration_seconds > 0 AND duration_seconds < 86400 THEN duration_seconds ELSE 0 END), 0)::BIGINT AS dur_sum,
                          COUNT(*) FILTER (WHERE duration_seconds > 0 AND duration_seconds < 86400) AS dur_cnt
                   FROM remote_sessions
                   WHERE started_at >= NOW() - INTERVAL '7 days'
                   GROUP BY day"#,
            )
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            for r in sess_rows {
                sess_by_day.insert(r.get("day"), r.get("cnt"));
                total_duration_sec += r.get::<i64, _>("dur_sum");
                completed_count += r.get::<i64, _>("dur_cnt");
            }
            let file_rows = sqlx::query(
                r#"SELECT (created_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date::text AS day, COUNT(*) AS cnt
                   FROM file_transfer_logs
                   WHERE created_at >= NOW() - INTERVAL '7 days'
                   GROUP BY day"#,
            )
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            for r in file_rows {
                file_by_day.insert(r.get("day"), r.get("cnt"));
            }
        }
    }

    let sessions: Vec<i64> = days
        .iter()
        .map(|d| *sess_by_day.get(d).unwrap_or(&0))
        .collect();
    let files: Vec<i64> = days
        .iter()
        .map(|d| *file_by_day.get(d).unwrap_or(&0))
        .collect();
    let total_sessions_7d: i64 = sessions.iter().sum();
    let total_files_7d: i64 = files.iter().sum();
    let avg_duration_sec = if completed_count > 0 {
        total_duration_sec / completed_count
    } else {
        0
    };

    Ok(admin_ok(
        serde_json::json!({
            "xAxis": days,
            "sessions": sessions,
            "fileTransfers": files,
            "totalSessions7d": total_sessions_7d,
            "totalFileTransfers7d": total_files_7d,
            "totalDurationMin": total_duration_sec / 60,
            "avgDurationSec": avg_duration_sec,
            "users": sessions,
            "peer": files,
            "series": [],
        }),
        "ok",
    ))
}

pub async fn dashboard_pie_charts(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let mut counts: BTreeMap<&'static str, i64> = BTreeMap::new();
    match &state.store {
        DataStore::Memory(mem) => {
            for d in mem.list_managed_devices().await {
                *counts.entry(classify_os_label(&d.os)).or_insert(0) += 1;
            }
        }
        DataStore::Postgres(pool) => {
            let os_list: Vec<String> = sqlx::query_scalar("SELECT COALESCE(os, '') FROM devices")
                .fetch_all(pool)
                .await
                .unwrap_or_default();
            for os in os_list {
                *counts.entry(classify_os_label(&os)).or_insert(0) += 1;
            }
        }
    }
    let items: Vec<serde_json::Value> = counts
        .into_iter()
        .map(|(name, value)| serde_json::json!({ "name": name, "value": value }))
        .collect();
    Ok(admin_ok(items, "ok"))
}

pub async fn dashboard_wol_stat(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let offset = hospital_offset();
    let today_str = Utc::now()
        .with_timezone(&offset)
        .format("%Y-%m-%d")
        .to_string();
    let cutoff = Utc::now() - Duration::minutes(3);

    let (total, today, success, failed, pending, active_relays, covered_subnets, recent_logs) =
        match &state.store {
            DataStore::Memory(mem) => {
                let ops = mem.it_ops.read().await;
                let total = ops.wol_logs.len() as i64;
                let today = ops
                    .wol_logs
                    .values()
                    .filter(|w| {
                        w.created_at
                            .with_timezone(&offset)
                            .format("%Y-%m-%d")
                            .to_string()
                            == today_str
                    })
                    .count() as i64;
                let success = ops
                    .wol_logs
                    .values()
                    .filter(|w| {
                        w.boot_status == "success" || w.status == "sent" || w.status == "dispatched"
                    })
                    .count() as i64;
                let failed = ops
                    .wol_logs
                    .values()
                    .filter(|w| w.boot_status == "failed" || w.status == "failed")
                    .count() as i64;
                let pending = ops
                    .wol_logs
                    .values()
                    .filter(|w| w.boot_status == "pending" || w.status == "queued")
                    .count() as i64;
                let mut subnets = HashSet::new();
                let mut relays = 0i64;
                for hb in ops.agent_heartbeats.values() {
                    if hb.last_seen_at > cutoff {
                        relays += 1;
                        if let Some(sn) = extract_subnet_prefix(&hb.ip_address) {
                            subnets.insert(sn);
                        }
                    }
                }
                let mut logs: Vec<_> = ops.wol_logs.values().collect();
                logs.sort_by_key(|w| std::cmp::Reverse(w.id));
                let recent: Vec<serde_json::Value> = logs
                    .into_iter()
                    .take(5)
                    .map(|l| {
                        serde_json::json!({
                            "id": l.id,
                            "device_code": l.device_code,
                            "hostname": if l.hostname.is_empty() { &l.device_code } else { &l.hostname },
                            "relay_hostname": l.relay_hostname,
                            "method": l.method,
                            "status": l.status,
                            "boot_status": l.boot_status,
                            "created_at": l.created_at,
                            "detail": l.detail,
                        })
                    })
                    .collect();
                (
                    total,
                    today,
                    success,
                    failed,
                    pending,
                    relays,
                    subnets.len() as i64,
                    recent,
                )
            }
            DataStore::Postgres(pool) => {
                let total: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM wol_logs")
                    .fetch_one(pool)
                    .await
                    .unwrap_or(0);
                let today: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM wol_logs WHERE (created_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date = (NOW() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date",
                )
                .fetch_one(pool)
                .await
                .unwrap_or(0);
                let success: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM wol_logs WHERE boot_status = 'success' OR status IN ('sent','dispatched')",
                )
                .fetch_one(pool)
                .await
                .unwrap_or(0);
                let failed: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM wol_logs WHERE boot_status = 'failed' OR status = 'failed'",
                )
                .fetch_one(pool)
                .await
                .unwrap_or(0);
                let pending: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM wol_logs WHERE boot_status = 'pending' OR status = 'queued'",
                )
                .fetch_one(pool)
                .await
                .unwrap_or(0);
                let ips: Vec<String> = sqlx::query_scalar(
                    "SELECT ip_address FROM agent_heartbeats WHERE last_seen_at > NOW() - INTERVAL '3 minutes'",
                )
                .fetch_all(pool)
                .await
                .unwrap_or_default();
                let relays = ips.len() as i64;
                let subnets: HashSet<String> = ips
                    .into_iter()
                    .filter_map(|ip| extract_subnet_prefix(&ip))
                    .collect();
                let rows = sqlx::query(
                    "SELECT id, device_code, hostname, relay_hostname, method, status, boot_status, created_at, detail FROM wol_logs ORDER BY id DESC LIMIT 5",
                )
                .fetch_all(pool)
                .await
                .unwrap_or_default();
                let recent: Vec<serde_json::Value> = rows
                    .into_iter()
                    .map(|r| {
                        let code: String = r.get("device_code");
                        let host: String = r.get("hostname");
                        serde_json::json!({
                            "id": r.get::<i64, _>("id"),
                            "device_code": code,
                            "hostname": if host.is_empty() { code } else { host },
                            "relay_hostname": r.get::<String, _>("relay_hostname"),
                            "method": r.get::<String, _>("method"),
                            "status": r.get::<String, _>("status"),
                            "boot_status": r.get::<String, _>("boot_status"),
                            "created_at": r.get::<chrono::DateTime<Utc>, _>("created_at"),
                            "detail": r.get::<String, _>("detail"),
                        })
                    })
                    .collect();
                (
                    total,
                    today,
                    success,
                    failed,
                    pending,
                    relays,
                    subnets.len() as i64,
                    recent,
                )
            }
        };

    let success_rate = if total > 0 {
        (success as f64 / total as f64) * 100.0
    } else {
        0.0
    };
    Ok(admin_ok(
        serde_json::json!({
            "total": total,
            "totalRequests": total,
            "todayRequests": today,
            "successCount": success,
            "failedCount": failed,
            "pendingCount": pending,
            "successRate": success_rate,
            "activeRelays": active_relays,
            "coveredSubnets": covered_subnets,
            "recentLogs": recent_logs,
        }),
        "ok",
    ))
}

pub async fn dashboard_recent_sessions(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let dir = load_user_directory(&state.store).await?;
    let records: Vec<serde_json::Value> = match &state.store {
        DataStore::Memory(mem) => {
            let devs = mem.list_managed_devices().await;
            let dev_hosts: HashMap<String, String> = devs
                .into_iter()
                .map(|d| (d.device_code, d.hostname))
                .collect();
            mem.list_remote_sessions()
                .await
                .into_iter()
                .take(10)
                .enumerate()
                .map(|(idx, s)| {
                    let from_name = dir
                        .get(&s.actor_user_id)
                        .map(|u| u.display_name())
                        .unwrap_or_default();
                    let from_id = dir
                        .get(&s.actor_user_id)
                        .map(|u| u.employee_code.clone())
                        .unwrap_or_default();
                    let to_name = dev_hosts
                        .get(&s.target_device_code)
                        .cloned()
                        .unwrap_or_else(|| s.target_device_code.clone());
                    let dur_sec = s
                        .ended_at
                        .map(|end| (end - s.started_at).num_seconds().max(0))
                        .unwrap_or(0);
                    serde_json::json!({
                        "id": idx + 1,
                        "session_id": s.id,
                        "from_id": from_id,
                        "from_name": from_name,
                        "to_id": s.target_device_code,
                        "to_name": to_name,
                        "ip": "",
                        "type": if s.mode == "file_transfer" { 1 } else { 0 },
                        "created_at": s.started_at,
                        "closed_at": s.ended_at,
                        "duration_sec": dur_sec,
                        "status": s.status,
                    })
                })
                .collect()
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT rs.id, rs.actor_user_id, rs.target_device_code, rs.mode, rs.status,
                          rs.started_at, rs.ended_at, rs.duration_seconds,
                          COALESCE(d.hostname, '') AS hostname,
                          COALESCE(d.ip_address, '') AS ip_address
                   FROM remote_sessions rs
                   LEFT JOIN devices d ON d.device_code = rs.target_device_code
                   ORDER BY rs.started_at DESC
                   LIMIT 10"#,
            )
            .fetch_all(pool)
            .await
            .unwrap_or_default();
            rows.into_iter()
                .enumerate()
                .map(|(idx, r)| {
                    let actor_id: uuid::Uuid = r.get("actor_user_id");
                    let target: String = r.get("target_device_code");
                    let host: String = r.get("hostname");
                    let mode: String = r.get("mode");
                    serde_json::json!({
                        "id": idx + 1,
                        "session_id": r.get::<uuid::Uuid, _>("id"),
                        "from_id": dir.get(&actor_id).map(|u| u.employee_code.as_str()).unwrap_or(""),
                        "from_name": dir.get(&actor_id).map(|u| u.display_name()).unwrap_or_default(),
                        "to_id": target,
                        "to_name": if host.is_empty() { target } else { host },
                        "ip": r.get::<String, _>("ip_address"),
                        "type": if mode == "file_transfer" { 1 } else { 0 },
                        "created_at": r.get::<chrono::DateTime<Utc>, _>("started_at"),
                        "closed_at": r.get::<Option<chrono::DateTime<Utc>>, _>("ended_at"),
                        "duration_sec": r.get::<i32, _>("duration_seconds"),
                        "status": r.get::<String, _>("status"),
                    })
                })
                .collect()
        }
    };
    Ok(admin_ok(
        serde_json::json!({
            "records": records,
            "list": records,
            "total": records.len(),
        }),
        "ok",
    ))
}

pub async fn dashboard_server_config(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    Ok(admin_ok(
        serde_json::json!({
            "product": "BVDKKH Workspace",
            "mode": "air_gapped_lan",
            "relay_ws_url": state.config.relay_ws_url,
            "auth": "ed25519_jwt",
            "manual_confirm_required": false,
        }),
        "ok",
    ))
}

pub async fn dashboard_server_connectivity(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let agents = state.agent_hub.online_device_codes().len();
    let relay = &state.config.relay_ws_url;
    Ok(admin_ok(
        serde_json::json!({
            "idServer": {
                "status": "ok",
                "message": "Workspace Identity Online (Ed25519)",
                "target": "workspace_server",
                "durationMs": 1,
            },
            "relayServer": {
                "status": "ok",
                "message": "Workspace Relay sẵn sàng",
                "target": relay,
                "durationMs": 1,
            },
            "apiServer": {
                "status": "ok",
                "message": "Air-Gapped LAN HTTPS",
                "target": "internal",
                "durationMs": 1,
            },
            "key": {
                "status": "ok",
                "message": "Ed25519 Machine Principal",
                "target": "LAN",
                "durationMs": 1,
            },
            "server": "ok",
            "connected_agents": agents,
            "lan_only": true,
        }),
        "ok",
    ))
}
