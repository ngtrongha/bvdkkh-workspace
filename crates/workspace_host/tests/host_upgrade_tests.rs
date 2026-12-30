use std::path::PathBuf;
use std::time::Duration;
use workspace_agent::identity::{PasswordPolicy, hash_password_sha256};
use workspace_host::cli::{HostMode, parse_cli_args};
use workspace_host::host_session::authorize_viewer_password;
use workspace_host::upgrade::{
    backup_v1_files, parse_9_digit_id, restore_v1_files, verify_or_rollback,
};

#[test]
fn test_cli_flags_and_modes() {
    let args = parse_cli_args([
        "--update",
        "C:\\temp\\v2",
        "--from-job",
        "--data-dir",
        "D:\\data",
    ])
    .unwrap();
    assert_eq!(
        args.mode,
        HostMode::Update {
            payload_dir: PathBuf::from("C:\\temp\\v2"),
            from_job: true
        }
    );
    assert_eq!(args.data_dir, PathBuf::from("D:\\data"));

    assert_eq!(parse_cli_args(["--get-id"]).unwrap().mode, HostMode::GetId);
    assert_eq!(
        parse_cli_args(["--service"]).unwrap().mode,
        HostMode::Service
    );
    assert!(parse_cli_args(["--tray"]).is_err());
    assert!(parse_cli_args(["--ui"]).is_err());
    assert_eq!(
        parse_cli_args(["--connect", "102938475"]).unwrap().mode,
        HostMode::Connect("102938475".into())
    );
    assert_eq!(
        parse_cli_args(["--password", "Secret123"]).unwrap().mode,
        HostMode::SetPassword("Secret123".into())
    );
    let host_args = parse_cli_args([
        "--host",
        "--signal-url",
        "ws://127.0.0.1:21128/ws/bvdkkh/host",
        "--relay-url",
        "ws://127.0.0.1:21128/ws/bvdkkh/relay",
        "--password",
        "Secret123",
        "--synthetic",
        "--once",
        "--device-code",
        "555666777",
    ])
    .unwrap();
    assert_eq!(host_args.mode, HostMode::Host);
    assert_eq!(
        host_args.signal_url.as_deref(),
        Some("ws://127.0.0.1:21128/ws/bvdkkh/host")
    );
    assert_eq!(
        host_args.relay_url.as_deref(),
        Some("ws://127.0.0.1:21128/ws/bvdkkh/relay")
    );
    assert_eq!(host_args.session_password.as_deref(), Some("Secret123"));
    assert!(host_args.synthetic);
    assert!(host_args.once);
    assert_eq!(host_args.device_code.as_deref(), Some("555666777"));
    assert!(parse_cli_args(["--unknown-flag"]).is_err());
}

#[test]
fn test_upgrade_backup_and_rollback_guard() {
    assert_eq!(
        parse_9_digit_id(" 102938475 \r\n"),
        Some("102938475".into())
    );
    assert_eq!(parse_9_digit_id("12345"), None);

    let root = std::env::temp_dir().join("workspace_host_rollback_test");
    let _ = std::fs::remove_dir_all(&root);
    let install_dir = root.join("install");
    let rollback_dir = root.join("rollback-v1");
    std::fs::create_dir_all(&install_dir).unwrap();
    std::fs::write(install_dir.join("BVDKKH-Remote.exe"), b"v1.5.20-binary").unwrap();

    let copied = backup_v1_files(&install_dir, &rollback_dir).unwrap();
    assert_eq!(copied, 1);

    // Simulate broken v2 overwrite
    std::fs::write(install_dir.join("BVDKKH-Remote.exe"), b"broken-v2").unwrap();

    // Health check fails -> automatic rollback restores v1.5.20-binary
    let healthy = verify_or_rollback(
        &rollback_dir,
        &install_dir,
        Duration::from_millis(30),
        Duration::from_millis(10),
        || false,
    )
    .unwrap();
    assert!(!healthy);
    assert_eq!(
        std::fs::read(install_dir.join("BVDKKH-Remote.exe")).unwrap(),
        b"v1.5.20-binary"
    );

    // Healthy v2 succeeds without rollback
    std::fs::write(install_dir.join("BVDKKH-Remote.exe"), b"healthy-v2").unwrap();
    let healthy2 = verify_or_rollback(
        &rollback_dir,
        &install_dir,
        Duration::from_millis(30),
        Duration::from_millis(10),
        || true,
    )
    .unwrap();
    assert!(healthy2);
    assert_eq!(
        std::fs::read(install_dir.join("BVDKKH-Remote.exe")).unwrap(),
        b"healthy-v2"
    );

    let restored = restore_v1_files(&rollback_dir, &install_dir).unwrap();
    assert_eq!(restored, 1);
    let _ = std::fs::remove_dir_all(&root);
}

#[test]
fn test_vip_lock_policy() {
    let code = "987654321";
    let pw = "CustomSecret#2026";
    let policy_unlocked = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256(pw)),
        managed_password_hash: None,
    };
    assert!(authorize_viewer_password(code, pw, &policy_unlocked));
    assert!(!authorize_viewer_password(
        code,
        pw,
        &PasswordPolicy {
            vip_locked: true,
            custom_password_sha256: policy_unlocked.custom_password_sha256.clone(),
            managed_password_hash: None,
        }
    ));
}
