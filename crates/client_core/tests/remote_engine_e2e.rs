use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier};
use shared_protocol::workspace_identity::{SignedDeviceBinding, device_binding_signing_bytes};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::watch;
use uuid::Uuid;
use workspace_agent::identity::PasswordPolicy;
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_ed25519};
use workspace_host::host_session::{HostRuntimeConfig, run_host_loop};
use workspace_host::ipc::{HostIpcState, spawn_ipc_server};
use workspace_relay::{RelayConfig, start_relay_servers};

fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

#[tokio::test]
async fn client_core_frb_remote_engine_and_ipc_binding_e2e() {
    let signing_key = SigningKey::from_bytes(&[88u8; 32]);
    let verifying_bytes = signing_key.verifying_key().to_bytes();
    let srv = start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: Vec::new(),
        ed25519_verifying_key: Some(verifying_bytes),
        internal_secret: "client-core-e2e-internal-secret".to_string(),
        max_queue_frames: 256,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    })
    .await
    .unwrap();

    let host_ws = format!("ws://{}/ws/bvdkkh/host", srv.ws_addr);
    let signal_ws = format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr);
    let relay_ws = format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr);
    let code = "800100200";
    let now = now_unix();

    let dev_tok = sign_ed25519(
        &DeviceAuthClaims {
            device_code: code.to_string(),
            machine_guid: "cc-guid".to_string(),
            is_vip: false,
            iat: now,
            exp: now + 300,
        },
        &signing_key,
    )
    .unwrap();

    let tmp_dir = std::env::temp_dir().join(format!("client_core_e2e_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp_dir);
    std::fs::create_dir_all(&tmp_dir).unwrap();
    std::fs::write(tmp_dir.join("probe_frb.txt"), b"ok-frb").unwrap();

    let ipc_state = std::sync::Arc::new(HostIpcState::with_config(
        code.to_string(),
        "PC-FRB-E2E".to_string(),
        tmp_dir.clone(),
        false,
        PasswordPolicy::default(),
        Default::default(),
    ));

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let ipc_handle =
        spawn_ipc_server(tmp_dir.clone(), ipc_state.clone(), shutdown_rx.clone()).unwrap();

    // 1. Test client_core -> workspace_host IPC Ed25519 User<->Device binding challenge
    let uid = Uuid::now_v7();
    let client_dev_id = Uuid::now_v7();
    let signed_json = client_core::api::host_ipc_sign_device_binding(
        Some(tmp_dir.to_string_lossy().to_string()),
        uid.to_string(),
        client_dev_id.to_string(),
        "frb-nonce-1".to_string(),
    )
    .expect("host_ipc_sign_device_binding failed");
    let signed: SignedDeviceBinding = serde_json::from_str(&signed_json).unwrap();
    assert_eq!(signed.device_code, code);
    let msg = device_binding_signing_bytes(
        &signed.device_code,
        signed.user_id,
        signed.client_device_id,
        &signed.nonce,
        signed.issued_at_unix,
    );
    let sig_arr: [u8; 64] = URL_SAFE_NO_PAD
        .decode(&signed.machine_signature_b64)
        .unwrap()
        .try_into()
        .unwrap();
    ipc_state
        .machine_key
        .verifying_key()
        .verify(&msg, &Signature::from_bytes(&sig_arr))
        .expect("Ed25519 binding signature must verify");
    // Ensure a tampered binding fails verification
    let other_key = SigningKey::from_bytes(&[99u8; 32]);
    let forged = other_key.sign(&msg);
    assert!(
        ipc_state
            .machine_key
            .verifying_key()
            .verify(&msg, &forged)
            .is_err()
    );

    // 2. Start headless synthetic host
    let host_task = tokio::spawn(run_host_loop(
        HostRuntimeConfig {
            signal_endpoint: host_ws,
            relay_endpoint: relay_ws.clone(),
            device_code: code.to_string(),
            device_jwt: dev_tok,
            hostname: "PC-FRB-E2E".to_string(),
            password_policy: PasswordPolicy::default(),
            expected_password: None,
            use_synthetic: true,
            enable_audio: false,
            once: true,
            unlock_pin_hash: None,
            ipc_state: Some(ipc_state),
        },
        shutdown_rx,
    ));
    tokio::time::sleep(Duration::from_millis(150)).await;

    // 3. Connect via unified client_core::api::remote_* using Ed25519 Relay JWT
    let viewer_tok = sign_ed25519(
        &RelaySessionClaims {
            sub: uid.to_string(),
            actor_name: "KTV FRB".to_string(),
            target_device_code: code.to_string(),
            session_id: "sess-frb-1".to_string(),
            mode: "desktop".to_string(),
            is_vip: false,
            auto_auth_allowed: true,
            iat: now,
            exp: now + 60,
        },
        &signing_key,
    )
    .unwrap();

    client_core::api::remote_init(client_core::api::RemoteClientConfigDto {
        device_code: "900100200".to_string(),
        relay_ws_url: signal_ws.clone(),
        api_internal_url: String::new(),
        api_auth_token: String::new(),
    });
    client_core::api::remote_connect(
        code.to_string(),
        Some(viewer_tok),
        None,
        Some("sess-frb-1".to_string()),
        Some("KTV FRB".to_string()),
        Some(signal_ws),
        Some(relay_ws),
        Some("desktop".to_string()),
        true,
    )
    .expect("remote_connect failed");

    // 4. Wait for connected + decoded 1280x720 RGBA frame
    let deadline = Instant::now() + Duration::from_secs(12);
    let mut got_frame = false;
    while Instant::now() < deadline {
        if let Some(frame) = client_core::api::remote_poll_frame(Some(code.to_string())) {
            assert_eq!(frame.width, 1280);
            assert_eq!(frame.height, 720);
            assert_eq!(frame.rgba.len(), 1280 * 720 * 4);
            got_frame = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(
        got_frame,
        "expected decoded 1280x720 RGBA frame via client_core"
    );

    // 5. Send input + list_dir -> verify file_dir_list event
    let mouse_json = serde_json::to_string(&workspace_proto::InputMsg::Mouse(
        workspace_proto::MouseEvent {
            mask: 0,
            x: 100,
            y: 120,
            modifiers: vec![],
        },
    ))
    .unwrap();
    client_core::api::remote_send_input_json(Some(code.to_string()), mouse_json)
        .expect("remote_send_input_json failed");
    client_core::api::remote_list_dir(
        Some(code.to_string()),
        tmp_dir.to_string_lossy().to_string(),
        false,
    )
    .expect("remote_list_dir failed");

    let mut got_dir = false;
    let ev_deadline = Instant::now() + Duration::from_secs(5);
    while Instant::now() < ev_deadline {
        for ev in client_core::api::remote_poll_events() {
            if ev.kind == "file_dir_list" && ev.data_json.contains("probe_frb.txt") {
                got_dir = true;
                break;
            }
        }
        if got_dir {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(got_dir, "expected file_dir_list containing probe_frb.txt");

    client_core::api::remote_disconnect(Some(code.to_string()));
    let _ = shutdown_tx.send(true);
    let _ = ipc_handle.join();
    let _ = tokio::time::timeout(Duration::from_secs(3), host_task).await;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    srv.shutdown();
}
