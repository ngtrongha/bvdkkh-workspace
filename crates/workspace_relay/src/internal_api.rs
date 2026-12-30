use crate::state::RelayState;
use axum::{
    Json, Router,
    extract::{Query, State},
    http::{HeaderMap, StatusCode},
    routing::{get, post},
};
use serde::{Deserialize, Serialize};
use std::sync::Arc;
use subtle::ConstantTimeEq;

#[derive(Deserialize)]
pub struct OnlineQuery {
    pub ids: String,
}

#[derive(Deserialize)]
pub struct DisconnectReq {
    pub device_code: Option<String>,
    pub session_id: Option<String>,
}

#[derive(Serialize)]
pub struct StatsResp {
    pub online_hosts: usize,
    pub active_sessions: usize,
    pub active_relays: usize,
    pub uptime_secs: i64,
}

pub fn router(state: Arc<RelayState>) -> Router {
    Router::new()
        .route("/internal/online", get(handle_online))
        .route("/internal/disconnect", post(handle_disconnect))
        .route("/internal/stats", get(handle_stats))
        .with_state(state)
}

fn check_secret(state: &RelayState, headers: &HeaderMap) -> Result<(), StatusCode> {
    let provided = headers
        .get("x-internal-secret")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    let expected = state.config.internal_secret.as_bytes();
    if provided.len() == expected.len() && bool::from(provided.as_bytes().ct_eq(expected)) {
        Ok(())
    } else {
        Err(StatusCode::UNAUTHORIZED)
    }
}

async fn handle_online(
    State(state): State<Arc<RelayState>>,
    headers: HeaderMap,
    Query(q): Query<OnlineQuery>,
) -> Result<Json<serde_json::Value>, StatusCode> {
    check_secret(&state, &headers)?;
    let ids: Vec<String> = q
        .ids
        .split(',')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    let map = state.online_lookup(&ids).await;
    Ok(Json(serde_json::json!({ "devices": map })))
}

async fn handle_disconnect(
    State(state): State<Arc<RelayState>>,
    headers: HeaderMap,
    Json(req): Json<DisconnectReq>,
) -> Result<Json<serde_json::Value>, StatusCode> {
    check_secret(&state, &headers)?;
    let disconnected = state
        .disconnect_matching(req.device_code.as_deref(), req.session_id.as_deref())
        .await;
    Ok(Json(serde_json::json!({ "disconnected": disconnected })))
}

async fn handle_stats(
    State(state): State<Arc<RelayState>>,
    headers: HeaderMap,
) -> Result<Json<StatsResp>, StatusCode> {
    check_secret(&state, &headers)?;
    let (online_hosts, active_sessions, active_relays, uptime_secs) = state.stats();
    Ok(Json(StatsResp {
        online_hosts,
        active_sessions,
        active_relays,
        uptime_secs,
    }))
}
