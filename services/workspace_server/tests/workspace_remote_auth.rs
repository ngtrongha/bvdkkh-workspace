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
use shared_protocol::org::DepartmentDto;
use shared_protocol::workspace_identity::{
    MachineRegisterRequest, RemoteSessionIssuedResponse, RemoteSessionRequest, RemoteSessionTarget,
    SignedDeviceBinding, UnbindDeviceRequest, device_binding_signing_bytes,
    machine_register_signing_bytes,
};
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
    store::MemoryStore,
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

async fn setup_app() -> (axum::Router, [u8; 32]) {
    let config = AppConfig {
        max_body_bytes: 5 * 1024 * 1024,
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&config).unwrap();
    let verifying_key_bytes = security.tokens.verifying_key_bytes();
    let mem = MemoryStore::new();
    mem.seed_dev_defaults(&security.envelope).await.unwrap();
    let app = build_router(AppState::new_memory(config, mem, security));
    (app, verifying_key_bytes)
}

fn dummy_device(name: &str) -> DeviceRegistration {
    DeviceRegistration {
        device_id: Uuid::now_v7(),
        machine_name: name.to_string(),
        os_platform: "windows".to_string(),
        app_version: "1.0.0".to_string(),
    }
}

async fn login_admin(app: &axum::Router) -> AuthResponse {
    let (status, json) = json_call(
        app,
        "POST",
        "/api/v1/auth/login",
        None,
        Some(
            serde_json::to_value(LoginRequest {
                employee_code: "ADMIN001".to_string(),
                password: "Admin#2026!".to_string(),
                totp_code: None,
                tfa_ticket: None,
                device: dummy_device("ADMIN-PC"),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "admin login failed: {json}");
    serde_json::from_value(json).unwrap()
}

async fn provision_and_activate(
    app: &axum::Router,
    admin_token: &str,
    dept_id: Uuid,
    emp_code: &str,
    full_name: &str,
    role: UserRole,
    position_id: Uuid,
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
    assert_eq!(ps, StatusCode::OK, "provision failed: {pjson}");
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
                device: dummy_device(emp_code),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(acts, StatusCode::OK, "activate failed: {act_json}");
    serde_json::from_value(act_json).unwrap()
}

fn signed_register_req(
    key: &SigningKey,
    device_code: &str,
    guid: &str,
    ts: i64,
) -> MachineRegisterRequest {
    let pk_b64 = URL_SAFE_NO_PAD.encode(key.verifying_key().to_bytes());
    let msg = machine_register_signing_bytes(device_code, guid, &pk_b64, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(key.sign(&msg).to_bytes());
    MachineRegisterRequest {
        device_code: device_code.to_string(),
        machine_guid: guid.to_string(),
        hostname: format!("PC-{device_code}"),
        os_version: "Windows 11 Pro".to_string(),
        agent_version: "1.0.0".to_string(),
        machine_public_key_b64: pk_b64,
        timestamp_unix: ts,
        signature_b64: sig_b64,
        ip_address: None,
        managed_password: None,
    }
}

fn signed_bind_req(
    machine_key: &SigningKey,
    device_code: &str,
    user_id: Uuid,
    client_device_id: Uuid,
    nonce: &str,
    ts: i64,
) -> SignedDeviceBinding {
    let msg = device_binding_signing_bytes(device_code, user_id, client_device_id, nonce, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(machine_key.sign(&msg).to_bytes());
    SignedDeviceBinding {
        device_code: device_code.to_string(),
        user_id,
        client_device_id,
        nonce: nonce.to_string(),
        issued_at_unix: ts,
        machine_signature_b64: sig_b64,
    }
}

#[tokio::test]
async fn machine_registration_verifies_signature_window_and_blocks_hijack() {
    let (app, _) = setup_app().await;
    let host_key = SigningKey::from_bytes(&[31u8; 32]);
    let attacker_key = SigningKey::from_bytes(&[32u8; 32]);
    let now = Utc::now().timestamp();

    // Valid registration
    let ok_req = signed_register_req(&host_key, "102938475", "GUID-102", now);
    let (st, body) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(&ok_req).unwrap()),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{body}");
    assert_eq!(body["device_code"], "102938475");
    assert!(body["device_token"].as_str().is_some());

    // Invalid signature rejected
    let mut bad_sig = signed_register_req(&host_key, "102938476", "GUID-103", now);
    bad_sig.hostname = "OK".to_string();
    bad_sig.machine_guid = "TAMPERED".to_string();
    let (st_bad, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(&bad_sig).unwrap()),
    )
    .await;
    assert_eq!(st_bad, StatusCode::UNAUTHORIZED);

    // Stale timestamp rejected
    let stale = signed_register_req(&host_key, "102938477", "GUID-104", now - 600);
    let (st_stale, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(&stale).unwrap()),
    )
    .await;
    assert_eq!(st_stale, StatusCode::UNAUTHORIZED);

    // Key hijack on existing device_code blocked (403)
    let hijack = signed_register_req(&attacker_key, "102938475", "GUID-EVIL", now);
    let (st_hijack, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(&hijack).unwrap()),
    )
    .await;
    assert_eq!(st_hijack, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn signed_device_binding_rbac_vip_and_live_ed25519_relay_e2e() {
    let (app, relay_pk_bytes) = setup_app().await;
    let admin = login_admin(&app).await;

    let (ds, djson) = json_call(
        &app,
        "GET",
        "/api/v1/org/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(ds, StatusCode::OK);
    let depts: Vec<DepartmentDto> = serde_json::from_value(djson).unwrap();
    let dept_id = depts[0].id;

    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BS001",
        "BS. Nguyen Van A",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "IT001",
        "KTV Tran Van B",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    let now = Utc::now().timestamp();
    let normal_key = SigningKey::from_bytes(&[41u8; 32]);
    let vip_key = SigningKey::from_bytes(&[42u8; 32]);

    // Register normal + VIP workstations
    let (s_reg, reg_normal_json) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(
            serde_json::to_value(signed_register_req(
                &normal_key,
                "200000001",
                "GUID-N1",
                now,
            ))
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_reg, StatusCode::OK);
    let normal_device_token = reg_normal_json["device_token"]
        .as_str()
        .unwrap()
        .to_string();

    let (s_vreg, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(
            serde_json::to_value(signed_register_req(&vip_key, "200000099", "GUID-VIP", now))
                .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_vreg, StatusCode::OK);

    // Only admin / DevicesVipOverride can mark device VIP
    let (s_vip_deny, _) = json_call(
        &app,
        "PUT",
        "/api/v1/admin/devices/200000099/vip",
        Some(&tech.access_token),
        Some(serde_json::json!({ "is_vip": true })),
    )
    .await;
    assert_eq!(s_vip_deny, StatusCode::FORBIDDEN);

    let (s_vip_ok, _) = json_call(
        &app,
        "PUT",
        "/api/v1/admin/devices/200000099/vip",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true })),
    )
    .await;
    assert_eq!(s_vip_ok, StatusCode::OK);

    // Spoofed device binding (signed by wrong key / tampered device_code) rejected
    let client_dev_id = Uuid::now_v7();
    let mut spoof_bind = signed_bind_req(
        &normal_key,
        "200000001",
        doctor.user_id,
        client_dev_id,
        "n-1",
        now,
    );
    spoof_bind.device_code = "200000099".to_string();
    let (s_spoof, _) = json_call(
        &app,
        "POST",
        "/api/v1/sessions/bind-device",
        Some(&doctor.access_token),
        Some(serde_json::to_value(&spoof_bind).unwrap()),
    )
    .await;
    assert_eq!(s_spoof, StatusCode::FORBIDDEN);

    // Valid signed binding succeeds
    let valid_bind = signed_bind_req(
        &normal_key,
        "200000001",
        doctor.user_id,
        client_dev_id,
        "n-2",
        now,
    );
    let (s_bind, bind_json) = json_call(
        &app,
        "POST",
        "/api/v1/sessions/bind-device",
        Some(&doctor.access_token),
        Some(serde_json::to_value(&valid_bind).unwrap()),
    )
    .await;
    assert_eq!(s_bind, StatusCode::OK, "{bind_json}");

    // Doctor cannot query active-device (missing DevicesView/DevicesControl)
    let (s_lookup_deny, _) = json_call(
        &app,
        "GET",
        &format!("/api/v1/users/{}/active-device", doctor.user_id),
        Some(&doctor.access_token),
        None,
    )
    .await;
    assert_eq!(s_lookup_deny, StatusCode::FORBIDDEN);

    // IT Tech CAN query doctor's active device
    let (s_lookup_ok, lookup_json) = json_call(
        &app,
        "GET",
        &format!("/api/v1/users/{}/active-device", doctor.user_id),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_lookup_ok, StatusCode::OK, "{lookup_json}");
    assert_eq!(lookup_json["device_code"], "200000001");

    // 1. Doctor denied remote control
    let (s_doc_rem, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(RemoteSessionRequest {
                target: RemoteSessionTarget::DeviceCode {
                    device_code: "200000001".to_string(),
                },
                mode: "desktop".to_string(),
                support_ticket_id: None,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_doc_rem, StatusCode::FORBIDDEN);

    // 2. IT Tech allowed to control doctor's machine BY USER ID (no popup!)
    let (s_tech_ok, tech_rem_json) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(
            serde_json::to_value(RemoteSessionRequest {
                target: RemoteSessionTarget::UserId {
                    user_id: doctor.user_id,
                },
                mode: "desktop".to_string(),
                support_ticket_id: Some(77),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_tech_ok, StatusCode::OK, "{tech_rem_json}");
    let issued: RemoteSessionIssuedResponse = serde_json::from_value(tech_rem_json).unwrap();
    assert_eq!(issued.target_device_code, "200000001");
    assert_eq!(issued.active_target_user_id, Some(doctor.user_id));
    assert!(!issued.is_vip_target);

    // 3. IT Tech denied on VIP device until allowlisted
    let vip_req = serde_json::to_value(RemoteSessionRequest {
        target: RemoteSessionTarget::DeviceCode {
            device_code: "200000099".to_string(),
        },
        mode: "desktop".to_string(),
        support_ticket_id: None,
    })
    .unwrap();
    let (s_tech_vip_deny, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(vip_req.clone()),
    )
    .await;
    assert_eq!(s_tech_vip_deny, StatusCode::FORBIDDEN);

    // Admin with devices:vip_override CAN control VIP directly
    let (s_adm_vip, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&admin.access_token),
        Some(vip_req.clone()),
    )
    .await;
    assert_eq!(s_adm_vip, StatusCode::OK);

    // Admin grants IT Tech allowlist access -> now allowed
    let (s_grant, _) = json_call(
        &app,
        "POST",
        &format!(
            "/api/v1/admin/devices/200000099/vip-access/{}",
            tech.user_id
        ),
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_grant, StatusCode::OK);
    let (s_tech_vip_ok, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
        Some(vip_req),
    )
    .await;
    assert_eq!(s_tech_vip_ok, StatusCode::OK);

    // 4. Live cross-service Ed25519 interop: workspace_relay configured ONLY with server's Ed25519 public key
    let relay = start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: Vec::new(),
        ed25519_verifying_key: Some(relay_pk_bytes),
        internal_secret: "relay-int-secret".to_string(),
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
                    device_code: "200000001".to_string(),
                    device_token: normal_device_token,
                    hostname: "PC-200000001".to_string(),
                    os: "windows".to_string(),
                    arch: "x64".to_string(),
                    agent_version: "1.0.0".to_string(),
                    is_vip: false,
                    lan_ips: vec!["10.0.10.2".to_string()],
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

    // 5. Unbind clears active-device lookup cleanly
    let (s_unbind, ujson) = json_call(
        &app,
        "POST",
        "/api/v1/sessions/unbind-device",
        Some(&doctor.access_token),
        Some(
            serde_json::to_value(UnbindDeviceRequest {
                device_code: "200000001".to_string(),
                client_device_id: client_dev_id,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_unbind, StatusCode::OK);
    assert_eq!(ujson["unbound"], true);

    let (s_gone, _) = json_call(
        &app,
        "GET",
        &format!("/api/v1/users/{}/active-device", doctor.user_id),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(s_gone, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn managed_device_password_encrypted_storage_and_rbac_fetch() {
    let (app, _) = setup_app().await;
    let admin = login_admin(&app).await;
    let (s_dept, dept_json) = json_call(
        &app,
        "GET",
        "/api/v1/org/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_dept, StatusCode::OK, "departments failed: {dept_json}");
    let depts: Vec<DepartmentDto> = serde_json::from_value(dept_json).unwrap();
    let dept_id = depts[0].id;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BSCRED1",
        "BS Test Cred",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "KTVCRED1",
        "KTV Test Cred",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    let key = SigningKey::from_bytes(&[88u8; 32]);
    let mut reg = signed_register_req(&key, "300000001", "GUID-CRED-1", Utc::now().timestamp());
    reg.ip_address = Some("10.0.1.199".to_string());
    let expected_pw = "Abc9Def2Ghi7";
    reg.managed_password = Some(expected_pw.to_string());

    let (s_reg, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(reg).unwrap()),
    )
    .await;
    assert_eq!(s_reg, StatusCode::OK);

    // Doctor lacks devices:control -> 403
    let (s_doc, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/device-credential",
        Some(&doctor.access_token),
        Some(serde_json::json!({ "device_code": "300000001" })),
    )
    .await;
    assert_eq!(s_doc, StatusCode::FORBIDDEN);

    // Admin fetches by device_code
    let (s_adm_code, adm_code_json) = json_call(
        &app,
        "POST",
        "/api/v1/remote/device-credential",
        Some(&admin.access_token),
        Some(serde_json::json!({ "device_code": "300000001" })),
    )
    .await;
    assert_eq!(s_adm_code, StatusCode::OK);
    assert_eq!(adm_code_json["password"], expected_pw);

    // IT Tech fetches by ip_address
    let (s_tech_ip, tech_ip_json) = json_call(
        &app,
        "POST",
        "/api/v1/remote/device-credential",
        Some(&tech.access_token),
        Some(serde_json::json!({ "ip_address": "10.0.1.199" })),
    )
    .await;
    assert_eq!(s_tech_ip, StatusCode::OK);
    assert_eq!(tech_ip_json["device_code"], "300000001");
    assert_eq!(tech_ip_json["password"], expected_pw);

    // Session token issuance also includes device_password
    let (s_tok, tok_json) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&admin.access_token),
        Some(
            serde_json::to_value(RemoteSessionRequest {
                target: RemoteSessionTarget::DeviceCode {
                    device_code: "300000001".to_string(),
                },
                mode: "desktop".to_string(),
                support_ticket_id: None,
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(s_tok, StatusCode::OK);
    assert_eq!(tok_json["device_password"], expected_pw);

    // Audit log must NEVER contain plaintext password
    let (s_audit, audit_json) = json_call(
        &app,
        "GET",
        "/api/v1/admin/audit-logs",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_audit, StatusCode::OK);
    assert!(
        !audit_json.to_string().contains(expected_pw),
        "audit log leaked plaintext device password!"
    );

    // Mark VIP -> non-allowlisted tech gets 403
    let (s_vip, _) = json_call(
        &app,
        "PUT",
        "/api/v1/admin/devices/300000001/vip",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true })),
    )
    .await;
    assert_eq!(s_vip, StatusCode::OK);

    let (s_vip_denied, _) = json_call(
        &app,
        "POST",
        "/api/v1/remote/device-credential",
        Some(&tech.access_token),
        Some(serde_json::json!({ "device_code": "300000001" })),
    )
    .await;
    assert_eq!(s_vip_denied, StatusCode::FORBIDDEN);
}

#[test]
fn security_verify_password_accepts_legacy_bcrypt_and_rejects_plaintext() {
    let hash = bcrypt::hash("LegacyPass#2026", 4).expect("bcrypt hash");
    assert!(workspace_server::security::is_legacy_bcrypt_hash(&hash));
    assert!(workspace_server::security::verify_password("LegacyPass#2026", &hash).unwrap());
    assert!(!workspace_server::security::verify_password("WrongPass", &hash).unwrap());
    assert!(!workspace_server::security::verify_password("plain", "plain").unwrap());
}

#[tokio::test]
async fn legacy_compat_session_token_endpoint_accepts_flat_payload_and_fails_closed() {
    let (app, _) = setup_app().await;
    let admin = login_admin(&app).await;
    let (s_dept, dept_json) = json_call(
        &app,
        "GET",
        "/api/v1/org/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(s_dept, StatusCode::OK, "departments failed: {dept_json}");
    let depts: Vec<DepartmentDto> = serde_json::from_value(dept_json).unwrap();
    let dept_id = depts[0].id;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BSCOMPAT1",
        "BS Test Compat",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "KTVCOMPAT1",
        "KTV Test Compat",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    let key = SigningKey::from_bytes(&[91u8; 32]);
    let reg = signed_register_req(&key, "400000001", "GUID-COMPAT-1", Utc::now().timestamp());
    let (s_reg, _) = json_call(
        &app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(reg).unwrap()),
    )
    .await;
    assert_eq!(s_reg, StatusCode::OK);

    // Authorized tech using legacy flat payload + file_transfer mode gets both canonical and compat fields
    let (s_ok, ok_json) = json_call(
        &app,
        "POST",
        "/api/remote/session-token",
        Some(&tech.access_token),
        Some(serde_json::json!({
            "target_device_code": "400000001",
            "mode": "file_transfer",
        })),
    )
    .await;
    assert_eq!(s_ok, StatusCode::OK, "{ok_json}");
    let relay_tok = ok_json["relay_token"].as_str().unwrap_or("");
    let session_tok = ok_json["session_token"].as_str().unwrap_or("");
    assert!(!relay_tok.is_empty());
    assert_eq!(relay_tok, session_tok);
    assert_eq!(ok_json["target_device_code"], "400000001");
    assert_eq!(ok_json["is_vip"], false);
    assert_eq!(ok_json["is_vip_target"], false);
    assert_eq!(ok_json["auto_auth_allowed"], true);
    assert!(
        ok_json["endpoints"]["lan_ws"]
            .as_str()
            .is_some_and(|s| !s.is_empty())
    );

    // Unauthorized doctor using legacy flat payload is denied fail-closed (403)
    let (s_doc, _) = json_call(
        &app,
        "POST",
        "/api/remote/session-token",
        Some(&doctor.access_token),
        Some(serde_json::json!({
            "target_device_code": "400000001",
            "mode": "file_transfer",
        })),
    )
    .await;
    assert_eq!(s_doc, StatusCode::FORBIDDEN);

    // VIP device denies non-allowlisted tech on legacy compat endpoint as well (403)
    let (s_vip, _) = json_call(
        &app,
        "PUT",
        "/api/v1/admin/devices/400000001/vip",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true })),
    )
    .await;
    assert_eq!(s_vip, StatusCode::OK);

    let (s_vip_deny, _) = json_call(
        &app,
        "POST",
        "/api/remote/session-token",
        Some(&tech.access_token),
        Some(serde_json::json!({
            "target_device_code": "400000001",
            "mode": "desktop",
        })),
    )
    .await;
    assert_eq!(s_vip_deny, StatusCode::FORBIDDEN);
}
