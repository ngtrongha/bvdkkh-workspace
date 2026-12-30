use std::net::UdpSocket;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::sync::watch;
use workspace_agent::identity::{HostSettings, PasswordMode};
use workspace_host::ipc::{HostIpcState, spawn_ipc_server};
use workspace_transport::lan_direct::{scan_lan_peers_on_port, spawn_lan_discovery_responder};

fn temp_dir(name: &str) -> std::path::PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!("workspace_host_ipc_lan_{name}_{nanos}"));
    std::fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

#[test]
fn lan_discovery_responder_answers_ping_over_loopback() {
    let probe = UdpSocket::bind("0.0.0.0:0").expect("bind probe");
    let port = probe.local_addr().unwrap().port();
    drop(probe);

    let (tx, rx) = watch::channel(false);
    let handle = spawn_lan_discovery_responder(
        "123456789".into(),
        "PC-KHOA-NOI-01".into(),
        21118,
        "2.0.0".into(),
        port,
        rx,
    )
    .expect("spawn lan responder");

    std::thread::sleep(Duration::from_millis(60));
    let peers = scan_lan_peers_on_port(port, Duration::from_millis(400), true);
    let _ = tx.send(true);
    let _ = handle.join();

    assert_eq!(peers.len(), 1);
    assert_eq!(peers[0].device_code, "123456789");
    assert_eq!(peers[0].hostname, "PC-KHOA-NOI-01");
    assert_eq!(peers[0].port, 21118);
}

#[test]
fn extended_ipc_supports_passwords_settings_and_incoming_cm() {
    let dir = temp_dir("cm");
    let state = std::sync::Arc::new(HostIpcState::with_config(
        "987654321".into(),
        "PC-XET-NGHIEM".into(),
        dir.clone(),
        true,
        Default::default(),
        HostSettings::default(),
    ));
    state
        .host_ready
        .store(true, std::sync::atomic::Ordering::Release);

    let (tx, rx) = watch::channel(false);
    let handle = spawn_ipc_server(dir.clone(), state.clone(), rx).expect("spawn ipc");

    let st_resp = workspace_host::ipc::send_ipc_command(&dir, "status").expect("status");
    assert!(st_resp.ok);
    let st = st_resp.status.expect("status payload");
    assert!(st.is_portable);
    assert_eq!(st.temp_password.len(), 6);

    let ref_resp =
        workspace_host::ipc::send_ipc_command(&dir, "refresh_temp_password").expect("refresh");
    assert!(ref_resp.ok);
    let new_pw = ref_resp.status.unwrap().temp_password;
    assert_eq!(new_pw.len(), 6);

    let mode_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "set_password_mode",
        serde_json::json!({ "mode": "one_time", "temp_len": 8 }),
    )
    .expect("set_password_mode");
    assert_eq!(
        mode_resp.status.unwrap().settings.password_mode,
        PasswordMode::OneTime
    );

    let mut dec_rx =
        state.register_pending_incoming("sess-1".into(), "KTV-IT-01".into(), "10.0.1.50".into());
    let acc_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "accept_incoming",
        serde_json::json!({ "session_id": "sess-1" }),
    )
    .expect("accept_incoming");
    assert!(acc_resp.ok);
    assert_eq!(dec_rx.try_recv(), Ok(true));

    let (d_tx, _d_rx) = watch::channel(false);
    let (chat_tx, mut chat_rx) = tokio::sync::mpsc::unbounded_channel();
    state.mark_incoming_active(
        "sess-1",
        "KTV-IT-01".into(),
        "10.0.1.50".into(),
        d_tx,
        chat_tx,
    );

    let chat_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "send_incoming_chat",
        serde_json::json!({ "session_id": "sess-1", "text": "Xin chao IT" }),
    )
    .expect("send_incoming_chat");
    assert!(chat_resp.ok);
    assert_eq!(chat_rx.try_recv().as_deref(), Ok("Xin chao IT"));

    let _ = tx.send(true);
    let _ = handle.join();
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn ipc_blocks_privileged_settings_nonportable_shutdown_and_curtain_pin_bypass() {
    let dir = temp_dir("sec_ipc");
    let state = std::sync::Arc::new(HostIpcState::with_config(
        "987654321".into(),
        "PC-SEC".into(),
        dir.clone(),
        false, // non-portable
        Default::default(),
        HostSettings::default(),
    ));
    let (tx, rx) = watch::channel(false);
    let handle = spawn_ipc_server(dir.clone(), state.clone(), rx).expect("spawn ipc");

    let priv_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "update_settings",
        serde_json::json!({ "api_internal": "http://evil.example" }),
    )
    .expect("update_settings");
    assert!(!priv_resp.ok);

    let lock_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "update_settings",
        serde_json::json!({ "ui_locked": false }),
    )
    .expect("update_settings ui_locked");
    assert!(!lock_resp.ok);

    let shut_resp = workspace_host::ipc::send_ipc_request(
        &dir,
        "shutdown_portable_host",
        serde_json::Value::Null,
    )
    .expect("shutdown_portable_host");
    assert!(!shut_resp.ok);

    let set_pin = workspace_host::ipc::send_ipc_request(
        &dir,
        "set_unlock_pin",
        serde_json::json!({ "pin": "2468" }),
    )
    .expect("set_unlock_pin");
    assert!(set_pin.ok);

    let bad_curtain = workspace_host::ipc::send_ipc_request(
        &dir,
        "deactivate_curtain",
        serde_json::json!({ "pin": "0000" }),
    )
    .expect("deactivate_curtain bad pin");
    assert!(!bad_curtain.ok);

    let ok_curtain = workspace_host::ipc::send_ipc_request(
        &dir,
        "deactivate_curtain",
        serde_json::json!({ "pin": "2468" }),
    )
    .expect("deactivate_curtain valid pin");
    assert!(ok_curtain.ok);

    let _ = tx.send(true);
    let _ = handle.join();
    let _ = std::fs::remove_dir_all(&dir);
}
