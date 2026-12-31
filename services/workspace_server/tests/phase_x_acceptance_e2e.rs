//! Phase X end-to-end acceptance test (`TX.3`):
//! 1. Login with Employee Code (Ed25519 JWT)
//! 2. Direct Chat persistence (envelope-encrypted at rest)
//! 3. Ed25519 Machine Principal registration + signed `User ↔ Device` IPC binding + F8 Ticket
//! 4. 1-touch Remote Session from Chat targeting `user_id` -> live `workspace_relay` WS
//!    (`SignalingMsg::SessionIncoming { auto_auth_allowed: true }`, no blocking popup)
//! 5. VIP RBAC fail-closed (`403` for unauthorized tech, `200` after allowlist grant)
//! 6. Logout clears user session (`401`) & unbinds active device (`404`) while host stays online
//! 7. Immutable Audit Log hash-chain verification (`valid == true`)
//!
//! Runs against real PostgreSQL 17 when `DATABASE_URL` is set, or `MemoryStore` otherwise.

use axum::{
    body::Body,
    http::{Request, StatusCode},
};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chrono::Utc;
use ed25519_dalek::{Signer, SigningKey};
use futures_util::{SinkExt, StreamExt};
use http_body_util::BodyExt;
use shared_protocol::auth::{
    ActivateAccountRequest, AuthResponse, DeviceRegistration, LoginRequest, POS_DOCTOR,
    POS_IT_TECH, ProvisionUserRequest, ProvisionUserResponse, UserRole,
};
use shared_protocol::messaging::{
    ConversationSummaryDto, ConversationType, CreateConversationRequest, MessageKind,
    SendMessageHttpRequest,
};
use shared_protocol::org::DepartmentDto;
use shared_protocol::workspace_identity::{
    MachineRegisterRequest, RemoteSessionIssuedResponse, RemoteSessionRequest, RemoteSessionTarget,
    SignedDeviceBinding, UnbindDeviceRequest, device_binding_signing_bytes,
    machine_register_signing_bytes,
};
use sqlx::postgres::PgPoolOptions;
use tokio_tungstenite::connect_async;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use tower::ServiceExt;
use uuid::Uuid;
use workspace_proto::{Channel, Frame, SessionMode, SignalingMsg};
use workspace_relay::{RelayConfig, start_relay_servers};
use workspace_server::{
    build_router,
    config::AppConfig,
    state::{AppState, SecurityContext},
    store::{MemoryStore, bootstrap_postgres_if_empty},
};

async fn json_call(
    app: &axum::Router,
    method: &str,
    uri: &str,
    token: Option<&str>,
    body: Option<serde_json::Value>,
) -> (StatusCode, serde_json::Value) {
    let mut builder = Request::builder().method(method).uri(uri);
    if let Some(tok) = token {
        builder = builder.header("authorization", format!("Bearer {tok}"));
    }
    let req_body = if let Some(b) = body {
        builder = builder.header("content-type", "application/json");
        Body::from(serde_json::to_vec(&b).unwrap())
    } else {
        Body::empty()
    };
    let resp = app
        .clone()
        .oneshot(builder.body(req_body).unwrap())
        .await
        .unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    let json = if bytes.is_empty() {
        serde_json::Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null)
    };
    (status, json)
}

fn dummy_device(device_id: Uuid, name: &str) -> DeviceRegistration {
    DeviceRegistration {
        device_id,
        machine_name: name.to_string(),
        os_platform: "windows".to_string(),
        app_version: "1.0.0".to_string(),
    }
}

async fn setup_app() -> (axum::Router, [u8; 32], bool) {
    let config = AppConfig {
        max_body_bytes: 5 * 1024 * 1024,
        bootstrap_admin_password: Some("Admin#2026!".to_string()),
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&config).unwrap();
    let relay_pk_bytes = security.tokens.verifying_key_bytes();

    if let Ok(database_url) = std::env::var("DATABASE_URL") {
        let pool = PgPoolOptions::new()
            .max_connections(10)
            .connect(&database_url)
            .await
            .expect("connect postgres");
        sqlx::migrate!("./migrations")
            .run(&pool)
            .await
            .expect("run migrations");
        bootstrap_postgres_if_empty(&pool, "Admin#2026!", &security.envelope)
            .await
            .expect("bootstrap postgres");
        let app = build_router(AppState::new_postgres(config, pool, security));
        (app, relay_pk_bytes, true)
    } else {
        let mem = MemoryStore::new();
        mem.seed_dev_defaults(&security.envelope).await.unwrap();
        let app = build_router(AppState::new_memory(config, mem, security));
        (app, relay_pk_bytes, false)
    }
}

#[allow(clippy::too_many_arguments)]
async fn provision_and_activate(
    app: &axum::Router,
    admin_token: &str,
    dept_id: Uuid,
    emp_code: &str,
    full_name: &str,
    role: UserRole,
    position_id: Uuid,
    client_device_id: Uuid,
) -> AuthResponse {
    let (ps, pjson) = json_call(
        app,
        "POST",
        "/api/v1/admin/users",
        Some(admin_token),
        Some(
            serde_json::to_value(ProvisionUserRequest {
                employee_code: emp_code.to_string(),
                full_name: full_name.to_string(),
                title: full_name.to_string(),
                department_id: dept_id,
                role,
                activation_ttl_hours: Some(24),
                position_id: Some(position_id),
                visibility_scope_override: None,
                visible_department_ids_override: None,
                storage_quota_bytes: None,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(ps, StatusCode::OK, "provision {emp_code} failed: {pjson}");
    let prov: ProvisionUserResponse = serde_json::from_value(pjson).unwrap();

    let (acts, act_json) = json_call(
        app,
        "POST",
        "/api/v1/auth/activate",
        None,
        Some(
            serde_json::to_value(ActivateAccountRequest {
                employee_code: emp_code.to_string(),
                activation_code: prov.activation_code,
                new_password: "HospitalUser#2026".to_string(),
                device: dummy_device(client_device_id, emp_code),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(
        acts,
        StatusCode::OK,
        "activate {emp_code} failed: {act_json}"
    );
    serde_json::from_value(act_json).unwrap()
}

#[tokio::test]
async fn phase_x_full_acceptance_flow() {
    let (app, relay_pk_bytes, using_pg) = setup_app().await;
    eprintln!("phase_x_full_acceptance_flow backend=postgres:{using_pg}");

    // 1. Admin login (Ed25519 JWT)
    let (s_adm, adm_json) = json_call(
        &app,
        "POST",
        "/api/v1/auth/login",
        None,
        Some(
            serde_json::to_value(LoginRequest {
                employee_code: "ADMIN001".to_string(),
                password: "Admin#2026!".to_string(),
                totp_code: None,
                tfa_ticket: None,
                device: dummy_device(Uuid::now_v7(), "ADMIN-PC"),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_adm, StatusCode::OK, "{adm_json}");
    let admin: AuthResponse = serde_json::from_value(adm_json).unwrap();

    let (s_depts, djson) = json_call(
        &app,
        "GET",
        "/api/v1/org/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_depts, StatusCode::OK);
    let depts: Vec<DepartmentDto> = serde_json::from_value(djson).unwrap();
    let dept_id = depts[0].id;

    let bs_client_dev_id = Uuid::now_v7();
    let suffix = &Uuid::now_v7().simple().to_string()[..6].to_uppercase();
    let it_code = format!("IT{suffix}");
    let bs_code = format!("BS{suffix}");
    let dev_code = format!(
        "901{:06}",
        (Utc::now().timestamp_subsec_micros() % 900_000) + 100_000
    );

    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        &it_code,
        "Ky thuat vien CNTT",
        UserRole::Staff,
        POS_IT_TECH,
        Uuid::now_v7(),
    )
    .await;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        &bs_code,
        "Bac si Truc",
        UserRole::Doctor,
        POS_DOCTOR,
        bs_client_dev_id,
    )
    .await;

    // 2. Direct Chat persistence (encrypted at rest)
    let (s_conv, conv_json) = json_call(
        &app,
        "POST",
        "/api/v1/conversations",
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(CreateConversationRequest {
                conv_type: ConversationType::Direct,
                title: None,
                member_ids: vec![tech.user_id],
                department_id: Some(dept_id),
                is_e2ee: false,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_conv, StatusCode::OK, "{conv_json}");
    let conv: ConversationSummaryDto = serde_json::from_value(conv_json).unwrap();

    let (s_msg, msg_json) = json_call(
        &app,
        "POST",
        &format!("/api/v1/conversations/{}/messages", conv.id),
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(SendMessageHttpRequest {
                client_msg_id: Uuid::now_v7(),
                kind: MessageKind::Text,
                body: "Nho CNTT ho tro may in phong 204".to_string(),
                reply_to_id: None,
                is_urgent: false,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_msg, StatusCode::OK, "{msg_json}");

    let (s_hist, hist_json) = json_call(
        &app,
        "GET",
        &format!("/api/v1/conversations/{}/messages", conv.id),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_hist, StatusCode::OK, "{hist_json}");
    assert!(hist_json.to_string().contains("may in phong 204"));

    // 3. Machine Principal registration + signed User↔Device binding + F8 ticket
    let now = Utc::now().timestamp();
    let machine_key = SigningKey::from_bytes(&[77u8; 32]);
    let pk_b64 = URL_SAFE_NO_PAD.encode(machine_key.verifying_key().to_bytes());
    let reg_bytes = machine_register_signing_bytes(&dev_code, "GUID-PHASE-X", &pk_b64, now);
    let reg_sig = URL_SAFE_NO_PAD.encode(machine_key.sign(&reg_bytes).to_bytes());
    let (s_reg, reg_json) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(
            serde_json::to_value(MachineRegisterRequest {
                device_code: dev_code.clone(),
                machine_guid: "GUID-PHASE-X".to_string(),
                hostname: format!("PC-{dev_code}"),
                os_version: "Windows 11 Pro".to_string(),
                agent_version: "1.0.0".to_string(),
                machine_public_key_b64: pk_b64,
                timestamp_unix: now,
                signature_b64: reg_sig,
                ip_address: None,
                managed_password: None,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_reg, StatusCode::OK, "{reg_json}");
    let device_token = reg_json["device_token"].as_str().unwrap().to_string();

    let nonce = Uuid::now_v7().to_string();
    let bind_bytes =
        device_binding_signing_bytes(&dev_code, doctor.user_id, bs_client_dev_id, &nonce, now);
    let bind_sig = URL_SAFE_NO_PAD.encode(machine_key.sign(&bind_bytes).to_bytes());
    let (s_bind, bind_json) = json_call(
        &app,
        "POST",
        "/api/v1/sessions/bind-device",
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(SignedDeviceBinding {
                device_code: dev_code.clone(),
                user_id: doctor.user_id,
                client_device_id: bs_client_dev_id,
                nonce,
                issued_at_unix: now,
                machine_signature_b64: bind_sig,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_bind, StatusCode::OK, "{bind_json}");

    let (s_ticket, ticket_json) = json_call(
        &app,
        "POST",
        "/api/support/ticket",
        Some(&doctor.access_token),
        Some(serde_json::json!({
            "device_code": dev_code,
            "hostname": format!("PC-{dev_code}"),
            "category": "printer",
            "priority": "urgent",
            "description": "Khong in duoc phieu xet nghiem phong 204"
        })),
    )
    .await;
    assert_eq!(s_ticket, StatusCode::OK, "{ticket_json}");
    let ticket_id = ticket_json["data"]["id"].as_i64().unwrap();

    let (s_claim, claim_json) = json_call(
        &app,
        "POST",
        &format!("/admin/support/tickets/{ticket_id}/claim"),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_claim, StatusCode::OK, "{claim_json}");

    // 4. 1-touch Remote Session from Chat (targeting user_id) -> live workspace_relay WS
    let req_user_target = serde_json::to_value(RemoteSessionRequest {
        target: RemoteSessionTarget::UserId {
            user_id: doctor.user_id,
        },
        mode: "desktop".to_string(),
        support_ticket_id: Some(ticket_id),
    })
    .unwrap();
    let (s_tok, tok_json) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(req_user_target.clone()),
    )
    .await;
    assert_eq!(s_tok, StatusCode::OK, "{tok_json}");
    let issued: RemoteSessionIssuedResponse = serde_json::from_value(tok_json).unwrap();
    assert_eq!(issued.target_device_code, dev_code);

    let relay = start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: Vec::new(),
        ed25519_verifying_key: Some(relay_pk_bytes),
        internal_secret: "phase-x-relay-secret".to_string(),
        max_queue_frames: 64,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    })
    .await
    .unwrap();

    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", relay.ws_addr))
        .await
        .unwrap();
    host_ws
        .send(WsMessage::Binary(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::HostRegister {
                    device_code: dev_code.clone(),
                    device_token,
                    hostname: format!("PC-{dev_code}"),
                    os: "windows".to_string(),
                    arch: "x64".to_string(),
                    agent_version: "1.0.0".to_string(),
                    is_vip: false,
                    lan_ips: vec!["172.16.3.100".to_string()],
                },
            )
            .unwrap()
            .encode()
            .unwrap(),
        ))
        .await
        .unwrap();
    let _ = host_ws.next().await.unwrap().unwrap();

    let (mut viewer_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/signal", relay.ws_addr))
        .await
        .unwrap();
    viewer_ws
        .send(WsMessage::Binary(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::SessionOpen {
                    session_id: issued.session_id.to_string(),
                    target_device_code: issued.target_device_code.clone(),
                    session_token: issued.relay_token,
                    mode: SessionMode::Desktop,
                },
            )
            .unwrap()
            .encode()
            .unwrap(),
        ))
        .await
        .unwrap();
    let inc_raw = match host_ws.next().await.unwrap().unwrap() {
        WsMessage::Binary(b) => b,
        _ => panic!("expected binary frame"),
    };
    let mut ibuf = bytes::BytesMut::from(inc_raw.as_ref());
    let inc_msg: SignalingMsg = Frame::decode(&mut ibuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(
        inc_msg,
        SignalingMsg::SessionIncoming {
            session_id,
            auto_auth_allowed: true,
            ..
        } if session_id == issued.session_id.to_string()
    ));
    relay.shutdown();

    // 5. VIP RBAC fail-closed (403 -> grant allowlist -> 200)
    let (s_vip, vip_json) = json_call(
        &app,
        "PUT",
        &format!("/api/v1/admin/devices/{dev_code}/vip"),
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true })),
    )
    .await;
    assert_eq!(s_vip, StatusCode::OK, "{vip_json}");

    let (s_deny, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(req_user_target.clone()),
    )
    .await;
    assert_eq!(s_deny, StatusCode::FORBIDDEN);

    let (s_grant, _) = json_call(
        &app,
        "POST",
        &format!(
            "/api/v1/admin/devices/{dev_code}/vip-access/{}",
            tech.user_id
        ),
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_grant, StatusCode::OK);

    let (s_allow, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(req_user_target),
    )
    .await;
    assert_eq!(s_allow, StatusCode::OK);

    // 6. Logout clears user session & unbinds active device while host remains registered
    let (s_unbind, ujson) = json_call(
        &app,
        "POST",
        "/api/v1/sessions/unbind-device",
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(UnbindDeviceRequest {
                device_code: dev_code.clone(),
                client_device_id: bs_client_dev_id,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_unbind, StatusCode::OK);
    assert_eq!(ujson["unbound"], true);

    let (s_logout, _) = json_call(
        &app,
        "POST",
        "/api/v1/auth/logout",
        Some(&doctor.access_token),
        None,
    )
    .await;
    assert_eq!(s_logout, StatusCode::OK);

    let (s_me_revoked, _) = json_call(
        &app,
        "GET",
        "/api/v1/auth/me",
        Some(&doctor.access_token),
        None,
    )
    .await;
    assert_eq!(s_me_revoked, StatusCode::UNAUTHORIZED);

    let (s_gone, _) = json_call(
        &app,
        "GET",
        &format!("/api/v1/users/{}/active-device", doctor.user_id),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_gone, StatusCode::NOT_FOUND);

    let (s_devs, devs_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_devs, StatusCode::OK, "{devs_json}");
    assert!(devs_json.to_string().contains(&dev_code));

    // 7. Immutable Audit Log hash-chain verification
    let (s_verify, verify_json) = json_call(
        &app,
        "GET",
        "/api/v1/admin/audit-logs/verify",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_verify, StatusCode::OK, "{verify_json}");
    assert_eq!(
        verify_json["valid"], true,
        "audit chain invalid: {verify_json}"
    );
    assert!(verify_json["checked_count"].as_i64().unwrap_or(0) >= 8);
}
