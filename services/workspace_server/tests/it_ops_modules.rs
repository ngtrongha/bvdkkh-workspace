use axum::{
    body::Body,
    http::{Request, StatusCode},
};
use base64::{
    Engine as _,
    engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD},
};
use chrono::{Duration, Utc};
use ed25519_dalek::{Signer, SigningKey};
use futures_util::StreamExt;
use http_body_util::BodyExt;
use shared_protocol::auth::{
    ActivateAccountRequest, AuthResponse, DeviceRegistration, LoginRequest, POS_DOCTOR,
    POS_IT_TECH, ProvisionUserRequest, ProvisionUserResponse, UserRole,
};
use shared_protocol::org::DepartmentDto;
use shared_protocol::workspace_identity::{
    MachineRegisterRequest, RemoteSessionRequest, RemoteSessionTarget,
    machine_register_signing_bytes,
};
use std::path::PathBuf;
use tokio::net::TcpListener;
use tokio_tungstenite::connect_async;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use tower::ServiceExt;
use uuid::Uuid;
use workspace_server::{
    build_router,
    config::AppConfig,
    modules::it_ops::tasks::validate_lan_ollama_url,
    state::{AppState, SecurityContext},
    store::MemoryStore,
};

struct TempDirs(PathBuf);

impl TempDirs {
    fn new() -> Self {
        let base = std::env::temp_dir().join(format!("bvdkkh_it_ops_test_{}", Uuid::now_v7()));
        std::fs::create_dir_all(base.join("packages")).unwrap();
        std::fs::create_dir_all(base.join("wallpaper")).unwrap();
        std::fs::create_dir_all(base.join("tasks")).unwrap();
        Self(base)
    }
}

impl Drop for TempDirs {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

async fn setup_app() -> (axum::Router, TempDirs) {
    let dirs = TempDirs::new();
    let config = AppConfig {
        max_body_bytes: 5 * 1024 * 1024,
        packages_dir: dirs.0.join("packages"),
        wallpaper_dir: dirs.0.join("wallpaper"),
        task_attachments_dir: dirs.0.join("tasks"),
        turn_url: Some("turn:172.16.3.28:3478".to_string()),
        turn_shared_secret: Some("lan-turn-test-secret".to_string()),
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&config).unwrap();
    let mem = MemoryStore::new();
    mem.seed_dev_defaults(&security.envelope).await.unwrap();
    let app = build_router(AppState::new_memory(config, mem, security));
    (app, dirs)
}

async fn raw_call(
    app: &axum::Router,
    method: &str,
    uri: &str,
    token: Option<&str>,
    body: Option<serde_json::Value>,
) -> (StatusCode, String, Vec<u8>) {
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
    let ctype = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_string();
    let bytes = resp
        .into_body()
        .collect()
        .await
        .unwrap()
        .to_bytes()
        .to_vec();
    (status, ctype, bytes)
}

async fn json_call(
    app: &axum::Router,
    method: &str,
    uri: &str,
    token: Option<&str>,
    body: Option<serde_json::Value>,
) -> (StatusCode, serde_json::Value) {
    let (status, _, bytes) = raw_call(app, method, uri, token, body).await;
    let json = if bytes.is_empty() {
        serde_json::Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null)
    };
    (status, json)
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

async fn register_machine(app: &axum::Router, seed: u8, device_code: &str) -> String {
    register_machine_with_version(app, seed, device_code, "2.0.0").await
}

async fn register_machine_with_version(
    app: &axum::Router,
    seed: u8,
    device_code: &str,
    agent_version: &str,
) -> String {
    let key = SigningKey::from_bytes(&[seed; 32]);
    let ts = Utc::now().timestamp();
    let guid = format!("GUID-{device_code}");
    let pk_b64 = URL_SAFE_NO_PAD.encode(key.verifying_key().to_bytes());
    let msg = machine_register_signing_bytes(device_code, &guid, &pk_b64, ts);
    let sig_b64 = URL_SAFE_NO_PAD.encode(key.sign(&msg).to_bytes());
    let req = MachineRegisterRequest {
        device_code: device_code.to_string(),
        machine_guid: guid,
        hostname: format!("PC-{device_code}"),
        os_version: "Windows 11 Pro".to_string(),
        agent_version: agent_version.to_string(),
        machine_public_key_b64: pk_b64,
        timestamp_unix: ts,
        signature_b64: sig_b64,
        ip_address: None,
        managed_password: None,
    };
    let (st, body) = json_call(
        app,
        "POST",
        "/api/v1/agent/register",
        None,
        Some(serde_json::to_value(req).unwrap()),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "register_machine failed: {body}");
    body["device_token"].as_str().unwrap().to_string()
}

async fn first_dept_id(app: &axum::Router, admin_token: &str) -> Uuid {
    let (st, json) = json_call(
        app,
        "GET",
        "/api/v1/org/departments",
        Some(admin_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let depts: Vec<DepartmentDto> = serde_json::from_value(json).unwrap();
    depts[0].id
}

#[tokio::test]
async fn devices_groups_vip_sessions_and_lan_webrtc_ice() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "IT001",
        "KTV Nguyen",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;
    register_machine(&app, 51, "300000001").await;

    // Devices list + versions + note update + disable/enable
    let (st, list_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{list_json}");
    assert_eq!(list_json["code"], 200);
    assert!(
        list_json["data"]["list"]
            .as_array()
            .unwrap()
            .iter()
            .any(|d| d["device_code"] == "300000001")
    );

    let (st, ver_json) = json_call(
        &app,
        "GET",
        "/admin/devices/versions",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{ver_json}");

    let (st, _) = json_call(
        &app,
        "PUT",
        "/admin/devices/300000001/note",
        Some(&admin.access_token),
        Some(serde_json::json!({ "note": "Phong Kham So 1" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/disable",
        Some(&admin.access_token),
        Some(serde_json::json!({ "device_codes": ["300000001"] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/enable",
        Some(&admin.access_token),
        Some(serde_json::json!({ "device_codes": ["300000001"] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Groups CRUD + assign
    let (st, grp_json) = json_call(
        &app,
        "POST",
        "/admin/device-groups/add",
        Some(&admin.access_token),
        Some(serde_json::json!({ "name": "Khoa Noi", "department_id": dept_id })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{grp_json}");
    let guid = grp_json["data"]["guid"].as_str().unwrap().to_string();

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/assign-group",
        Some(&admin.access_token),
        Some(serde_json::json!({ "group_guid": guid, "device_codes": ["300000001"] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, acc_json) = json_call(
        &app,
        "GET",
        "/api/device-group/accessible",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{acc_json}");
    assert_eq!(acc_json["data"].as_array().unwrap().len(), 1);

    // VIP access: IT_TECH forbidden, ADMIN_IT allowed
    let (st_deny, _) = json_call(
        &app,
        "POST",
        "/admin/devices/300000001/vip-access",
        Some(&tech.access_token),
        Some(serde_json::json!({ "is_vip": true, "user_ids": [tech.user_id] })),
    )
    .await;
    assert_eq!(st_deny, StatusCode::FORBIDDEN);

    let (st_ok, vip_json) = json_call(
        &app,
        "POST",
        "/admin/devices/300000001/vip-access",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true, "user_ids": [tech.user_id] })),
    )
    .await;
    assert_eq!(st_ok, StatusCode::OK, "{vip_json}");

    // Remote session issuance -> list -> kill
    let (st, sess_issued) = json_call(
        &app,
        "POST",
        "/api/v1/remote/session-token",
        Some(&tech.access_token),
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
    assert_eq!(st, StatusCode::OK, "{sess_issued}");
    let session_id = sess_issued["session_id"].as_str().unwrap().to_string();

    let (st, slist) = json_call(
        &app,
        "GET",
        "/admin/sessions/list",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{slist}");
    assert!(!slist["data"]["list"].as_array().unwrap().is_empty());

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/sessions/kill",
        Some(&admin.access_token),
        Some(serde_json::json!({ "session_id": session_id })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Audit lists
    let (st, audit_json) = json_call(
        &app,
        "GET",
        "/admin/audit/list",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{audit_json}");
    let (st, ft_json) = json_call(
        &app,
        "GET",
        "/admin/audit/file-transfer-list",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{ft_json}");

    // LAN-only WebRTC ICE (zero public STUN)
    let (st, ice_json) = json_call(
        &app,
        "GET",
        "/api/webrtc/ice-servers",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{ice_json}");
    assert_eq!(ice_json["data"]["lan_only"], true);
    let ice_str = ice_json.to_string();
    assert!(ice_str.contains("turn:172.16.3.28:3478"));
    assert!(!ice_str.contains("google.com"));
    assert!(!ice_str.contains("cloudflare"));
}

#[tokio::test]
async fn deployment_validation_live_ws_push_status_log_and_wol() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let device_token = register_machine(&app, 52, "300000002").await;
    let other_token = register_machine(&app, 53, "300000099").await;

    let valid_sha = "a".repeat(64);
    // Reject bad sha256
    let (st_bad_sha, _) = json_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "name": "HIS Patch",
            "version": "1.0.1",
            "file_name": "his-patch.msi",
            "sha256": "not-a-sha256",
            "install_command": "msiexec /i his-patch.msi /qn"
        })),
    )
    .await;
    assert_eq!(st_bad_sha, StatusCode::BAD_REQUEST);

    // Reject path traversal filename
    let (st_trav, _) = json_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "name": "Evil",
            "version": "1.0.1",
            "file_name": "../evil.exe",
            "sha256": valid_sha,
            "install_command": "evil.exe"
        })),
    )
    .await;
    assert_eq!(st_trav, StatusCode::BAD_REQUEST);

    // Create valid package
    let (st_pkg, pkg_json) = json_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "name": "HIS Patch",
            "version": "1.0.2",
            "file_name": "his-patch.msi",
            "file_size": 1024,
            "sha256": valid_sha,
            "install_command": "msiexec /i his-patch.msi /qn"
        })),
    )
    .await;
    assert_eq!(st_pkg, StatusCode::OK, "{pkg_json}");
    let pkg_id = pkg_json["data"]["id"].as_i64().unwrap();

    // Serve router over ephemeral TCP listener for live Agent WS push
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    let base = format!("http://{addr}");
    let client = reqwest::Client::new();

    // Connect agent WS with Ed25519 Machine Principal token
    let (mut ws, _) = connect_async(format!(
        "ws://{addr}/api/agent/deployment/ws?device_id=300000002&token={device_token}"
    ))
    .await
    .unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(50)).await;

    // Create deployment job -> triggers live WS push
    let job_resp: serde_json::Value = client
        .post(format!("{base}/admin/deployment/jobs"))
        .bearer_auth(&admin.access_token)
        .json(&serde_json::json!({
            "name": "Deploy HIS 1.0.2",
            "package_id": pkg_id,
            "target_type": "device",
            "device_codes": ["300000002"]
        }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(job_resp["code"], 200, "{job_resp}");
    assert_eq!(job_resp["data"]["pushed_live"], 1, "{job_resp}");
    let job_id = job_resp["data"]["job"]["id"].as_i64().unwrap();

    let pushed = tokio::time::timeout(std::time::Duration::from_secs(3), ws.next())
        .await
        .expect("timed out waiting for agent WS push")
        .unwrap()
        .unwrap();
    match pushed {
        WsMessage::Text(txt) => {
            assert!(
                txt.contains(&job_id.to_string()) || txt.contains("deploy"),
                "unexpected push payload: {txt}"
            );
        }
        other => panic!("expected text WS push, got {other:?}"),
    }

    // Negative security tests for Machine Principal enforcement
    let st_unauth_status = client
        .post(format!("{base}/api/agent/deployment/jobs/{job_id}/status"))
        .json(&serde_json::json!({
            "device_id": "300000002",
            "status": "success",
            "exit_code": 0,
            "message": "Unauthenticated"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(st_unauth_status.status(), reqwest::StatusCode::UNAUTHORIZED);

    let st_spoof_status = client
        .post(format!("{base}/api/agent/deployment/jobs/{job_id}/status"))
        .bearer_auth(&other_token)
        .json(&serde_json::json!({
            "device_id": "300000002",
            "status": "success",
            "exit_code": 0,
            "message": "Spoofed"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(st_spoof_status.status(), reqwest::StatusCode::FORBIDDEN);

    let st_spoof_sysinfo = client
        .post(format!("{base}/api/sysinfo"))
        .bearer_auth(&other_token)
        .json(&serde_json::json!({
            "device_code": "300000002",
            "hostname": "EVIL-HOST"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(st_spoof_sysinfo.status(), reqwest::StatusCode::FORBIDDEN);

    let st_unauth_dl = client
        .get(format!(
            "{base}/api/agent/deployment/packages/{pkg_id}/download"
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(st_unauth_dl.status(), reqwest::StatusCode::UNAUTHORIZED);

    let err_unauth_ws = connect_async(format!(
        "ws://{addr}/api/agent/deployment/ws?device_id=300000002"
    ))
    .await
    .expect_err("unauthenticated agent WS must be rejected");
    match err_unauth_ws {
        tokio_tungstenite::tungstenite::Error::Http(resp) => {
            assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);
        }
        other => panic!("expected HTTP 401 on unauthenticated agent WS, got {other:?}"),
    }

    let err_unauth_sig = connect_async(format!("ws://{addr}/api/webrtc/signal?peer_id=300000002"))
        .await
        .expect_err("unauthenticated webrtc signal WS must be rejected");
    match err_unauth_sig {
        tokio_tungstenite::tungstenite::Error::Http(resp) => {
            assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);
        }
        other => panic!("expected HTTP 401 on unauthenticated webrtc signal WS, got {other:?}"),
    }

    // Agent reports status & log with its own Machine Principal token
    let st_upd = client
        .post(format!("{base}/api/agent/deployment/jobs/{job_id}/status"))
        .bearer_auth(&device_token)
        .json(&serde_json::json!({
            "device_id": "300000002",
            "status": "success",
            "exit_code": 0,
            "message": "Installed cleanly"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(st_upd.status(), reqwest::StatusCode::OK);

    let st_log = client
        .post(format!("{base}/api/agent/deployment/jobs/{job_id}/log"))
        .bearer_auth(&device_token)
        .json(&serde_json::json!({
            "device_id": "300000002",
            "log_type": "stdout",
            "content": "msiexec completed with 0"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(st_log.status(), reqwest::StatusCode::OK);

    let stats: serde_json::Value = client
        .get(format!("{base}/admin/deployment/jobs/stats"))
        .bearer_auth(&admin.access_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(stats["code"], 200, "{stats}");

    // Dispatch WOL and verify logs + coverage
    let wol_resp: serde_json::Value = client
        .post(format!("{base}/admin/devices/300000002/wol"))
        .bearer_auth(&admin.access_token)
        .json(&serde_json::json!({
            "macs": ["AA:BB:CC:DD:EE:01"],
            "subnet": "172.16.3.255"
        }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(wol_resp["code"], 200, "{wol_resp}");
    assert_eq!(wol_resp["data"]["device_code"], "300000002");

    let wol_logs: serde_json::Value = client
        .get(format!("{base}/admin/devices/wol/logs"))
        .bearer_auth(&admin.access_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(wol_logs["data"].as_array().unwrap().len(), 1);

    let wol_cov: serde_json::Value = client
        .get(format!("{base}/admin/devices/wol/coverage"))
        .bearer_auth(&admin.access_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(wol_cov["code"], 200, "{wol_cov}");

    drop(ws);
    server.abort();
}

#[tokio::test]
async fn support_tickets_it_duty_and_strict_support_tv_token_scoping() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BS001",
        "BS. Tran",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "IT002",
        "KTV Le",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    // F8 ticket with Bearer JWT auto-populates requester_user_id & department_id
    let (st, tjson) = json_call(
        &app,
        "POST",
        "/api/support/ticket",
        Some(&doctor.access_token),
        Some(serde_json::json!({
            "device_code": "300000003",
            "category": "printer",
            "priority": "high",
            "description": "Khong in duoc phieu xet nghiem"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{tjson}");
    let ticket_id = tjson["data"]["id"].as_i64().unwrap();
    assert_eq!(
        tjson["data"]["requester_user_id"].as_str(),
        Some(doctor.user_id.to_string().as_str())
    );
    assert_eq!(
        tjson["data"]["department_id"].as_str(),
        Some(dept_id.to_string().as_str())
    );

    // IT Tech claims & resolves ticket
    let (st, _) = json_call(
        &app,
        "POST",
        &format!("/admin/support/tickets/{ticket_id}/claim"),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, upd_json) = json_call(
        &app,
        "PUT",
        &format!("/admin/support/tickets/{ticket_id}/status"),
        Some(&tech.access_token),
        Some(serde_json::json!({
            "status": "resolved",
            "resolution_note": "Da cai lai driver may in"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{upd_json}");
    assert_eq!(upd_json["data"]["status"], "resolved");

    // IT Duty shift + settings
    let starts_at = Utc::now();
    let ends_at = starts_at + Duration::hours(8);
    let (st, shift_json) = json_call(
        &app,
        "POST",
        "/admin/it-duty/shifts",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "user_id": tech.user_id,
            "starts_at": starts_at,
            "ends_at": ends_at
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{shift_json}");

    let (st, _) = json_call(
        &app,
        "PUT",
        "/admin/it-duty/settings",
        Some(&admin.access_token),
        Some(serde_json::json!({ "shift_start": "07:00", "completed_limit": 15 })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Issue Support TV token (`btv_...`)
    let (st, tv_tok_json) = json_call(
        &app,
        "POST",
        "/admin/it-duty/tv-tokens",
        Some(&admin.access_token),
        Some(serde_json::json!({ "name": "Phong Truc CNTT TV" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{tv_tok_json}");
    let tv_tok_id = tv_tok_json["data"]["id"].as_i64().unwrap();
    let tv_token = tv_tok_json["data"]["token"].as_str().unwrap().to_string();
    assert!(tv_token.starts_with("btv_"));

    // Allowed ONLY on GET /api/support-tv
    let (st_ok, snap) = json_call(&app, "GET", "/api/support-tv", Some(&tv_token), None).await;
    assert_eq!(st_ok, StatusCode::OK, "{snap}");
    assert_eq!(
        snap["data"]["completed_tickets"].as_array().unwrap().len(),
        1
    );

    // Negative security tests: btv_ token MUST get 401 everywhere else
    for (method, path) in [
        ("GET", "/admin/devices/list"),
        ("GET", "/api/v1/auth/me"),
        ("POST", "/api/support/ticket"),
        ("GET", "/api/v1/org/departments"),
    ] {
        let (st_deny, _) = json_call(&app, method, path, Some(&tv_token), None).await;
        assert_eq!(
            st_deny,
            StatusCode::UNAUTHORIZED,
            "btv_ token must be rejected on {method} {path}"
        );
    }

    // Revoking TV token invalidates GET /api/support-tv immediately
    let (st_rev, _) = json_call(
        &app,
        "DELETE",
        &format!("/admin/it-duty/tv-tokens/{tv_tok_id}"),
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_rev, StatusCode::OK);
    let (st_after, _) = json_call(&app, "GET", "/api/support-tv", Some(&tv_token), None).await;
    assert_eq!(st_after, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn wallpaper_privacy_settings_dashboard_tasks_and_pdf_ssrf_guard() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BS001",
        "BS. Pham",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "IT003",
        "KTV Do",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    // Wallpaper: bad magic bytes rejected (400)
    let (st_bad_img, _) = json_call(
        &app,
        "POST",
        "/admin/settings/wallpaper",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "image_base64": STANDARD.encode(b"not an image")
        })),
    )
    .await;
    assert_eq!(st_bad_img, StatusCode::BAD_REQUEST);

    // Valid minimal JPEG upload -> fetch image -> reset
    let jpeg_bytes = vec![0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, b'J', b'F', b'I', b'F'];
    let (st_wp, wp_json) = json_call(
        &app,
        "POST",
        "/admin/settings/wallpaper",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "image_base64": STANDARD.encode(&jpeg_bytes),
            "text_color": "#FFFFFF"
        })),
    )
    .await;
    assert_eq!(st_wp, StatusCode::OK, "{wp_json}");

    let (st_img, ctype, img_bytes) =
        raw_call(&app, "GET", "/api/wallpaper/image", None, None).await;
    assert_eq!(st_img, StatusCode::OK);
    assert!(
        ctype.contains("image/jpeg"),
        "unexpected content-type: {ctype}"
    );
    assert_eq!(img_bytes, jpeg_bytes);

    let (st_pub_wp, _) = json_call(&app, "GET", "/api/wallpaper", None, None).await;
    assert_eq!(st_pub_wp, StatusCode::OK);

    let (st_reset_wp, _) = json_call(
        &app,
        "POST",
        "/admin/settings/wallpaper/reset",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_reset_wp, StatusCode::OK);

    // Privacy screen + security settings + userinfo + air-gapped dashboard
    let (st_priv, _) = json_call(
        &app,
        "PUT",
        "/admin/settings/privacy-screen",
        Some(&admin.access_token),
        Some(serde_json::json!({ "enabled": true, "default_reason": "Bao tri HIS" })),
    )
    .await;
    assert_eq!(st_priv, StatusCode::OK);
    let (st_priv_pub, priv_pub) = json_call(&app, "GET", "/api/privacy-screen", None, None).await;
    assert_eq!(st_priv_pub, StatusCode::OK);
    assert_eq!(priv_pub["data"]["enabled"], true);

    let (st_sec, _) = json_call(
        &app,
        "PUT",
        "/admin/settings/security",
        Some(&admin.access_token),
        Some(serde_json::json!({ "session_timeout_minutes": 30 })),
    )
    .await;
    assert_eq!(st_sec, StatusCode::OK);

    let (st_ui, ui_json) = json_call(
        &app,
        "GET",
        "/admin/userinfo",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_ui, StatusCode::OK, "{ui_json}");

    for dash_path in [
        "/admin/dashboard/stat",
        "/admin/dashboard/line/charts",
        "/admin/dashboard/pie/charts",
        "/admin/dashboard/wol/stat",
        "/admin/dashboard/sessions/recent",
        "/admin/dashboard/server/config",
        "/admin/dashboard/server/connectivity",
    ] {
        let (st_d, djson) =
            json_call(&app, "GET", dash_path, Some(&admin.access_token), None).await;
        assert_eq!(
            st_d,
            StatusCode::OK,
            "dashboard {dash_path} failed: {djson}"
        );
    }

    // Manual Tasks CRUD -> assign -> feed -> claim -> start -> complete
    let (st_task, task_json) = json_call(
        &app,
        "POST",
        "/admin/tasks",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "title": "Kiem tra switch tang 3",
            "description": "Kiem tra port bi drop",
            "priority": "high"
        })),
    )
    .await;
    assert_eq!(st_task, StatusCode::OK, "{task_json}");
    let task_id = task_json["data"]["id"].as_i64().unwrap();

    let (st, _) = json_call(
        &app,
        "PUT",
        &format!("/admin/tasks/{task_id}/assignee"),
        Some(&admin.access_token),
        Some(serde_json::json!({ "assignee_user_id": tech.user_id })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st_feed, feed_json) = json_call(
        &app,
        "GET",
        "/api/tasks/assignment-feed",
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st_feed, StatusCode::OK, "{feed_json}");
    assert!(!feed_json["data"].as_array().unwrap().is_empty());

    for action in ["claim", "start", "complete"] {
        let (st_act, act_json) = json_call(
            &app,
            "POST",
            &format!("/admin/tasks/{task_id}/{action}"),
            Some(&tech.access_token),
            None,
        )
        .await;
        assert_eq!(st_act, StatusCode::OK, "task {action} failed: {act_json}");
    }

    // PDF Document Analysis: reject non-PDF magic bytes (400) & SSRF public host (403)
    let (st_bad_pdf, _) = json_call(
        &app,
        "POST",
        "/admin/tasks/document-analyses",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "file_name": "fake.pdf",
            "pdf_base64": STANDARD.encode(b"NOTPDF")
        })),
    )
    .await;
    assert_eq!(st_bad_pdf, StatusCode::BAD_REQUEST);

    let (st_ssrf, _) = json_call(
        &app,
        "POST",
        "/admin/tasks/document-analyses",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "file_name": "report.pdf",
            "pdf_base64": STANDARD.encode(b"%PDF-1.4\n%%EOF"),
            "ollama_url": "https://evil.example/api/generate"
        })),
    )
    .await;
    assert_eq!(st_ssrf, StatusCode::FORBIDDEN);

    let (st_pdf_ok, pdf_json) = json_call(
        &app,
        "POST",
        "/admin/tasks/document-analyses",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "file_name": "report.pdf",
            "pdf_base64": STANDARD.encode(b"%PDF-1.4\n%%EOF"),
            "ollama_url": "http://127.0.0.1:11434"
        })),
    )
    .await;
    assert_eq!(st_pdf_ok, StatusCode::OK, "{pdf_json}");

    // Direct unit checks for SSRF guard
    assert!(validate_lan_ollama_url("https://evil.example").is_err());
    assert!(validate_lan_ollama_url("http://8.8.8.8:11434").is_err());
    assert!(validate_lan_ollama_url("file:///etc/passwd").is_err());
    assert!(validate_lan_ollama_url("http://127.0.0.1:11434").is_ok());
    assert!(validate_lan_ollama_url("http://10.0.0.5:11434").is_ok());
    assert!(validate_lan_ollama_url("http://172.16.3.28:11434").is_ok());
    assert!(validate_lan_ollama_url("http://ollama.local:11434").is_ok());

    // RBAC negative security tests: Doctor MUST receive 403 on all IT Ops admin endpoints
    for (method, path) in [
        ("GET", "/admin/devices/list"),
        ("GET", "/admin/deployment/jobs"),
        ("GET", "/admin/settings/wallpaper"),
        ("GET", "/admin/dashboard/stat"),
        ("GET", "/admin/tasks"),
        ("POST", "/admin/it-duty/shifts"),
    ] {
        let body = if method == "POST" {
            Some(serde_json::json!({
                "user_id": doctor.user_id,
                "starts_at": Utc::now(),
                "ends_at": Utc::now() + Duration::hours(1)
            }))
        } else {
            None
        };
        let (st_deny, _) = json_call(&app, method, path, Some(&doctor.access_token), body).await;
        assert_eq!(
            st_deny,
            StatusCode::FORBIDDEN,
            "Doctor must be denied on {method} {path}"
        );
    }
}

#[tokio::test]
async fn list_devices_filters_sorting_and_negative_validation() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;

    let tok_a = register_machine(&app, 71, "400000001").await;
    let tok_b = register_machine(&app, 72, "400000002").await;
    let tok_c = register_machine_with_version(&app, 73, "400000003", "").await;

    // Report telemetry so versions, hostnames, IPs, and online state differ deterministically
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&tok_a),
        Some(serde_json::json!({
            "device_code": "400000001",
            "hostname": "ALPHA-PC",
            "version": "2.0.1",
            "ip_address": "172.16.10.1"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&tok_b),
        Some(serde_json::json!({
            "device_code": "400000002",
            "hostname": "BRAVO-PC",
            "version": "2.0.2",
            "ip_address": "172.16.10.2"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&tok_c),
        Some(serde_json::json!({
            "device_code": "400000003",
            "hostname": "CHARLIE-PC",
            "version": "",
            "ip_address": "172.16.10.3"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Partial sysinfo with empty version must NOT overwrite existing non-empty version
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&tok_a),
        Some(serde_json::json!({
            "device_code": "400000001",
            "version": ""
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Create device group and assign ALPHA-PC only
    let (st, grp_json) = json_call(
        &app,
        "POST",
        "/admin/device-groups/add",
        Some(&admin.access_token),
        Some(serde_json::json!({ "name": "Khoa Cap Cuu" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{grp_json}");
    let group_guid = grp_json["data"]["guid"].as_str().unwrap().to_string();

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/assign-group",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "group_guid": group_guid,
            "device_codes": ["400000001"]
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Mark BRAVO-PC as VIP and disable CHARLIE-PC
    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/400000002/vip-access",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true, "user_ids": [] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/disable",
        Some(&admin.access_token),
        Some(serde_json::json!({ "device_codes": ["400000003"] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // Exact query sent by WebAdmin on load/filter/retry
    let (st, all_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?current=1&size=10&vip=all",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{all_json}");
    assert_eq!(all_json["data"]["total"], 3);
    assert_eq!(all_json["data"]["current"], 1);
    assert_eq!(all_json["data"]["size"], 10);
    let first = all_json["data"]["list"]
        .as_array()
        .unwrap()
        .iter()
        .find(|d| d["device_code"] == "400000001")
        .unwrap();
    assert_eq!(first["ip"], "172.16.10.1");
    assert_eq!(first["version"], "2.0.1");
    assert_eq!(first["group_guid"], group_guid);
    assert_eq!(first["group_name"], "Khoa Cap Cuu");

    // VIP filter variants: vip, normal, true, false
    for (qs, expected_code) in [
        ("vip=vip", "400000002"),
        ("vip=true", "400000002"),
        ("vip=1", "400000002"),
    ] {
        let (st, j) = json_call(
            &app,
            "GET",
            &format!("/admin/devices/list?{qs}"),
            Some(&admin.access_token),
            None,
        )
        .await;
        assert_eq!(st, StatusCode::OK, "{qs}: {j}");
        assert_eq!(j["data"]["total"], 1, "{qs}: {j}");
        assert_eq!(j["data"]["list"][0]["device_code"], expected_code);
    }

    for qs in ["vip=normal", "vip=false", "vip=0"] {
        let (st, j) = json_call(
            &app,
            "GET",
            &format!("/admin/devices/list?{qs}"),
            Some(&admin.access_token),
            None,
        )
        .await;
        assert_eq!(st, StatusCode::OK, "{qs}: {j}");
        assert_eq!(j["data"]["total"], 2, "{qs}: {j}");
    }

    // Keyword, status, group_guid, version filters
    let (st, kw_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?keyword=bravo",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(kw_json["data"]["total"], 1);
    assert_eq!(kw_json["data"]["list"][0]["device_code"], "400000002");

    let (st, dis_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?status=disabled",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(dis_json["data"]["total"], 1);
    assert_eq!(dis_json["data"]["list"][0]["device_code"], "400000003");

    let (st, on_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?status=online",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(on_json["data"]["total"], 3);

    let (st, off_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?status=offline",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(off_json["data"]["total"], 0);

    let (st, grp_null_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?group_guid=null",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(grp_null_json["data"]["total"], 2);

    let (st, grp_filter_json) = json_call(
        &app,
        "GET",
        &format!("/admin/devices/list?group_guid={group_guid}"),
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(grp_filter_json["data"]["total"], 1);
    assert_eq!(
        grp_filter_json["data"]["list"][0]["device_code"],
        "400000001"
    );

    let (st, ver_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?version=2.0.1",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(ver_json["data"]["total"], 1);
    assert_eq!(ver_json["data"]["list"][0]["device_code"], "400000001");

    let (st, ver_unk_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?version=unknown",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(ver_unk_json["data"]["total"], 1);
    assert_eq!(ver_unk_json["data"]["list"][0]["device_code"], "400000003");

    // Sorting and pagination (current=2, size=1 with hostname DESC -> ALPHA, BRAVO, CHARLIE => page 2 is BRAVO)
    let (st, page_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?sort_by=hostname&order=desc&current=2&size=1",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{page_json}");
    assert_eq!(page_json["data"]["total"], 3);
    assert_eq!(page_json["data"]["list"].as_array().unwrap().len(), 1);
    assert_eq!(page_json["data"]["list"][0]["hostname"], "BRAVO-PC");

    // Negative fail-closed validation tests
    for bad_qs in [
        "vip=invalid",
        "status=bogus",
        "online=maybe",
        "sort_by=drop_table",
        "order=sideways",
    ] {
        let (st, body) = json_call(
            &app,
            "GET",
            &format!("/admin/devices/list?{bad_qs}"),
            Some(&admin.access_token),
            None,
        )
        .await;
        assert_eq!(
            st,
            StatusCode::BAD_REQUEST,
            "expected 400 for {bad_qs}, got {st}: {body}"
        );
    }
}

#[tokio::test]
async fn sysinfo_normalization_enable_by_id_wol_auto_mac_and_agent_ws_ping() {
    use futures_util::SinkExt;

    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dev_tok = register_machine(&app, 81, "500000001").await;

    // 1. Report full JSON object hardware_info + network_info (without explicit ip_address)
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&dev_tok),
        Some(serde_json::json!({
            "device_code": "500000001",
            "hostname": "HIS-PC-01",
            "username": "bs.linh",
            "os": "Microsoft Windows 11 Pro",
            "cpu": "Intel i5-12400",
            "memory": "16 GB",
            "hardware_info": {
                "motherboard": { "Product": "H610M", "SerialNumber": "MB-001" },
                "disks": [{ "name": "C:", "mount_point": "C:", "total_gb": 256, "available_gb": 100 }]
            },
            "network_info": [{
                "name": "Ethernet",
                "mac": "AA:BB:CC:11:22:33",
                "ips": ["172.16.40.12"],
                "subnet": "255.255.255.0"
            }]
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // 2. Partial update with empty strings must NOT wipe existing telemetry
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&dev_tok),
        Some(serde_json::json!({
            "device_code": "500000001",
            "hostname": "",
            "cpu": "",
            "hardware_info": {},
            "network_info": []
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, list_json) = json_call(
        &app,
        "GET",
        "/admin/devices/list?keyword=500000001",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{list_json}");
    let dev = &list_json["data"]["list"][0];
    let dev_id = dev["id"].as_i64().expect("numeric device id");
    assert!(dev_id > 0);
    assert_eq!(dev["hostname"], "HIS-PC-01");
    assert_eq!(dev["ip"], "172.16.40.12");
    assert_eq!(dev["is_accessible"], true);
    assert_eq!(
        dev["hardware_info"]["motherboard"]["SerialNumber"],
        "MB-001"
    );
    assert_eq!(dev["network_info"][0]["mac"], "AA:BB:CC:11:22:33");

    // 3. Disable & re-enable using WebAdmin numeric {"id": dev_id} payload
    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/disable",
        Some(&admin.access_token),
        Some(serde_json::json!({ "id": dev_id })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (st, after_dis) = json_call(
        &app,
        "GET",
        "/admin/devices/list?status=disabled",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(after_dis["data"]["total"], 1);

    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/devices/enable",
        Some(&admin.access_token),
        Some(serde_json::json!({ "id": dev_id })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // 4. WOL automatically extracts MAC & subnet from network_info
    let (st, wol_json) = json_call(
        &app,
        "POST",
        "/admin/devices/500000001/wol",
        Some(&admin.access_token),
        Some(serde_json::json!({})),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{wol_json}");
    assert_eq!(wol_json["data"]["macs"][0], "AA:BB:CC:11:22:33");
    assert_eq!(wol_json["data"]["subnet"], "172.16.40");

    // 5. Negative security: wrong device_token rejected on /api/sysinfo
    let other_tok = register_machine(&app, 82, "500000002").await;
    let (st_bad, _) = json_call(
        &app,
        "POST",
        "/api/sysinfo",
        Some(&other_tok),
        Some(serde_json::json!({ "device_code": "500000001", "hostname": "SPOOF" })),
    )
    .await;
    assert_eq!(st_bad, StatusCode::FORBIDDEN);

    // 6. AgentWS inbound ping -> pong
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let srv_app = app.clone();
    let srv = tokio::spawn(async move {
        let _ = axum::serve(listener, srv_app).await;
    });
    let ws_url = format!(
        "ws://{addr}/api/agent/deployment/ws?device_id=500000001&token={dev_tok}&ip_address=172.16.40.12&agent_version=2.1.0"
    );
    let (mut ws, _) = connect_async(&ws_url).await.unwrap();
    ws.send(WsMessage::Text(r#"{"type":"ping"}"#.into()))
        .await
        .unwrap();
    let reply = tokio::time::timeout(std::time::Duration::from_secs(3), ws.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    assert!(reply.to_text().unwrap().contains("\"pong\""), "{reply:?}");
    let _ = ws.close(None).await;
    srv.abort();
}
