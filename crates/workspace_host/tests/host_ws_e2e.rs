use std::time::Duration;
use tokio::sync::watch;
use workspace_agent::identity::{PasswordPolicy, hash_password_sha256};
use workspace_codec::{OpenH264Decoder, VideoDecoder};
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_hs256};
use workspace_host::host_session::{HostRuntimeConfig, run_host_loop};
use workspace_proto::{
    Channel, FileControlMsg, InputMsg, MouseEvent, PingPayload, SessionMode, VideoCodec,
    decode_video_payload,
};
use workspace_relay::{RelayConfig, start_relay_servers};
use workspace_transport::ViewerRelayClient;

const SIGNING_SECRET: &[u8] = b"workspace-host-e2e-signing-secret-32-bytes!!";
const INTERNAL_SECRET: &str = "workspace-host-e2e-internal-secret";

fn now_unix() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

fn device_token(device_code: &str, is_vip: bool) -> String {
    let now = now_unix();
    sign_hs256(
        &DeviceAuthClaims {
            device_code: device_code.to_string(),
            machine_guid: "e2e-guid".to_string(),
            is_vip,
            iat: now,
            exp: now + 300,
        },
        SIGNING_SECRET,
    )
    .unwrap()
}

fn session_token(session_id: &str, device_code: &str, is_vip: bool, auto_auth: bool) -> String {
    let now = now_unix();
    sign_hs256(
        &RelaySessionClaims {
            sub: "1".to_string(),
            actor_name: "KTV E2E".to_string(),
            target_device_code: device_code.to_string(),
            session_id: session_id.to_string(),
            mode: "desktop".to_string(),
            is_vip,
            auto_auth_allowed: auto_auth,
            iat: now,
            exp: now + 60,
        },
        SIGNING_SECRET,
    )
    .unwrap()
}

async fn start_relay() -> workspace_relay::RelayServerHandle {
    start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: SIGNING_SECRET.to_vec(),
        ed25519_verifying_key: None,
        internal_secret: INTERNAL_SECRET.to_string(),
        max_queue_frames: 256,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn host_ws_full_duplex_e2e_synthetic() {
    let srv = start_relay().await;
    let host_ws = format!("ws://{}/ws/bvdkkh/host", srv.ws_addr);
    let signal_ws = format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr);
    let relay_ws = format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr);
    let code = "700100200";
    let pw = "E2ePass@2026";

    let tmp_dir = std::env::temp_dir().join("workspace_host_ws_e2e_fs");
    let _ = std::fs::remove_dir_all(&tmp_dir);
    std::fs::create_dir_all(&tmp_dir).unwrap();
    std::fs::write(tmp_dir.join("probe.txt"), b"hello-hospital").unwrap();

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let host_cfg = HostRuntimeConfig {
        signal_endpoint: host_ws,
        relay_endpoint: relay_ws.clone(),
        device_code: code.to_string(),
        device_jwt: device_token(code, false),
        hostname: "PC-E2E-TEST".to_string(),
        password_policy: PasswordPolicy {
            vip_locked: false,
            custom_password_sha256: Some(hash_password_sha256(pw)),
            managed_password_hash: None,
        },
        expected_password: Some(pw.to_string()),
        use_synthetic: true,
        enable_audio: false,
        once: true,
        unlock_pin_hash: None,
        ipc_state: None,
    };

    let host_task = tokio::spawn(run_host_loop(host_cfg, shutdown_rx));
    tokio::time::sleep(Duration::from_millis(150)).await;

    let (peer, mut viewer) = ViewerRelayClient::connect_ws(
        &signal_ws,
        &relay_ws,
        "sess-e2e-1".to_string(),
        code.to_string(),
        session_token("sess-e2e-1", code, false, false),
        SessionMode::Desktop,
        Some(pw.to_string()),
        false,
    )
    .await
    .expect("viewer connect_ws failed");

    assert_eq!(peer.device_code, code);
    assert!(!peer.displays.is_empty());

    // 1. Send Ping -> expect matching Pong
    let ping_ts = 424_242u64;
    let ping_bytes = PingPayload {
        timestamp_ms: ping_ts,
        is_pong: false,
    }
    .encode();
    viewer
        .send_encrypted(Channel::Ping, &ping_bytes)
        .await
        .unwrap();

    // 2. Send InputMsg::Mouse -> must be accepted without disconnecting
    let mouse_json = serde_json::to_vec(&InputMsg::Mouse(MouseEvent {
        mask: 0,
        x: 320,
        y: 240,
        modifiers: vec![],
    }))
    .unwrap();
    viewer
        .send_encrypted(Channel::Input, &mouse_json)
        .await
        .unwrap();

    // 3. Send FileTransfer ReadDir -> expect DirList with probe.txt
    let readdir_json = serde_json::to_vec(&FileControlMsg::ReadDir {
        request_id: 99,
        path: tmp_dir.to_string_lossy().to_string(),
        include_hidden: false,
    })
    .unwrap();
    viewer
        .send_encrypted(Channel::FileTransfer, &readdir_json)
        .await
        .unwrap();

    let mut got_video_decoded = false;
    let mut got_pong = false;
    let mut got_dirlist = false;
    let mut decoder = OpenH264Decoder::new().unwrap();

    let deadline = tokio::time::Instant::now() + Duration::from_secs(10);
    while !(got_video_decoded && got_pong && got_dirlist) && tokio::time::Instant::now() < deadline
    {
        let (ch, plain) = tokio::time::timeout(Duration::from_secs(3), viewer.recv_decrypted())
            .await
            .expect("timed out waiting for host frame")
            .expect("viewer recv_decrypted error");

        match ch {
            Channel::Video => {
                let (hdr, data) = decode_video_payload(&plain).unwrap();
                assert_eq!(hdr.codec, VideoCodec::H264);
                assert_eq!(hdr.width, 1280);
                assert_eq!(hdr.height, 720);
                if let Ok(Some(frame)) = decoder.decode(data) {
                    assert_eq!(frame.width, 1280);
                    assert_eq!(frame.height, 720);
                    assert!(!frame.bgra.is_empty());
                    got_video_decoded = true;
                }
            }
            Channel::Ping => {
                let p = PingPayload::decode(&plain).unwrap();
                if p.is_pong && p.timestamp_ms == ping_ts {
                    got_pong = true;
                }
            }
            Channel::FileTransfer => {
                let msg: FileControlMsg = serde_json::from_slice(&plain).unwrap();
                if let FileControlMsg::DirList {
                    request_id,
                    entries,
                    ..
                } = msg
                {
                    assert_eq!(request_id, 99);
                    assert!(entries.iter().any(|e| e.name == "probe.txt"));
                    got_dirlist = true;
                }
            }
            _ => {}
        }
    }

    assert!(got_video_decoded, "expected decoded H.264 video frame");
    assert!(got_pong, "expected matching Pong reply");
    assert!(got_dirlist, "expected FileTransfer DirList reply");

    let _ = shutdown_tx.send(true);
    drop(viewer);
    let _ = tokio::time::timeout(Duration::from_secs(3), host_task).await;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    srv.shutdown();
}

#[tokio::test]
async fn host_vip_lock_rejects_unauthorized_auto_auth() {
    let srv = start_relay().await;
    let host_ws = format!("ws://{}/ws/bvdkkh/host", srv.ws_addr);
    let signal_ws = format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr);
    let relay_ws = format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr);
    let code = "700100999";

    let (_shutdown_tx, shutdown_rx) = watch::channel(false);
    let host_cfg = HostRuntimeConfig {
        signal_endpoint: host_ws,
        relay_endpoint: relay_ws.clone(),
        device_code: code.to_string(),
        device_jwt: device_token(code, true),
        hostname: "PC-VIP-LOCKED".to_string(),
        password_policy: PasswordPolicy {
            vip_locked: true,
            custom_password_sha256: Some(hash_password_sha256("VipSecret")),
            managed_password_hash: None,
        },
        expected_password: Some("VipSecret".to_string()),
        use_synthetic: true,
        enable_audio: false,
        once: true,
        unlock_pin_hash: None,
        ipc_state: None,
    };

    let host_task = tokio::spawn(run_host_loop(host_cfg, shutdown_rx));
    tokio::time::sleep(Duration::from_millis(150)).await;

    // `auto_auth_allowed = false` in Relay JWT must be rejected on VIP-locked host.
    let res = ViewerRelayClient::connect_ws(
        &signal_ws,
        &relay_ws,
        "sess-vip-reject".to_string(),
        code.to_string(),
        session_token("sess-vip-reject", code, true, false),
        SessionMode::Desktop,
        None,
        true,
    )
    .await;

    assert!(
        res.is_err(),
        "VIP-locked host must reject unauthorized auto_auth"
    );
    let host_res = tokio::time::timeout(Duration::from_secs(3), host_task)
        .await
        .expect("host task hung")
        .expect("host task panicked");
    assert!(host_res.is_err());

    srv.shutdown();
}

#[tokio::test]
async fn host_vip_accepts_server_authorized_ed25519_auto_auth_without_popup() {
    use ed25519_dalek::SigningKey;
    use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_ed25519};
    use workspace_host::ipc::HostIpcState;

    let signing_key = SigningKey::from_bytes(&[77u8; 32]);
    let verifying_bytes = signing_key.verifying_key().to_bytes();
    let srv = start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: Vec::new(),
        ed25519_verifying_key: Some(verifying_bytes),
        internal_secret: INTERNAL_SECRET.to_string(),
        max_queue_frames: 256,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    })
    .await
    .unwrap();

    let host_ws = format!("ws://{}/ws/bvdkkh/host", srv.ws_addr);
    let signal_ws = format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr);
    let relay_ws = format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr);
    let code = "700100888";
    let now = now_unix();

    let dev_tok = sign_ed25519(
        &DeviceAuthClaims {
            device_code: code.to_string(),
            machine_guid: "vip-guid".to_string(),
            is_vip: true,
            iat: now,
            exp: now + 300,
        },
        &signing_key,
    )
    .unwrap();
    let viewer_tok = sign_ed25519(
        &RelaySessionClaims {
            sub: "admin-1".to_string(),
            actor_name: "Admin IT".to_string(),
            target_device_code: code.to_string(),
            session_id: "sess-vip-ed25519".to_string(),
            mode: "desktop".to_string(),
            is_vip: true,
            auto_auth_allowed: true,
            iat: now,
            exp: now + 60,
        },
        &signing_key,
    )
    .unwrap();

    let tmp_dir =
        std::env::temp_dir().join(format!("workspace_host_vip_ed25519_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp_dir);
    let ipc_state = std::sync::Arc::new(HostIpcState::with_config(
        code.to_string(),
        "PC-VIP-AUTH".to_string(),
        tmp_dir.clone(),
        false,
        PasswordPolicy {
            vip_locked: true,
            custom_password_sha256: None,
            managed_password_hash: None,
        },
        Default::default(),
    ));

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let host_task = tokio::spawn(run_host_loop(
        HostRuntimeConfig {
            signal_endpoint: host_ws,
            relay_endpoint: relay_ws.clone(),
            device_code: code.to_string(),
            device_jwt: dev_tok,
            hostname: "PC-VIP-AUTH".to_string(),
            password_policy: PasswordPolicy {
                vip_locked: true,
                custom_password_sha256: None,
                managed_password_hash: None,
            },
            expected_password: None,
            use_synthetic: true,
            enable_audio: false,
            once: true,
            unlock_pin_hash: None,
            ipc_state: Some(ipc_state.clone()),
        },
        shutdown_rx,
    ));
    tokio::time::sleep(Duration::from_millis(150)).await;

    let (peer, viewer) = ViewerRelayClient::connect_ws(
        &signal_ws,
        &relay_ws,
        "sess-vip-ed25519".to_string(),
        code.to_string(),
        viewer_tok,
        SessionMode::Desktop,
        None,
        true,
    )
    .await
    .expect("server-authorized Ed25519 VIP session must connect without popup");
    assert_eq!(peer.device_code, code);
    let active = ipc_state.snapshot_incoming_sessions();
    assert!(
        active
            .iter()
            .any(|s| s.session_id == "sess-vip-ed25519" && s.state == "active")
    );

    let _ = shutdown_tx.send(true);
    drop(viewer);
    let _ = tokio::time::timeout(Duration::from_secs(3), host_task).await;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    srv.shutdown();
}
