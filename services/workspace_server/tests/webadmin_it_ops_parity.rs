use axum::{
    body::Body,
    http::{Request, StatusCode},
};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chrono::{Duration, Utc};
use ed25519_dalek::{Signer, SigningKey};
use http_body_util::BodyExt;
use shared_protocol::auth::{
    ActivateAccountRequest, AuthResponse, DeviceRegistration, LoginRequest, POS_DOCTOR,
    POS_IT_TECH, ProvisionUserRequest, ProvisionUserResponse, UserRole,
};
use shared_protocol::org::DepartmentDto;
use shared_protocol::workspace_identity::{MachineRegisterRequest, machine_register_signing_bytes};
use std::path::PathBuf;
use tower::ServiceExt;
use uuid::Uuid;
use workspace_server::{
    build_router,
    config::AppConfig,
    state::{AppState, SecurityContext},
    store::MemoryStore,
};

struct TempDirs(PathBuf);

impl TempDirs {
    fn new() -> Self {
        let base = std::env::temp_dir().join(format!("bvdkkh_parity_test_{}", Uuid::now_v7()));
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
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&config).unwrap();
    let mem = MemoryStore::new();
    mem.seed_dev_defaults(&security.envelope).await.unwrap();
    let app = build_router(AppState::new_memory(config, mem, security));
    (app, dirs)
}

async fn json_call(
    app: &axum::Router,
    method: &str,
    uri: &str,
    token: Option<&str>,
    body: Option<serde_json::Value>,
) -> (StatusCode, serde_json::Value) {
    let mut b = Request::builder().method(method).uri(uri);
    if let Some(tok) = token {
        b = b.header("authorization", format!("Bearer {tok}"));
    }
    let req_body = if let Some(v) = body {
        b = b.header("content-type", "application/json");
        Body::from(serde_json::to_vec(&v).unwrap())
    } else {
        Body::empty()
    };
    let resp = app
        .clone()
        .oneshot(b.body(req_body).unwrap())
        .await
        .unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    let json = serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null);
    (status, json)
}

async fn multipart_call(
    app: &axum::Router,
    method: &str,
    uri: &str,
    token: &str,
    fields: &[(&str, &str)],
    files: &[(&str, &str, &[u8])],
) -> (StatusCode, serde_json::Value) {
    let boundary = "----BVDKKHParityBoundary7d9e";
    let mut body = Vec::new();
    for (k, v) in fields {
        body.extend_from_slice(
            format!("--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n")
                .as_bytes(),
        );
    }
    for (field, filename, data) in files {
        body.extend_from_slice(
            format!(
                "--{boundary}\r\nContent-Disposition: form-data; name=\"{field}\"; filename=\"{filename}\"\r\nContent-Type: application/octet-stream\r\n\r\n"
            )
            .as_bytes(),
        );
        body.extend_from_slice(data);
        body.extend_from_slice(b"\r\n");
    }
    body.extend_from_slice(format!("--{boundary}--\r\n").as_bytes());

    let req = Request::builder()
        .method(method)
        .uri(uri)
        .header("authorization", format!("Bearer {token}"))
        .header(
            "content-type",
            format!("multipart/form-data; boundary={boundary}"),
        )
        .body(Body::from(body))
        .unwrap();
    let resp = app.clone().oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    let json = serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null);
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
    let (st, json) = json_call(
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
    assert_eq!(st, StatusCode::OK, "admin login failed: {json}");
    serde_json::from_value(json).unwrap()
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

async fn register_machine(app: &axum::Router, seed: u8, device_code: &str) {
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
        agent_version: "2.0.0".to_string(),
        machine_public_key_b64: pk_b64,
        timestamp_unix: ts,
        signature_b64: sig_b64,
        ip_address: Some("10.0.2.55".to_string()),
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
}

#[tokio::test]
async fn webadmin_it_duty_tv_and_support_feed_parity() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let _doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BS010",
        "BS. Tran",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;

    // Fetch /admin/it-duty with full schema
    let (st, duty) = json_call(
        &app,
        "GET",
        "/admin/it-duty",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{duty}");
    let d = &duty["data"];
    assert!(d["week_start"].as_str().is_some());
    assert!(d["shift_start"].as_str().is_some());
    let limit = d["completed_limit"].as_i64().unwrap();
    assert!((5..=10).contains(&limit));
    let staff = d["staff"].as_array().unwrap();
    assert!(!staff.is_empty(), "ADMIN001 should be eligible by default");
    let admin_web_id = staff[0]["id"].as_i64().unwrap();
    assert!(admin_web_id >= 1);

    // Create shift using integer WebAdmin user_id
    let starts = Utc::now();
    let ends = starts + Duration::hours(8);
    let (st, created) = json_call(
        &app,
        "POST",
        "/admin/it-duty/shifts",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "user_id": admin_web_id,
            "starts_at": starts,
            "ends_at": ends,
            "compensatory_date": ""
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{created}");

    // Overlapping shift MUST return 409 Conflict
    let (st_conflict, _) = json_call(
        &app,
        "POST",
        "/admin/it-duty/shifts",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "user_id": admin_web_id,
            "starts_at": starts + Duration::hours(1),
            "ends_at": ends + Duration::hours(1),
        })),
    )
    .await;
    assert_eq!(st_conflict, StatusCode::CONFLICT);

    // Create ticket & verify feed returns next_since_id and open_count
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/support/ticket",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "device_code": "400000001",
            "hostname": "PC-KHOA-NOI",
            "category": "printer",
            "description": "Ket giay may in"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, feed) = json_call(
        &app,
        "GET",
        "/admin/support/tickets/feed",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{feed}");
    assert!(feed["next_since_id"].is_i64());
    assert_eq!(feed["open_count"], 1);
    assert!(feed["data"].is_array());

    // TV token -> verify full SupportTvPage snapshot fields and no token_hash leak in /admin/it-duty
    let (st, tok_resp) = json_call(
        &app,
        "POST",
        "/admin/it-duty/tv-tokens",
        Some(&admin.access_token),
        Some(serde_json::json!({ "name": "TV Tang 1" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let tv_tok = tok_resp["data"]["token"].as_str().unwrap().to_string();

    let (st, duty2) = json_call(
        &app,
        "GET",
        "/admin/it-duty",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let tokens = duty2["data"]["tv_tokens"].as_array().unwrap();
    assert_eq!(tokens.len(), 1);
    assert!(tokens[0].get("token_hash").is_none());

    let (st, tv) = json_call(&app, "GET", "/api/support-tv", Some(&tv_tok), None).await;
    assert_eq!(st, StatusCode::OK, "{tv}");
    let s = &tv["data"];
    for key in [
        "server_time",
        "day",
        "week_start",
        "shift_start",
        "waiting",
        "active",
        "completed",
        "shifts",
        "compensatory_leaves",
    ] {
        assert!(s.get(key).is_some(), "missing TV snapshot key: {key}");
    }
    assert_eq!(s["waiting"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn webadmin_tasks_multipart_and_unified_list_parity() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let tech = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "IT010",
        "KTV Binh",
        UserRole::Staff,
        POS_IT_TECH,
    )
    .await;

    // GET /admin/tasks/staff returns JSON array with integer id
    let (st, staff_json) = json_call(
        &app,
        "GET",
        "/admin/tasks/staff",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{staff_json}");
    let staff = staff_json["data"].as_array().unwrap();
    let tech_web_id = staff.iter().find(|u| u["name"] == "KTV Binh").unwrap()["id"]
        .as_i64()
        .unwrap();

    // Create task via multipart/form-data with attachment + integer assignee_ids
    let task_meta = serde_json::json!({
        "title": "Kiem tra cap mang phong X-quang",
        "description": "Thay hat mang",
        "priority": "urgent",
        "assignee_ids": [tech_web_id],
        "attachments": [{ "kind": "phone", "value": "19001234" }]
    })
    .to_string();
    let (st, created) = multipart_call(
        &app,
        "POST",
        "/admin/tasks",
        &admin.access_token,
        &[("task", &task_meta)],
        &[("files", "note.txt", b"hello attachment")],
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{created}");
    let task_id = created["data"]["id"].as_i64().unwrap();
    assert!(created["data"]["task_number"].as_str().is_some());

    // Create a support ticket so unified list includes both kinds
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/support/ticket",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "device_code": "400000002",
            "description": "Loi font HIS"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    let (st, list_json) = json_call(
        &app,
        "GET",
        "/admin/tasks?page=1&kind=all&scope=all&status=all",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{list_json}");
    let d = &list_json["data"];
    assert_eq!(d["page"], 1);
    assert_eq!(d["page_size"], 25);
    assert_eq!(d["can_manage"], true);
    assert_eq!(d["total"], 2);
    let items = d["list"].as_array().unwrap();
    assert!(items.iter().any(|i| i["kind"] == "manual" && i["assignee_ids"] == serde_json::json!([tech_web_id])));
    assert!(items.iter().any(|i| i["kind"] == "support"));

    // Attachments saved (1 phone + 1 file)
    let (st, atts) = json_call(
        &app,
        "GET",
        &format!("/admin/tasks/{task_id}/attachments"),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(atts["data"].as_array().unwrap().len(), 2);

    // Start & complete -> resolved
    let (st, _) = json_call(
        &app,
        "POST",
        &format!("/admin/tasks/{task_id}/start"),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let (st, done) = json_call(
        &app,
        "POST",
        &format!("/admin/tasks/{task_id}/complete"),
        Some(&tech.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(done["data"]["status"], "resolved");
}

#[tokio::test]
async fn webadmin_packages_wallpaper_privacy_dashboard_vip_and_rbac_parity() {
    let (app, _dirs) = setup_app().await;
    let admin = login_admin(&app).await;
    let dept_id = first_dept_id(&app, &admin.access_token).await;
    let doctor = provision_and_activate(
        &app,
        &admin.access_token,
        dept_id,
        "BS011",
        "BS. Lan",
        UserRole::Doctor,
        POS_DOCTOR,
    )
    .await;
    register_machine(&app, 77, "400000099").await;

    // Multipart package upload (script + binary file + traversal rejection)
    let (st_bad, _) = multipart_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        &admin.access_token,
        &[("name", "Evil"), ("version", "1.0"), ("os", "windows")],
        &[("file", "../evil.exe", b"MZ")],
    )
    .await;
    assert_eq!(st_bad, StatusCode::BAD_REQUEST);

    let (st_pkg, pkg_json) = multipart_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        &admin.access_token,
        &[
            ("name", "HIS Patch"),
            ("version", "2.1.0"),
            ("os", "windows"),
            ("architecture", "x64"),
        ],
        &[("file", "patch.zip", b"PK\x03\x04demo")],
    )
    .await;
    assert_eq!(st_pkg, StatusCode::OK, "{pkg_json}");
    let pkg_id = pkg_json["data"]["id"].as_i64().unwrap();
    assert_eq!(pkg_json["data"]["sha256"].as_str().unwrap().len(), 64);

    // Create script package via multipart
    let (st_sc, sc_json) = multipart_call(
        &app,
        "POST",
        "/admin/deployment/packages",
        &admin.access_token,
        &[
            ("name", "Cleanup Script"),
            ("version", "1.0.0"),
            ("os", "windows"),
            ("script_type", "ps1"),
            ("script_content", "Write-Output 'ok'"),
        ],
        &[],
    )
    .await;
    assert_eq!(st_sc, StatusCode::OK, "{sc_json}");

    // Job create + enriched list + enriched detail
    let (st_job, job_json) = json_call(
        &app,
        "POST",
        "/admin/deployment/jobs",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "name": "Deploy HIS",
            "package_id": pkg_id,
            "target_type": "device",
            "device_codes": ["400000099"],
        })),
    )
    .await;
    assert_eq!(st_job, StatusCode::OK, "{job_json}");
    let job_id = job_json["data"]["job"]["id"].as_i64().unwrap();

    let (st_jl, jl_json) = json_call(
        &app,
        "GET",
        "/admin/deployment/jobs",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_jl, StatusCode::OK);
    assert_eq!(jl_json["data"][0]["package_name"], "HIS Patch");
    assert_eq!(jl_json["data"][0]["target_count"], 1);

    let (st_jd, jd_json) = json_call(
        &app,
        "GET",
        &format!("/admin/deployment/jobs/{job_id}"),
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_jd, StatusCode::OK, "{jd_json}");
    assert_eq!(jd_json["data"]["package"]["name"], "HIS Patch");
    assert_eq!(jd_json["data"]["targets"].as_array().unwrap().len(), 1);
    assert_eq!(jd_json["data"]["targets"][0]["device_id"], "400000099");

    // Wallpaper multipart: bad magic rejected, valid PNG accepted
    let (st_wbad, _) = multipart_call(
        &app,
        "POST",
        "/admin/settings/wallpaper",
        &admin.access_token,
        &[("pos_x", "100")],
        &[("file", "bad.png", b"NOT_A_PNG")],
    )
    .await;
    assert_eq!(st_wbad, StatusCode::BAD_REQUEST);

    let png = [0x89u8, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];
    let (st_wok, wok_json) = multipart_call(
        &app,
        "POST",
        "/admin/settings/wallpaper",
        &admin.access_token,
        &[("pos_x", "120"), ("text_color", "#112233")],
        &[("file", "bg.png", &png)],
    )
    .await;
    assert_eq!(st_wok, StatusCode::OK, "{wok_json}");
    assert_eq!(wok_json["data"]["pos_x"], 120.0);

    // Privacy screen full fields + device_is_vip
    let (st_ps, ps_json) = json_call(
        &app,
        "POST",
        "/admin/settings/privacy-screen",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "enabled": true,
            "organization_title": "BVĐK KHÁNH HÒA",
            "message_template": "Đang bảo trì",
            "subtitle": "Xin chờ",
            "default_department": "CNTT",
            "auto_enable_mode": "vip_only"
        })),
    )
    .await;
    assert_eq!(st_ps, StatusCode::OK, "{ps_json}");
    assert_eq!(ps_json["data"]["auto_enable_mode"], "vip_only");

    // VIP access with integer user_id
    let (st_u, users_json) = json_call(
        &app,
        "GET",
        "/admin/users/list",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_u, StatusCode::OK);
    let admin_web_id = users_json["data"]["records"][0]["id"].as_i64().unwrap();

    let (st_vs, _) = json_call(
        &app,
        "POST",
        "/admin/devices/400000099/vip-access",
        Some(&admin.access_token),
        Some(serde_json::json!({ "is_vip": true, "user_ids": [admin_web_id] })),
    )
    .await;
    assert_eq!(st_vs, StatusCode::OK);

    let (st_vg, vg_json) = json_call(
        &app,
        "GET",
        "/admin/devices/400000099/vip-access",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_vg, StatusCode::OK, "{vg_json}");
    assert_eq!(
        vg_json["data"]["user_ids"],
        serde_json::json!([admin_web_id])
    );
    assert_eq!(
        vg_json["data"]["selected_users"].as_array().unwrap().len(),
        1
    );

    let (st_pub_ps, pub_ps) = json_call(
        &app,
        "GET",
        "/api/privacy-screen?device_id=400000099",
        None,
        None,
    )
    .await;
    assert_eq!(st_pub_ps, StatusCode::OK);
    assert_eq!(pub_ps["data"]["device_is_vip"], true);

    // Dashboard exact WebAdmin keys
    let (_, stat) = json_call(
        &app,
        "GET",
        "/admin/dashboard/stat",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert!(stat["data"]["deviceCount"].is_i64());
    assert!(stat["data"]["userCount"].is_i64());

    let (_, line) = json_call(
        &app,
        "GET",
        "/admin/dashboard/line/charts",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(line["data"]["xAxis"].as_array().unwrap().len(), 7);
    assert_eq!(line["data"]["sessions"].as_array().unwrap().len(), 7);

    let (_, pie) = json_call(
        &app,
        "GET",
        "/admin/dashboard/pie/charts",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert!(pie["data"].is_array());
    assert_eq!(pie["data"][0]["name"], "Windows 11");

    let (_, wol) = json_call(
        &app,
        "GET",
        "/admin/dashboard/wol/stat",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert!(wol["data"]["totalRequests"].is_i64());
    assert!(wol["data"]["recentLogs"].is_array());

    let (_, rec) = json_call(
        &app,
        "GET",
        "/admin/dashboard/sessions/recent",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert!(rec["data"]["records"].is_array());

    let (_, conn) = json_call(
        &app,
        "GET",
        "/admin/dashboard/server/connectivity",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(conn["data"]["idServer"]["status"], "ok");
    assert_eq!(conn["data"]["relayServer"]["status"], "ok");

    // Negative RBAC test: Doctor MUST receive 403
    for (m, p) in [
        ("GET", "/admin/it-duty"),
        ("GET", "/admin/tasks"),
        ("GET", "/admin/tasks/staff"),
        ("GET", "/admin/support/tickets/feed"),
        ("GET", "/admin/dashboard/stat"),
        ("GET", "/admin/settings/privacy-screen"),
    ] {
        let (st_deny, _) = json_call(&app, m, p, Some(&doctor.access_token), None).await;
        assert_eq!(
            st_deny,
            StatusCode::FORBIDDEN,
            "Doctor must be denied on {m} {p}"
        );
    }
}
