use std::fs;
use std::time::{SystemTime, UNIX_EPOCH};
use workspace_agent::identity::{
    AccessMode, HostSettings, PasswordMode, PasswordPolicy, PasswordVerifyResult,
    generate_temp_password, hash_password_sha256, load_host_settings, load_or_create_identity,
    resolve_portable_or_installed_identity, save_host_settings, save_password_policy,
    verify_session_password_with_temp,
};

fn temp_dir(name: &str) -> std::path::PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!("workspace_agent_policy_{name}_{nanos}"));
    fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

#[test]
fn temp_password_uses_unambiguous_alphabet_and_enforces_modes() {
    let pw = generate_temp_password(8);
    assert_eq!(pw.len(), 8);
    assert!(!pw.contains(['I', 'O', 'l', '0', '1']));

    let code = "102938475";
    let custom = "BvCustom#2026";
    let policy = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256(custom)),
        managed_password_hash: None,
    };

    assert_eq!(
        verify_session_password_with_temp(code, &pw, Some(&pw), &policy, PasswordMode::OneTime),
        PasswordVerifyResult::ValidOneTime
    );
    assert_eq!(
        verify_session_password_with_temp(code, custom, Some(&pw), &policy, PasswordMode::OneTime),
        PasswordVerifyResult::Invalid
    );
    assert_eq!(
        verify_session_password_with_temp(code, &pw, Some(&pw), &policy, PasswordMode::Permanent),
        PasswordVerifyResult::Invalid
    );
    assert_eq!(
        verify_session_password_with_temp(
            code,
            custom,
            Some(&pw),
            &policy,
            PasswordMode::Permanent
        ),
        PasswordVerifyResult::ValidCustom
    );
    assert_eq!(
        verify_session_password_with_temp(code, &pw, Some(&pw), &policy, PasswordMode::Both),
        PasswordVerifyResult::ValidOneTime
    );

    let vip_policy = PasswordPolicy {
        vip_locked: true,
        custom_password_sha256: Some(hash_password_sha256(custom)),
        managed_password_hash: None,
    };
    assert_eq!(
        verify_session_password_with_temp(code, &pw, Some(&pw), &vip_policy, PasswordMode::Both),
        PasswordVerifyResult::BlockedByVipLock
    );
}

#[test]
fn host_settings_roundtrip_and_portable_identity_peeks_system_dir() {
    let sys_dir = temp_dir("sys");
    let portable_dir = temp_dir("portable");

    let settings = HostSettings {
        password_mode: PasswordMode::OneTime,
        access_mode: AccessMode::ClickOnly,
        ui_locked: false,
        ..Default::default()
    };
    save_host_settings(&portable_dir, &settings).expect("save settings");
    let loaded = load_host_settings(&portable_dir);
    assert_eq!(loaded, settings);

    save_password_policy(
        &sys_dir,
        &PasswordPolicy {
            vip_locked: false,
            custom_password_sha256: None,
            managed_password_hash: None,
        },
    )
    .expect("save policy");
    fs::write(
        sys_dir.join("bvdkkh_identity.json"),
        r#"{"device_code":"777888999","machine_guid":"guid-1"}"#,
    )
    .expect("write sys identity");

    let id =
        resolve_portable_or_installed_identity(&portable_dir, Some(&sys_dir), true, None, "guid-1")
            .expect("resolve portable identity");
    assert_eq!(id.device_code, "777888999");
    assert!(portable_dir.join("bvdkkh_identity.json").exists());

    let _ = fs::remove_dir_all(&sys_dir);
    let _ = fs::remove_dir_all(&portable_dir);
}

#[test]
fn load_or_create_identity_backfills_missing_machine_guid() {
    let dir = temp_dir("minimal_identity");
    let id_path = dir.join("bvdkkh_identity.json");
    fs::write(&id_path, r#"{"device_code":"190313878"}"#).expect("write minimal identity");

    let id =
        load_or_create_identity(&dir, None, "guid-backfill-123").expect("load minimal identity");
    assert_eq!(id.device_code, "190313878");
    assert_eq!(id.machine_guid, "guid-backfill-123");

    let persisted = fs::read_to_string(&id_path).expect("read persisted identity");
    assert!(persisted.contains(r#""device_code": "190313878""#));
    assert!(persisted.contains(r#""machine_guid": "guid-backfill-123""#));

    let _ = fs::remove_dir_all(&dir);
}
