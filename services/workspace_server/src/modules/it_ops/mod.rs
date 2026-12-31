//! Unified internal hospital IT Ops modules rewritten from Go (`bvdkkh-remote-server`)
//! into Rust (`Axum 0.8` + `SQLx 0.8` + `PostgreSQL 17`), preserving `/admin/*` and `/api/*`
//! compatibility for `apps/web_admin` while removing all Public Internet / static-password routes.

pub mod deployment;
pub mod devices;
pub mod hub;
pub mod support_and_duty;
pub mod tasks;
pub mod user_ref;
pub mod users_compat;
pub mod wallpaper_privacy_settings;

use crate::error::AppError;
use crate::modules::access::{EffectiveUserAccess, resolve_user_access};
use crate::state::AppState;
use axum::{
    Json, Router,
    extract::Request,
    http::{HeaderMap, Method, StatusCode, header},
    middleware::Next,
    response::{IntoResponse, Response},
    routing::{delete, get, post, put},
};
use chrono::Utc;
use shared_protocol::auth::Permission;
use std::path::{Path, PathBuf};
use uuid::Uuid;
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, verify_ed25519};

pub const SUPPORT_TV_TOKEN_PREFIX: &str = "btv_";

pub fn admin_ok<T: serde::Serialize>(data: T, message: &str) -> Json<serde_json::Value> {
    Json(serde_json::json!({
        "code": 200,
        "data": data,
        "message": message,
    }))
}

pub async fn require_perm(
    state: &AppState,
    user_id: Uuid,
    perm: Permission,
) -> Result<EffectiveUserAccess, AppError> {
    let access = resolve_user_access(state, user_id).await?;
    if !access.has_permission(perm) {
        return Err(AppError::Forbidden(format!(
            "missing permission: {}",
            perm.as_str()
        )));
    }
    Ok(access)
}

pub async fn require_any_perm(
    state: &AppState,
    user_id: Uuid,
    perms: &[Permission],
) -> Result<EffectiveUserAccess, AppError> {
    let access = resolve_user_access(state, user_id).await?;
    if !perms.iter().any(|p| access.has_permission(*p)) {
        return Err(AppError::Forbidden("insufficient permissions".to_string()));
    }
    Ok(access)
}

pub fn extract_bearer_from_headers(headers: &HeaderMap) -> Option<String> {
    let raw = headers.get(header::AUTHORIZATION)?.to_str().ok()?;
    let trimmed = raw.trim();
    if let Some((scheme, tok)) = trimmed.split_once(' ')
        && scheme.eq_ignore_ascii_case("bearer")
    {
        return Some(tok.trim().to_string());
    }
    Some(trimmed.to_string())
}

pub fn extract_bearer_token(req: &Request) -> Option<String> {
    extract_bearer_from_headers(req.headers())
}

/// Verifies an Ed25519 Machine Principal `device_token` from `Authorization` header
/// (or optional `query_token` fallback for WebSocket upgrade handshakes).
pub fn require_machine_token(
    state: &AppState,
    headers: &HeaderMap,
    query_token: Option<&str>,
) -> Result<DeviceAuthClaims, AppError> {
    let tok = extract_bearer_from_headers(headers)
        .or_else(|| {
            query_token
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        })
        .ok_or_else(|| AppError::Unauthorized("missing machine device_token".to_string()))?;
    let verifying_key = state.security.tokens.signing_key().verifying_key();
    verify_ed25519::<DeviceAuthClaims>(&tok, &verifying_key, Utc::now().timestamp())
        .map_err(|_| AppError::Unauthorized("invalid or expired machine device_token".to_string()))
}

/// Verifies a Machine Principal `device_token` and enforces it matches `expected_device_code`.
pub fn require_machine_for_device(
    state: &AppState,
    headers: &HeaderMap,
    query_token: Option<&str>,
    expected_device_code: &str,
) -> Result<DeviceAuthClaims, AppError> {
    let claims = require_machine_token(state, headers, query_token)?;
    if claims.device_code != expected_device_code {
        return Err(AppError::Forbidden(
            "machine token does not match device_code".to_string(),
        ));
    }
    Ok(claims)
}

/// Allows package downloads for either a valid Machine Principal `device_token`
/// OR an authorized admin/IT user holding `packages:manage` or `jobs:manage`.
pub async fn require_machine_or_admin_package_download(
    state: &AppState,
    headers: &HeaderMap,
) -> Result<(), AppError> {
    let tok = extract_bearer_from_headers(headers)
        .ok_or_else(|| AppError::Unauthorized("missing bearer token".to_string()))?;
    let verifying_key = state.security.tokens.signing_key().verifying_key();
    if verify_ed25519::<DeviceAuthClaims>(&tok, &verifying_key, Utc::now().timestamp()).is_ok() {
        return Ok(());
    }
    let user_claims = state.security.tokens.verify_access_token(&tok)?;
    require_any_perm(
        state,
        user_claims.sub,
        &[Permission::PackagesManage, Permission::JobsManage],
    )
    .await?;
    Ok(())
}

/// Verifies WebRTC signaling WS caller using either a Machine Principal `device_token`
/// (`device_code == peer_id`) or a Relay Session JWT (`sub == peer_id || target_device_code == peer_id`).
pub fn require_webrtc_peer_token(
    state: &AppState,
    headers: &HeaderMap,
    query_token: Option<&str>,
    peer_id: &str,
) -> Result<(), AppError> {
    let tok = extract_bearer_from_headers(headers)
        .or_else(|| {
            query_token
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        })
        .ok_or_else(|| AppError::Unauthorized("missing signaling token".to_string()))?;
    let verifying_key = state.security.tokens.signing_key().verifying_key();
    let now = Utc::now().timestamp();
    if let Ok(dev) = verify_ed25519::<DeviceAuthClaims>(&tok, &verifying_key, now) {
        if dev.device_code == peer_id {
            return Ok(());
        }
        return Err(AppError::Forbidden(
            "machine token does not match peer_id".to_string(),
        ));
    }
    if let Ok(relay) = verify_ed25519::<RelaySessionClaims>(&tok, &verifying_key, now) {
        if relay.sub == peer_id || relay.target_device_code == peer_id {
            return Ok(());
        }
        return Err(AppError::Forbidden(
            "relay token does not match peer_id".to_string(),
        ));
    }
    Err(AppError::Unauthorized(
        "invalid or expired signaling token".to_string(),
    ))
}

/// Fail-closed middleware: a `btv_...` Support TV credential may ONLY access `GET /api/support-tv`.
/// Any other method or path carrying a `btv_` token is immediately rejected with `401 Unauthorized`.
pub async fn support_tv_scope_middleware(req: Request, next: Next) -> Response {
    if let Some(tok) = extract_bearer_token(&req)
        && tok.starts_with(SUPPORT_TV_TOKEN_PREFIX)
        && (req.method() != Method::GET || req.uri().path() != "/api/support-tv")
    {
        return (
            StatusCode::UNAUTHORIZED,
            Json(serde_json::json!({
                "error": {
                    "code": "unauthorized",
                    "message": "support TV token is scoped strictly to GET /api/support-tv"
                }
            })),
        )
            .into_response();
    }
    next.run(req).await
}

pub fn validate_safe_filename(name: &str) -> Result<String, AppError> {
    let trimmed = name.trim();
    if trimmed.is_empty()
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
        || trimmed.contains('\0')
        || trimmed.len() > 255
    {
        return Err(AppError::BadRequest("invalid filename".to_string()));
    }
    Ok(trimmed.to_string())
}

pub fn validate_safe_device_code(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > 32
        || !trimmed
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(AppError::BadRequest("invalid device_code".to_string()));
    }
    Ok(trimmed.to_string())
}

pub fn resolve_confined_path(root: &Path, filename: &str) -> Result<PathBuf, AppError> {
    let safe = validate_safe_filename(filename)?;
    let canon_root = root
        .canonicalize()
        .map_err(|_| AppError::NotFound("storage root unavailable".to_string()))?;
    let candidate = canon_root.join(safe);
    let canon_file = candidate
        .canonicalize()
        .map_err(|_| AppError::NotFound("file not found".to_string()))?;
    if !canon_file.starts_with(&canon_root) {
        return Err(AppError::Forbidden("path escapes storage root".to_string()));
    }
    Ok(canon_file)
}

pub fn it_ops_routes() -> Router<AppState> {
    Router::new()
        // T3.2: Devices, Groups, Sessions, Audit, Peers, Sysinfo, WebRTC
        .route("/admin/users/list", get(users_compat::list_users))
        .route("/admin/users/add", post(users_compat::add_user))
        .route("/admin/users/edit", post(users_compat::edit_user))
        .route("/admin/users/delete", post(users_compat::delete_users))
        .route("/admin/users/totp", post(users_compat::generate_totp))
        .route("/admin/devices/list", get(devices::list_devices))
        .route("/admin/devices/versions", get(devices::device_versions))
        .route("/admin/devices/update-note", post(devices::update_note))
        .route(
            "/admin/devices/{id}/note",
            put(devices::update_note_by_path),
        )
        .route("/admin/devices/enable", post(devices::enable_devices))
        .route("/admin/devices/disable", post(devices::disable_devices))
        .route("/admin/devices/delete", post(devices::delete_devices))
        .route(
            "/admin/devices/{id}/vip-access",
            get(devices::get_vip_access)
                .post(devices::set_vip_access)
                .put(devices::set_vip_access),
        )
        .route("/admin/devices/assign-group", post(devices::assign_group))
        .route(
            "/admin/device-groups/list",
            get(devices::list_device_groups),
        )
        .route("/admin/device-groups/add", post(devices::add_device_group))
        .route(
            "/admin/device-groups/edit",
            post(devices::edit_device_group),
        )
        .route(
            "/admin/device-groups/delete",
            post(devices::delete_device_group),
        )
        .route(
            "/api/device-group/accessible",
            get(devices::accessible_device_groups),
        )
        .route("/api/peers/online", get(devices::peers_online))
        .route("/api/sysinfo", post(devices::report_sysinfo))
        .route("/api/heartbeat", post(devices::report_heartbeat))
        .route("/admin/sessions/list", get(devices::list_sessions))
        .route("/admin/sessions/kill", post(devices::kill_session))
        .route("/admin/audit/list", get(devices::admin_audit_list))
        .route(
            "/admin/audit/file-transfer-list",
            get(devices::admin_file_transfer_list),
        )
        .route("/api/webrtc/ice-servers", get(devices::webrtc_ice_servers))
        .route("/api/webrtc/signal", get(devices::webrtc_signal_ws))
        // T3.2: Deployment, Agent WS & WOL
        .route("/api/agent/deployment/ws", get(deployment::agent_ws))
        .route("/ws/agent", get(deployment::agent_ws))
        .route(
            "/api/agent/deployment/heartbeat",
            post(deployment::agent_heartbeat),
        )
        .route(
            "/api/agent/deployment/jobs",
            get(deployment::agent_get_jobs),
        )
        .route(
            "/api/agent/deployment/jobs/{job_id}/status",
            post(deployment::agent_post_status),
        )
        .route(
            "/api/agent/deployment/jobs/{job_id}/log",
            post(deployment::agent_post_log),
        )
        .route(
            "/api/agent/deployment/wol/result",
            post(deployment::agent_wol_result),
        )
        .route(
            "/api/agent/deployment/packages/{package_id}/download",
            get(deployment::download_package),
        )
        .route(
            "/api/admin/deployment/packages/{package_id}/download",
            get(deployment::download_package),
        )
        .route(
            "/admin/deployment/packages",
            get(deployment::list_packages).post(deployment::create_package),
        )
        .route(
            "/admin/deployment/packages/{id}",
            get(deployment::get_package)
                .put(deployment::update_package)
                .delete(deployment::delete_package),
        )
        .route(
            "/admin/deployment/jobs",
            get(deployment::list_jobs).post(deployment::create_job),
        )
        .route("/admin/deployment/jobs/stats", get(deployment::job_stats))
        .route(
            "/admin/deployment/jobs/{id}",
            get(deployment::get_job).delete(deployment::delete_job),
        )
        .route(
            "/admin/deployment/jobs/{id}/cancel",
            post(deployment::cancel_job),
        )
        .route(
            "/admin/deployment/jobs/{id}/retry",
            post(deployment::retry_job),
        )
        .route(
            "/admin/deployment/jobs/{id}/retry-device",
            post(deployment::retry_job_device),
        )
        .route("/admin/devices/{id}/wol", post(deployment::trigger_wol))
        .route(
            "/admin/devices/bulk-wol",
            post(deployment::trigger_bulk_wol),
        )
        .route("/admin/devices/{id}/power", post(deployment::power_action))
        .route("/admin/devices/wol/logs", get(deployment::list_wol_logs))
        .route("/admin/devices/wol/coverage", get(deployment::wol_coverage))
        // T3.3: Support Tickets, Support TV & IT Duty
        .route("/api/support/ticket", post(support_and_duty::create_ticket))
        .route(
            "/api/support/ticket/latest",
            get(support_and_duty::latest_ticket),
        )
        .route(
            "/api/support/ticket/feed",
            get(support_and_duty::ticket_feed),
        )
        .route(
            "/admin/support/tickets",
            get(support_and_duty::list_tickets),
        )
        .route(
            "/admin/support/tickets/stats",
            get(support_and_duty::ticket_stats),
        )
        .route(
            "/admin/support/tickets/feed",
            get(support_and_duty::ticket_feed),
        )
        .route(
            "/admin/support/tickets/{id}",
            get(support_and_duty::get_ticket).delete(support_and_duty::delete_ticket),
        )
        .route(
            "/admin/support/tickets/{id}/claim",
            post(support_and_duty::claim_ticket),
        )
        .route(
            "/admin/support/tickets/{id}/status",
            post(support_and_duty::update_ticket_status)
                .put(support_and_duty::update_ticket_status),
        )
        .route(
            "/api/support-tv",
            get(support_and_duty::support_tv_snapshot),
        )
        .route("/admin/it-duty", get(support_and_duty::get_it_duty_week))
        .route(
            "/admin/it-duty/shifts",
            post(support_and_duty::create_duty_shift),
        )
        .route(
            "/admin/it-duty/shifts/{id}",
            put(support_and_duty::update_duty_shift).delete(support_and_duty::delete_duty_shift),
        )
        .route(
            "/admin/it-duty/settings",
            put(support_and_duty::update_duty_settings),
        )
        .route(
            "/admin/it-duty/tv-tokens",
            post(support_and_duty::create_tv_token),
        )
        .route(
            "/admin/it-duty/tv-token",
            post(support_and_duty::create_tv_token).delete(support_and_duty::revoke_all_tv_tokens),
        )
        .route(
            "/admin/it-duty/tv-tokens/{id}",
            delete(support_and_duty::revoke_tv_token_by_id),
        )
        // T3.3: Wallpaper, Privacy Screen, Security Settings, UserInfo & Dashboard
        .route(
            "/api/wallpaper",
            get(wallpaper_privacy_settings::get_wallpaper_public),
        )
        .route(
            "/api/wallpaper/image",
            get(wallpaper_privacy_settings::get_wallpaper_image),
        )
        .route(
            "/admin/settings/wallpaper",
            get(wallpaper_privacy_settings::admin_get_wallpaper)
                .post(wallpaper_privacy_settings::admin_update_wallpaper),
        )
        .route(
            "/admin/settings/wallpaper/config",
            put(wallpaper_privacy_settings::admin_update_wallpaper_config),
        )
        .route(
            "/admin/settings/wallpaper/reset",
            post(wallpaper_privacy_settings::admin_reset_wallpaper),
        )
        .route(
            "/api/privacy-screen",
            get(wallpaper_privacy_settings::get_privacy_screen_public),
        )
        .route(
            "/admin/settings/privacy-screen",
            get(wallpaper_privacy_settings::admin_get_privacy_screen)
                .post(wallpaper_privacy_settings::admin_update_privacy_screen)
                .put(wallpaper_privacy_settings::admin_update_privacy_screen),
        )
        .route(
            "/admin/settings/privacy-screen/reset",
            post(wallpaper_privacy_settings::admin_reset_privacy_screen),
        )
        .route(
            "/admin/settings/security",
            get(wallpaper_privacy_settings::admin_get_security_settings)
                .post(wallpaper_privacy_settings::admin_update_security_settings)
                .put(wallpaper_privacy_settings::admin_update_security_settings),
        )
        .route(
            "/admin/userinfo",
            get(wallpaper_privacy_settings::admin_userinfo),
        )
        .route(
            "/admin/dashboard/stat",
            get(wallpaper_privacy_settings::dashboard_stat),
        )
        .route(
            "/admin/dashboard/line/charts",
            get(wallpaper_privacy_settings::dashboard_line_charts),
        )
        .route(
            "/admin/dashboard/pie/charts",
            get(wallpaper_privacy_settings::dashboard_pie_charts),
        )
        .route(
            "/admin/dashboard/wol/stat",
            get(wallpaper_privacy_settings::dashboard_wol_stat),
        )
        .route(
            "/admin/dashboard/sessions/recent",
            get(wallpaper_privacy_settings::dashboard_recent_sessions),
        )
        .route(
            "/admin/dashboard/server/config",
            get(wallpaper_privacy_settings::dashboard_server_config),
        )
        .route(
            "/admin/dashboard/server/connectivity",
            get(wallpaper_privacy_settings::dashboard_server_connectivity),
        )
        // T3.3: Manual Tasks & PDF Document Analysis (SenOCR / LAN Ollama)
        .route(
            "/admin/tasks",
            get(tasks::list_tasks).post(tasks::create_task),
        )
        .route("/admin/tasks/staff", get(tasks::list_task_staff))
        .route(
            "/admin/tasks/document-analyses",
            post(tasks::start_document_analysis),
        )
        .route(
            "/admin/tasks/document-analyses/{id}",
            get(tasks::get_document_analysis).delete(tasks::cancel_document_analysis),
        )
        .route("/admin/tasks/{id}", put(tasks::edit_task))
        .route("/admin/tasks/{id}/assignee", put(tasks::assign_task))
        .route("/admin/tasks/{id}/claim", post(tasks::claim_task))
        .route("/admin/tasks/{id}/start", post(tasks::start_task))
        .route("/admin/tasks/{id}/complete", post(tasks::complete_task))
        .route(
            "/admin/tasks/{id}/attachments",
            get(tasks::list_task_attachments),
        )
        .route(
            "/admin/tasks/{id}/attachments/{att_id}/download",
            get(tasks::download_task_attachment),
        )
        .route("/api/tasks/assignment-feed", get(tasks::assignment_feed))
        .layer(axum::extract::DefaultBodyLimit::max(128 * 1024 * 1024))
}
