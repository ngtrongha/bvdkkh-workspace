use axum::{
    body::Body,
    http::{Request, StatusCode},
};
use http_body_util::BodyExt;
use shared_protocol::auth::{
    ActivateAccountRequest, AuthResponse, DeviceRegistration, LoginRequest, POS_DOCTOR,
    ProvisionUserRequest, ProvisionUserResponse, UserRole,
};
use shared_protocol::org::DepartmentDto;
use tower::ServiceExt;
use uuid::Uuid;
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

async fn setup_app() -> axum::Router {
    let config = AppConfig::default();
    let security = SecurityContext::from_config(&config).unwrap();
    let mem = MemoryStore::new();
    mem.seed_dev_defaults(&security.envelope).await.unwrap();
    build_router(AppState::new_memory(config, mem, security))
}

fn dummy_device(name: &str) -> DeviceRegistration {
    DeviceRegistration {
        device_id: Uuid::now_v7(),
        machine_name: name.to_string(),
        os_platform: "web".to_string(),
        app_version: "1.0.0".to_string(),
    }
}

async fn login(app: &axum::Router, code: &str, password: &str) -> AuthResponse {
    let (status, json) = json_call(
        app,
        "POST",
        "/api/v1/auth/login",
        None,
        Some(
            serde_json::to_value(LoginRequest {
                employee_code: code.to_string(),
                password: password.to_string(),
                totp_code: None,
                tfa_ticket: None,
                device: dummy_device("TEST-PC"),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "login failed: {json}");
    serde_json::from_value(json).unwrap()
}

#[tokio::test]
async fn webadmin_users_crud_security_and_settings_post_routes() {
    let app = setup_app().await;
    let admin = login(&app, "ADMIN001", "Admin#2026!").await;

    // 1. GET /admin/users/list returns ADMIN001 with id=1 and redacted tfa_secret
    let (st, list) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{list}");
    assert_eq!(list["code"], 200);
    let recs = list["data"]["records"].as_array().unwrap();
    assert!(!recs.is_empty());
    assert_eq!(recs[0]["id"], 1);
    assert_eq!(recs[0]["username"], "ADMIN001");
    assert_eq!(recs[0]["is_admin"], true);
    assert_eq!(recs[0]["tfa_secret"], "");

    // 2. POST /admin/users/totp generates Base32 key + otpauth URI
    let (st, totp) = json_call(
        &app,
        "POST",
        "/admin/users/totp",
        Some(&admin.access_token),
        Some(serde_json::json!({ "username": "IT009" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{totp}");
    let key = totp["data"]["key"].as_str().unwrap();
    assert!(key.len() >= 16);
    assert!(
        totp["data"]["url"]
            .as_str()
            .unwrap()
            .starts_with("otpauth://totp/")
    );

    // 3. Negative: bad TOTP code rejected with TFA_Validate_Err
    let (st, bad_totp) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "BAD2FA",
            "name": "Bad 2FA",
            "password": "StrongPassword#1",
            "login_verify": "tfa_check",
            "tfa_secret": key,
            "tfa_code": "abcdef"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST, "{bad_totp}");
    assert!(bad_totp.to_string().contains("TFA_Validate_Err"));

    // 4. POST /admin/users/add -> list filter -> edit -> delete
    let (st, added) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "IT009",
            "name": "Nguyen Van Test",
            "password": "StrongPassword#1",
            "email": "it009@bvdkkh.local",
            "department": "Phòng Công nghệ Thông tin",
            "is_admin": false,
            "it_duty_eligible": true,
            "permissions": ["devices:view"],
            "status": 1,
            "login_verify": "access_token"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{added}");
    let new_id = added["data"]["id"].as_i64().unwrap();
    assert!(new_id > 1);

    let (st, filtered) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=it009",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(filtered["data"]["total"], 1);
    assert_eq!(
        filtered["data"]["records"][0]["email"],
        "it009@bvdkkh.local"
    );

    let (st, edited) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "id": new_id,
            "name": "Nguyen Van Updated",
            "status": 0
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{edited}");

    // Assign a device group name that does not yet exist in departments
    let (st, dg_resp) = json_call(
        &app,
        "POST",
        "/admin/device-groups/add",
        Some(&admin.access_token),
        Some(serde_json::json!({ "name": "Khoa Ngoại Chấn thương" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{dg_resp}");

    let (st, edited_dept) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "id": new_id,
            "department": "Khoa Ngoại Chấn thương"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{edited_dept}");

    let (st, filtered_dept) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=it009",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(
        filtered_dept["data"]["records"][0]["department"],
        "Khoa Ngoại Chấn thương"
    );

    // 5. Negative: deleting root ADMIN001 (id=1) is rejected
    let (st, del_root) = json_call(
        &app,
        "POST",
        "/admin/users/delete",
        Some(&admin.access_token),
        Some(serde_json::json!({ "ids": [1] })),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST, "{del_root}");

    // Delete created user
    let (st, del_ok) = json_call(
        &app,
        "POST",
        "/admin/users/delete",
        Some(&admin.access_token),
        Some(serde_json::json!({ "ids": [new_id] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{del_ok}");
    assert_eq!(del_ok["data"]["deleted"], 1);

    // 6. Negative: non-admin doctor gets 403 on /admin/users/list and /admin/users/add
    let (_, depts_json) = json_call(
        &app,
        "GET",
        "/api/v1/org/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    let depts: Vec<DepartmentDto> = serde_json::from_value(depts_json).unwrap();
    let (_, prov_json) = json_call(
        &app,
        "POST",
        "/api/v1/admin/users",
        Some(&admin.access_token),
        Some(
            serde_json::to_value(ProvisionUserRequest {
                employee_code: "DOC001".to_string(),
                full_name: "Bac si A".to_string(),
                title: "Bac si".to_string(),
                department_id: depts[0].id,
                role: UserRole::Doctor,
                position_id: Some(POS_DOCTOR),
                visibility_scope_override: None,
                visible_department_ids_override: None,
                storage_quota_bytes: None,
                activation_ttl_hours: Some(24),
            })
            .unwrap(),
        ),
    )
    .await;
    let prov: ProvisionUserResponse = serde_json::from_value(prov_json).unwrap();
    let (st, _) = json_call(
        &app,
        "POST",
        "/api/v1/auth/activate",
        None,
        Some(
            serde_json::to_value(ActivateAccountRequest {
                employee_code: "DOC001".to_string(),
                activation_code: prov.activation_code,
                new_password: "DocPassword#2026!".to_string(),
                device: dummy_device("DOC-PC"),
            })
            .unwrap(),
        ),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let doc = login(&app, "DOC001", "DocPassword#2026!").await;

    let (st, _) = json_call(
        &app,
        "GET",
        "/admin/users/list",
        Some(&doc.access_token),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);
    let (st, _) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&doc.access_token),
        Some(serde_json::json!({
            "username": "HACK01",
            "password": "StrongPassword#1"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 7. POST /admin/settings/privacy-screen & POST /admin/settings/security return 200 (not 405)
    let (st, priv_resp) = json_call(
        &app,
        "POST",
        "/admin/settings/privacy-screen",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "enabled": true,
            "default_reason": "Bao mat du lieu benh nhan"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{priv_resp}");

    let (st, sec_resp) = json_call(
        &app,
        "POST",
        "/admin/settings/security",
        Some(&admin.access_token),
        Some(serde_json::json!({ "max_idle_minutes": 15 })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{sec_resp}");

    // 8. Super Admin persistence & privilege escalation guards
    let (st, sub_admin) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "ADM_REG",
            "name": "Regular Admin",
            "password": "StrongPassword#1",
            "is_admin": true,
            "is_super_admin": false,
            "status": 1,
            "login_verify": "access_token"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{sub_admin}");
    let sub_admin_id = sub_admin["data"]["id"].as_i64().unwrap();

    // Negative: regular admin MUST get 403 trying to create or promote a Super Admin
    let reg_auth = login(&app, "ADM_REG", "StrongPassword#1").await;
    let (st_esc_add, _) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&reg_auth.access_token),
        Some(serde_json::json!({
            "username": "ESC_ADM",
            "password": "StrongPassword#1",
            "is_admin": true,
            "is_super_admin": true,
            "status": 1
        })),
    )
    .await;
    assert_eq!(st_esc_add, StatusCode::FORBIDDEN);
    let (st_esc_edit, _) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&reg_auth.access_token),
        Some(serde_json::json!({
            "id": sub_admin_id,
            "is_admin": true,
            "is_super_admin": true
        })),
    )
    .await;
    assert_eq!(st_esc_edit, StatusCode::FORBIDDEN);

    // Super Admin promotes ADM_REG -> is_super_admin persists as true
    let (st_promo, promo_json) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "id": sub_admin_id,
            "is_admin": true,
            "is_super_admin": true
        })),
    )
    .await;
    assert_eq!(st_promo, StatusCode::OK, "{promo_json}");
    let (st_list2, list2) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=adm_reg",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_list2, StatusCode::OK);
    assert_eq!(list2["data"]["records"][0]["is_super_admin"], true);

    // Demoting is_admin -> false automatically clears is_super_admin
    let (st_demote, _) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "id": sub_admin_id,
            "is_admin": false
        })),
    )
    .await;
    assert_eq!(st_demote, StatusCode::OK);
    let (_, list3) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=adm_reg",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(list3["data"]["records"][0]["is_admin"], false);
    assert_eq!(list3["data"]["records"][0]["is_super_admin"], false);

    // 9. Unified Message + Remote fields round-trip & activation-code provisioning
    let (_, depts_json) = json_call(
        &app,
        "GET",
        "/api/v1/admin/departments",
        Some(&admin.access_token),
        None,
    )
    .await;
    let first_dept_id = depts_json[0]["id"].as_str().unwrap().to_string();

    let (_, positions_json) = json_call(
        &app,
        "GET",
        "/api/v1/admin/positions",
        Some(&admin.access_token),
        None,
    )
    .await;
    let first_pos_id = positions_json
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["code"] == "DOCTOR")
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string();

    // Negative: empty password when use_activation_code=false -> 400
    let (st_empty_pw, _) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "NOPASS01",
            "name": "No Pass",
            "password": "",
            "use_activation_code": false
        })),
    )
    .await;
    assert_eq!(st_empty_pw, StatusCode::BAD_REQUEST);

    // Negative: storage quota > 100 GiB -> 400
    let (st_huge_quota, _) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "HUGEQUOTA01",
            "name": "Huge Quota",
            "password": "StrongPassword#1",
            "storage_quota_bytes": 107_374_182_401u64
        })),
    )
    .await;
    assert_eq!(st_huge_quota, StatusCode::BAD_REQUEST);

    // Provision unified user via 1-time activation code
    let (st_uni_add, uni_add) = json_call(
        &app,
        "POST",
        "/admin/users/add",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "username": "UNI001",
            "name": "BS. Thống Nhất",
            "title": "Bác sĩ điều trị",
            "department_id": first_dept_id,
            "role": "doctor",
            "position_id": first_pos_id,
            "visibility_scope_override": "all_hospital",
            "storage_quota_bytes": 524_288_000u64,
            "use_activation_code": true,
            "it_duty_eligible": false
        })),
    )
    .await;
    assert_eq!(st_uni_add, StatusCode::OK, "{uni_add}");
    assert_eq!(
        uni_add["data"]["activation_code"]
            .as_str()
            .unwrap_or("")
            .len(),
        12
    );
    let uni_id = uni_add["data"]["id"].as_i64().unwrap();

    let (st_uni_list, uni_list) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=uni001",
        Some(&admin.access_token),
        None,
    )
    .await;
    assert_eq!(st_uni_list, StatusCode::OK);
    let rec = &uni_list["data"]["records"][0];
    assert_eq!(rec["status"], -1);
    assert_eq!(rec["title"], "Bác sĩ điều trị");
    assert_eq!(rec["department_id"], first_dept_id);
    assert_eq!(rec["position_id"], first_pos_id);
    assert_eq!(rec["visibility_scope_override"], "all_hospital");
    assert_eq!(rec["storage_quota_bytes"], 524_288_000u64);

    // Edit unified fields and clear visibility override
    let (st_uni_edit, uni_edit) = json_call(
        &app,
        "POST",
        "/admin/users/edit",
        Some(&admin.access_token),
        Some(serde_json::json!({
            "id": uni_id,
            "title": "Bác sĩ CKII",
            "storage_quota_bytes": 1_073_741_824u64,
            "clear_visibility_override": true
        })),
    )
    .await;
    assert_eq!(st_uni_edit, StatusCode::OK, "{uni_edit}");
    let (_, uni_list2) = json_call(
        &app,
        "GET",
        "/admin/users/list?current=1&size=10&keyword=uni001",
        Some(&admin.access_token),
        None,
    )
    .await;
    let rec2 = &uni_list2["data"]["records"][0];
    assert_eq!(rec2["title"], "Bác sĩ CKII");
    assert_eq!(rec2["storage_quota_bytes"], 1_073_741_824u64);
    assert!(rec2["visibility_scope_override"].is_null());
}
