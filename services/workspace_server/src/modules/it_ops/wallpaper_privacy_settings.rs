//! Wallpaper Policy, Privacy Screen Config, Security Settings, Admin UserInfo & Air-Gapped Dashboard.
//! Air-gapped LAN only — excludes external captcha, bot, mail relay, and public internet config.

use super::admin_ok;
use super::require_perm;
use crate::error::AppError;
use crate::modules::access::resolve_user_access;
use crate::security::{RequireAuth, sha256_hex};
use crate::state::AppState;
use crate::store::DataStore;
use crate::store::it_ops_memory::{PrivacyScreenConfigRecord, WallpaperConfigRecord};
use axum::{
    Json,
    body::Body,
    extract::State,
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::Utc;
use serde::Deserialize;
use shared_protocol::auth::Permission;
use sqlx::Row;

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

pub async fn admin_update_wallpaper(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<WallpaperUpdateBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::WallpaperManage).await?;
    let mut cfg = load_wallpaper_cfg(&state.store).await?;

    if let Some(ref b64) = req.image_base64
        && !b64.trim().is_empty()
    {
        let bytes = STANDARD
            .decode(b64.trim())
            .map_err(|_| AppError::BadRequest("invalid image_base64".to_string()))?;
        if bytes.is_empty() || bytes.len() > MAX_WALLPAPER_BYTES {
            return Err(AppError::BadRequest(
                "wallpaper image must be 1 byte..10 MiB".to_string(),
            ));
        }
        let mime = detect_image_mime(&bytes).ok_or_else(|| {
            AppError::BadRequest("wallpaper must be JPEG or PNG (magic bytes checked)".to_string())
        })?;
        let hash = sha256_hex(&bytes);
        cfg.file_hash = hash;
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

    if let Some(x) = req.pos_x {
        cfg.pos_x = x;
    }
    if let Some(y) = req.pos_y {
        cfg.pos_y = y;
    }
    if let Some(w) = req.max_width {
        cfg.max_width = w;
    }
    if let Some(fs) = req.font_size {
        cfg.font_size = fs.clamp(8.0, 96.0);
    }
    if let Some(ref c) = req.text_color {
        cfg.text_color = validate_hex_color(c)?;
    }
    cfg.updated_by = Some(claims.sub);
    cfg.updated_at = Utc::now();

    persist_wallpaper_cfg(&state.store, &cfg).await?;
    Ok(admin_ok(cfg, "wallpaper updated"))
}

pub async fn admin_update_wallpaper_config(
    state: State<AppState>,
    auth: RequireAuth,
    body: Json<WallpaperUpdateBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    admin_update_wallpaper(state, auth, body).await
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
                "SELECT enabled, default_reason, updated_by, updated_at FROM privacy_screen_configs WHERE id = 1",
            )
            .fetch_optional(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
            Ok(row
                .map(|r| PrivacyScreenConfigRecord {
                    enabled: r.get("enabled"),
                    default_reason: r.get("default_reason"),
                    updated_by: r.get("updated_by"),
                    updated_at: r.get("updated_at"),
                })
                .unwrap_or_default())
        }
    }
}

pub async fn get_privacy_screen_public(
    State(state): State<AppState>,
) -> Result<Json<serde_json::Value>, AppError> {
    Ok(admin_ok(load_privacy_cfg(&state.store).await?, "ok"))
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
}

pub async fn admin_update_privacy_screen(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
    Json(req): Json<PrivacyScreenBody>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::SettingsManage).await?;
    let cfg = PrivacyScreenConfigRecord {
        enabled: req.enabled,
        default_reason: req.default_reason,
        updated_by: Some(claims.sub),
        updated_at: Utc::now(),
    };
    match &state.store {
        DataStore::Memory(mem) => {
            let mut ops = mem.it_ops.write().await;
            ops.privacy_screen_config = cfg.clone();
        }
        DataStore::Postgres(pool) => {
            sqlx::query(
                "INSERT INTO privacy_screen_configs (id, enabled, default_reason, updated_by, updated_at) VALUES (1,$1,$2,$3,$4) ON CONFLICT (id) DO UPDATE SET enabled=$1, default_reason=$2, updated_by=$3, updated_at=$4",
            )
            .bind(cfg.enabled)
            .bind(&cfg.default_reason)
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
    admin_update_privacy_screen(
        State(state),
        RequireAuth(claims),
        Json(PrivacyScreenBody {
            enabled: false,
            default_reason: String::new(),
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
                .unwrap_or_else(|| serde_json::json!({ "air_gapped": true, "ed25519_jwt": true, "manual_confirm_required": false }))
        }
        DataStore::Postgres(pool) => {
            let raw: Option<String> =
                sqlx::query_scalar("SELECT value FROM system_settings WHERE key = 'security'")
                    .fetch_optional(pool)
                    .await
                    .map_err(|e| AppError::Internal(e.to_string()))?;
            raw.and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
                .unwrap_or_else(|| serde_json::json!({ "air_gapped": true, "ed25519_jwt": true, "manual_confirm_required": false }))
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
    Ok(admin_ok(
        serde_json::json!({
            "user_id": access.user_id,
            "employee_code": access.employee_code,
            "username": access.employee_code,
            "full_name": access.full_name,
            "role": access.role,
            "is_admin": access.role.is_admin(),
            "position_name": access.position_name,
            "permissions": access.permissions_vec(),
        }),
        "ok",
    ))
}

pub async fn dashboard_stat(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let (total_devices, online_devices, vip_devices, open_tickets, active_sessions) = match &state
        .store
    {
        DataStore::Memory(mem) => {
            let devs = mem.list_managed_devices().await;
            let total = devs.len() as i64;
            let online = devs
                .iter()
                .filter(|d| d.is_online || state.agent_hub.is_connected(&d.device_code))
                .count() as i64;
            let vip = devs.iter().filter(|d| d.is_vip).count() as i64;
            let ops = mem.it_ops.read().await;
            let open_t = ops
                .support_tickets
                .values()
                .filter(|t| matches!(t.status.as_str(), "open" | "assigned" | "in_progress"))
                .count() as i64;
            drop(ops);
            let sess = mem
                .list_remote_sessions()
                .await
                .into_iter()
                .filter(|s| s.status != "ended")
                .count() as i64;
            (total, online, vip, open_t, sess)
        }
        DataStore::Postgres(pool) => {
            let total: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM devices")
                .fetch_one(pool)
                .await
                .unwrap_or(0);
            let online: i64 =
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
            let sess: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM remote_sessions WHERE status IN ('issued','active')",
            )
            .fetch_one(pool)
            .await
            .unwrap_or(0);
            (total, online, vip, open_t, sess)
        }
    };
    Ok(admin_ok(
        serde_json::json!({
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
    Ok(admin_ok(serde_json::json!({ "series": [] }), "ok"))
}

pub async fn dashboard_pie_charts(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    Ok(admin_ok(serde_json::json!({ "slices": [] }), "ok"))
}

pub async fn dashboard_wol_stat(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    let total: i64 = match &state.store {
        DataStore::Memory(mem) => mem.it_ops.read().await.wol_logs.len() as i64,
        DataStore::Postgres(pool) => sqlx::query_scalar("SELECT COUNT(*) FROM wol_logs")
            .fetch_one(pool)
            .await
            .unwrap_or(0),
    };
    Ok(admin_ok(serde_json::json!({ "total": total }), "ok"))
}

pub async fn dashboard_recent_sessions(
    State(state): State<AppState>,
    RequireAuth(claims): RequireAuth,
) -> Result<Json<serde_json::Value>, AppError> {
    require_perm(&state, claims.sub, Permission::DashboardView).await?;
    super::devices::list_sessions(State(state), RequireAuth(claims)).await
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
    Ok(admin_ok(
        serde_json::json!({
            "server": "ok",
            "connected_agents": state.agent_hub.online_device_codes().len(),
            "lan_only": true,
        }),
        "ok",
    ))
}
