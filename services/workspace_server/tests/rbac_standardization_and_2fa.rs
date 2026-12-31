use axum::{
    body::{Body, to_bytes},
    http::{Method, Request, StatusCode, header},
};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chrono::Utc;
use ed25519_dalek::{Signer, SigningKey};
use rand::rngs::OsRng;
use shared_protocol::auth::{
    ConfirmTfaEnrollRequest, DeviceRegistration, LoginRequest, POS_ADMIN_IT, POS_STAFF,
    POS_SUPER_ADMIN,
};
use shared_protocol::workspace_identity::{
    MachineRegisterRequest, RemoteSessionRequest, RemoteSessionTarget,
    machine_register_signing_bytes,
};
use tower::ServiceExt;
use uuid::Uuid;
use workspace_server::{
    build_router,
    config::AppConfig,
    modules::auth::totp_code_at,
    state::{AppState, SecurityContext},
    store::MemoryStore,
};

fn base32_decode_test(encoded: &str) -> Vec<u8> {
    let mut out = Vec::new();
    let mut buf: u16 = 0;
    let mut bits: u8 = 0;
    for ch in encoded.bytes() {
        let up = ch.to_ascii_uppercase();
        let val = match up {
            b'A'..=b'Z' => up - b'A',
            b'2'..=b'7' => 26 + (up - b'2'),
            _ => continue,
        };
        buf = (buf << 5) | u16::from(val);
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push(((buf >> bits) & 0xFF) as u8);
        }
    }
    out
}

fn current_totp(secret_b32: &str) -> String {
    let secret = base32_decode_test(secret_b32);
    let step = Utc::now().timestamp().max(0) as u64 / 30;
    totp_code_at(&secret, step)
}

fn test_device() -> DeviceRegistration {
    DeviceRegistration {
        device_id: Uuid::now_v7(),
        machine_name: "TEST-WS".to_string(),
        os_platform: "windows".to_string(),
        app_version: "1.0.0".to_string(),
    }
}

async fn send_json(
    app: &axum::Router,
    method: Method,
    uri: &str,
    bearer: Option<&str>,
    body: serde_json::Value,
) -> (StatusCode, serde_json::Value) {
    let mut builder = Request::builder()
        .method(method)
        .uri(uri)
        .header(header::CONTENT_TYPE, "application/json");
    if let Some(tok) = bearer {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {tok}"));
    }
    let req = builder
        .body(Body::from(serde_json::to_vec(&body).unwrap()))
        .unwrap();
    let resp = app.clone().oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = to_bytes(resp.into_body(), 2 * 1024 * 1024).await.unwrap();
    let val = serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null);
    (status, val)
}

async fn setup_app(enforce_admin_2fa: bool) -> (axum::Router, AppState) {
    let cfg = AppConfig {
        enforce_admin_2fa,
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&cfg).unwrap();
    let mem = MemoryStore::new();
    mem.seed_dev_defaults(&security.envelope).await.unwrap();
    let state = AppState::new_memory(cfg, mem, security);
    let app = build_router(state.clone());
    (app, state)
}

async fn enroll_and_login(app: &axum::Router, emp: &str, pw: &str) -> (String, String) {
    let dev = test_device();
    let (st, resp) = send_json(
        app,
        Method::POST,
        "/api/v1/auth/login",
        None,
        serde_json::to_value(LoginRequest {
            employee_code: emp.to_string(),
            password: pw.to_string(),
            totp_code: None,
            tfa_ticket: None,
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "login failed: {resp}");
    if resp.get("require_tfa_setup").and_then(|v| v.as_bool()) == Some(true) {
        let ticket = resp["tfa_setup_ticket"].as_str().unwrap().to_string();
        let secret = resp["tfa_secret"].as_str().unwrap().to_string();
        let code = current_totp(&secret);
        let (cst, cresp) = send_json(
            app,
            Method::POST,
            "/api/v1/auth/2fa/enroll-confirm",
            None,
            serde_json::to_value(ConfirmTfaEnrollRequest {
                tfa_setup_ticket: ticket,
                totp_code: code,
                device: dev,
            })
            .unwrap(),
        )
        .await;
        assert_eq!(cst, StatusCode::OK, "enroll failed: {cresp}");
        return (cresp["access_token"].as_str().unwrap().to_string(), secret);
    }
    (
        resp["access_token"].as_str().unwrap().to_string(),
        String::new(),
    )
}

#[tokio::test]
async fn rbac_hierarchy_vip_separation_and_no_wa_perm() {
    let (app, _state) = setup_app(false).await;
    let (super_tok, _) = enroll_and_login(&app, "ADMIN001", "Admin#2026!").await;

    // Register a VIP device via Machine Principal
    let key = SigningKey::generate(&mut OsRng);
    let device_code = "999000111";
    let guid = "vip-guid-1";
    let ts = Utc::now().timestamp();
    let pk_b64 = URL_SAFE_NO_PAD.encode(key.verifying_key().to_bytes());
    let msg = machine_register_signing_bytes(device_code, guid, &pk_b64, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(key.sign(&msg).to_bytes());
    let (rst, _rresp) = send_json(
        &app,
        Method::POST,
        "/api/v1/agent/register",
        None,
        serde_json::to_value(MachineRegisterRequest {
            device_code: device_code.to_string(),
            machine_guid: guid.to_string(),
            hostname: "PC-BGD-01".to_string(),
            os_version: "Windows 11".to_string(),
            agent_version: "2.0.0".to_string(),
            machine_public_key_b64: pk_b64,
            timestamp_unix: ts,
            signature_b64: sig_b64,
            ip_address: None,
            managed_password: None,
        })
        .unwrap(),
    )
    .await;
    assert_eq!(rst, StatusCode::OK);

    // SUPER_ADMIN marks device as VIP
    let (st, _) = send_json(
        &app,
        Method::PUT,
        "/api/v1/admin/devices/999000111/vip",
        Some(&super_tok),
        serde_json::json!({ "is_vip": true }),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Create ADMIN_IT user (level 10)
    let (st, add_admin_it) = send_json(
        &app,
        Method::POST,
        "/admin/users/add",
        Some(&super_tok),
        serde_json::json!({
            "username": "ADMIN_IT_01",
            "name": "Quản trị CNTT",
            "password": "Password#2026!",
            "position_id": POS_ADMIN_IT.to_string(),
            "permissions": ["devices:vip_manage", "devices:vip_override", "users:manage_admin"]
        }),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "create ADMIN_IT: {add_admin_it}");
    let admin_it_id = add_admin_it["data"]["id"].as_i64().unwrap();

    // Verify no WA_PERM_* position was created despite arbitrary permissions array
    let (st, positions) = send_json(
        &app,
        Method::GET,
        "/api/v1/admin/positions",
        Some(&super_tok),
        serde_json::json!({}),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let pos_arr = positions.as_array().unwrap();
    assert!(
        !pos_arr
            .iter()
            .any(|p| p["code"].as_str().unwrap_or("").starts_with("WA_PERM_")),
        "WA_PERM_* must never be created"
    );

    let (admin_it_tok, _) = enroll_and_login(&app, "ADMIN_IT_01", "Password#2026!").await;

    // 1. ADMIN_IT CANNOT toggle VIP flag or VIP allowlist (requires devices:vip_manage)
    let (st, _) = send_json(
        &app,
        Method::PUT,
        "/api/v1/admin/devices/999000111/vip",
        Some(&admin_it_tok),
        serde_json::json!({ "is_vip": false }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/devices/999000111/vip-access",
        Some(&admin_it_tok),
        serde_json::json!({ "is_vip": false, "user_ids": [] }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 2. ADMIN_IT CANNOT initiate remote session on VIP device without allowlist (no devices:vip_override)
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/api/v1/remote/session-token",
        Some(&admin_it_tok),
        serde_json::to_value(RemoteSessionRequest {
            target: RemoteSessionTarget::DeviceCode {
                device_code: "999000111".to_string(),
            },
            mode: "desktop".to_string(),
            support_ticket_id: None,
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 3. ADMIN_IT CANNOT edit/delete SUPER_ADMIN or assign SUPER_ADMIN/ADMIN_IT roles
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/edit",
        Some(&admin_it_tok),
        serde_json::json!({ "id": 1, "name": "Hacked" }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/delete",
        Some(&admin_it_tok),
        serde_json::json!({ "ids": [1] }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/add",
        Some(&admin_it_tok),
        serde_json::json!({
            "username": "ESCALATE01",
            "password": "Password#2026!",
            "position_id": POS_SUPER_ADMIN.to_string()
        }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 4. ADMIN_IT CANNOT create custom position containing permissions it does not own
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/api/v1/admin/positions",
        Some(&admin_it_tok),
        serde_json::json!({
            "code": "SNEAKY_ROLE",
            "name": "Sneaky",
            "level": 50,
            "permissions": ["devices:vip_manage"]
        }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 5. Last active SUPER_ADMIN cannot be demoted, locked, or deleted even by itself
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/edit",
        Some(&super_tok),
        serde_json::json!({ "id": 1, "position_id": POS_STAFF.to_string() }),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);

    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/edit",
        Some(&super_tok),
        serde_json::json!({ "id": 1, "status": 0 }),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);

    // 6. Custom non-admin role with users:manage + audit:view works WITHOUT role==admin
    let (st, custom_pos) = send_json(
        &app,
        Method::POST,
        "/api/v1/admin/positions",
        Some(&super_tok),
        serde_json::json!({
            "code": "HR_AUDIT",
            "name": "Nhân sự & Kiểm toán",
            "level": 45,
            "permissions": ["users:manage", "audit:view"]
        }),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "custom pos: {custom_pos}");
    let hr_pos_id = custom_pos["id"].as_str().unwrap();

    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/add",
        Some(&super_tok),
        serde_json::json!({
            "username": "HR01",
            "password": "Password#2026!",
            "position_id": hr_pos_id
        }),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (hr_tok, _) = enroll_and_login(&app, "HR01", "Password#2026!").await;

    let (st, _) = send_json(
        &app,
        Method::GET,
        "/admin/users/list",
        Some(&hr_tok),
        serde_json::json!({}),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, _) = send_json(
        &app,
        Method::GET,
        "/admin/audit/list",
        Some(&hr_tok),
        serde_json::json!({}),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // HR01 cannot edit ADMIN_IT (level 10)
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/edit",
        Some(&hr_tok),
        serde_json::json!({ "id": admin_it_id, "name": "Nope" }),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn mandatory_admin_2fa_enrollment_and_login_verification() {
    let (app, _state) = setup_app(true).await;

    // 1. SUPER_ADMIN without 2FA receives require_tfa_setup and NO access_token
    let dev = test_device();
    let (st, resp) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/login",
        None,
        serde_json::to_value(LoginRequest {
            employee_code: "ADMIN001".to_string(),
            password: "Admin#2026!".to_string(),
            totp_code: None,
            tfa_ticket: None,
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(resp["require_tfa_setup"], true);
    assert!(resp.get("access_token").is_none());

    let setup_ticket = resp["tfa_setup_ticket"].as_str().unwrap().to_string();
    let secret = resp["tfa_secret"].as_str().unwrap().to_string();

    // 2. Wrong OTP on enroll-confirm returns 401
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/2fa/enroll-confirm",
        None,
        serde_json::to_value(ConfirmTfaEnrollRequest {
            tfa_setup_ticket: setup_ticket.clone(),
            totp_code: "000000".to_string(),
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::UNAUTHORIZED);

    // 3. Valid OTP enrolls 2FA and issues access_token
    let (st, enrolled) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/2fa/enroll-confirm",
        None,
        serde_json::to_value(ConfirmTfaEnrollRequest {
            tfa_setup_ticket: setup_ticket,
            totp_code: current_totp(&secret),
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "enroll failed: {enrolled}");
    let super_tok = enrolled["access_token"].as_str().unwrap().to_string();
    assert_eq!(enrolled["totp_enabled"], true);
    assert_eq!(enrolled["is_super_admin"], true);
    assert_eq!(enrolled["position_code"], "SUPER_ADMIN");

    // 4. Subsequent login with password only returns require_tfa + tfa_ticket and NO access_token
    let (st, ch) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/login",
        None,
        serde_json::to_value(LoginRequest {
            employee_code: "ADMIN001".to_string(),
            password: "Admin#2026!".to_string(),
            totp_code: None,
            tfa_ticket: None,
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(ch["require_tfa"], true);
    assert!(ch.get("access_token").is_none());
    let tfa_ticket = ch["tfa_ticket"].as_str().unwrap().to_string();

    // 5. Wrong OTP returns 401
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/login",
        None,
        serde_json::to_value(LoginRequest {
            employee_code: "ADMIN001".to_string(),
            password: String::new(),
            totp_code: Some("000000".to_string()),
            tfa_ticket: Some(tfa_ticket.clone()),
            device: dev.clone(),
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::UNAUTHORIZED);

    // 6. Valid OTP with tfa_ticket succeeds
    let (st, ok_login) = send_json(
        &app,
        Method::POST,
        "/api/v1/auth/login",
        None,
        serde_json::to_value(LoginRequest {
            employee_code: "ADMIN001".to_string(),
            password: String::new(),
            totp_code: Some(current_totp(&secret)),
            tfa_ticket: Some(tfa_ticket),
            device: dev,
        })
        .unwrap(),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "2fa login failed: {ok_login}");
    assert!(ok_login["access_token"].as_str().is_some());

    // 7. Attempting to disable 2FA on SUPER_ADMIN returns 400 Bad Request
    let (st, _) = send_json(
        &app,
        Method::POST,
        "/admin/users/edit",
        Some(&super_tok),
        serde_json::json!({
            "id": 1,
            "login_verify": "access_token"
        }),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);
}
