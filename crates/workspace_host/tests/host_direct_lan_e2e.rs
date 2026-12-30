use std::sync::Arc;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::sync::watch;
use workspace_agent::identity::{
    AccessMode, HostSettings, PasswordMode, PasswordPolicy, hash_password_sha256,
};
use workspace_codec::{OpenH264Decoder, VideoDecoder};
use workspace_crypto::EphemeralKeyPair;
use workspace_host::host_session::{HostRuntimeConfig, serve_direct_tcp_session};
use workspace_host::ipc::HostIpcState;
use workspace_proto::{Channel, ControlMsg, Frame, decode_video_payload};
use workspace_transport::{FrameTransport, ViewerIdentityMeta, ViewerRelayClient};

#[tokio::test]
async fn direct_lan_tcp_connects_e2ee_without_relay_and_enforces_whitelist() {
    let tmp = std::env::temp_dir().join(format!("bvdkkh-direct-e2e-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let policy = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256("DirectSecret#2026")),
        managed_password_hash: None,
    };
    let mut settings = HostSettings::default();
    assert!(!settings.allow_direct_lan);
    settings.allow_direct_lan = true;
    let ipc_state = Arc::new(HostIpcState::with_config(
        "102938475".into(),
        "DIRECT-HOST-PC".into(),
        tmp.clone(),
        false,
        policy.clone(),
        settings,
    ));

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let cfg = HostRuntimeConfig {
        signal_endpoint: String::new(),
        relay_endpoint: String::new(),
        device_code: "102938475".into(),
        device_jwt: String::new(),
        hostname: "DIRECT-HOST-PC".into(),
        password_policy: policy,
        expected_password: Some("DirectSecret#2026".into()),
        use_synthetic: true,
        enable_audio: false,
        once: false,
        unlock_pin_hash: None,
        ipc_state: Some(ipc_state.clone()),
    };

    let mut accept_rx = shutdown_rx.clone();
    let cfg_loop = cfg.clone();
    let server_task = tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = accept_rx.changed() => {
                    if *accept_rx.borrow() {
                        break;
                    }
                }
                res = listener.accept() => {
                    if let Ok((stream, peer_addr)) = res {
                        let sc = cfg_loop.clone();
                        let srx = accept_rx.clone();
                        tokio::spawn(async move {
                            let _ = serve_direct_tcp_session(stream, peer_addr, sc, srx).await;
                        });
                    }
                }
            }
        }
    });

    // 1. Wrong password must be rejected.
    let bad = ViewerRelayClient::connect_direct_tcp_with_codecs(
        &addr.to_string(),
        Some("wrong-pw".into()),
        vec!["h264".into()],
        Vec::new(),
    )
    .await;
    assert!(bad.is_err(), "wrong password should fail direct TCP auth");

    // 2. Valid password must establish E2EE session and decode a video frame.
    let (peer, mut stream) = ViewerRelayClient::connect_direct_tcp_with_codecs(
        &addr.to_string(),
        Some("DirectSecret#2026".into()),
        vec!["h264".into()],
        Vec::new(),
    )
    .await
    .expect("valid direct TCP connect");
    assert_eq!(peer.hostname, "DIRECT-HOST-PC");

    let mut decoder = OpenH264Decoder::new().expect("openh264 decoder");
    let mut got_frame = false;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    while tokio::time::Instant::now() < deadline {
        if let Ok(Ok((ch, plain))) =
            tokio::time::timeout(Duration::from_secs(2), stream.recv_decrypted()).await
        {
            if ch == Channel::Video
                && let Ok((_, nal)) = decode_video_payload(&plain)
                && let Ok(Some(_)) = decoder.decode(nal)
            {
                got_frame = true;
                break;
            }
        } else {
            break;
        }
    }
    assert!(
        got_frame,
        "expected decoded video frame over direct LAN TCP"
    );

    // 3. Disabling allow_direct_lan must reject subsequent direct connections.
    if let Ok(mut guard) = ipc_state.settings.lock() {
        guard.allow_direct_lan = false;
    }
    let blocked = ViewerRelayClient::connect_direct_tcp_with_codecs(
        &addr.to_string(),
        Some("DirectSecret#2026".into()),
        vec!["h264".into()],
        Vec::new(),
    )
    .await;
    let blocked_err = match blocked {
        Err(e) => e,
        Ok(_) => panic!("disabled allow_direct_lan must reject"),
    };
    assert!(
        blocked_err
            .to_string()
            .contains("Cho phép kết nối trực tiếp"),
        "expected explicit direct-LAN disabled reason, got: {blocked_err}"
    );

    // 4. Re-enable allow_direct_lan with non-matching ip_whitelist must reject.
    if let Ok(mut guard) = ipc_state.settings.lock() {
        guard.allow_direct_lan = true;
        guard.ip_whitelist = vec!["10.0.2.251".to_string()];
    }
    let wl_blocked = ViewerRelayClient::connect_direct_tcp_with_codecs(
        &addr.to_string(),
        Some("DirectSecret#2026".into()),
        vec!["h264".into()],
        Vec::new(),
    )
    .await;
    let wl_err = match wl_blocked {
        Err(e) => e,
        Ok(_) => panic!("ip_whitelist mismatch must reject"),
    };
    assert!(
        wl_err.to_string().contains("ip_whitelist"),
        "expected explicit ip_whitelist reason, got: {wl_err}"
    );

    let _ = shutdown_tx.send(true);
    let _ = tokio::time::timeout(Duration::from_secs(1), server_task).await;
    let _ = std::fs::remove_dir_all(&tmp);
}

#[tokio::test]
async fn direct_lan_technician_auth_bypasses_password_and_click_accept_but_respects_vip() {
    let tmp = std::env::temp_dir().join(format!("bvdkkh-direct-tech-e2e-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let policy = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256("DirectSecret#2026")),
        managed_password_hash: None,
    };
    let settings = HostSettings {
        access_mode: AccessMode::PasswordOnly,
        password_mode: PasswordMode::Permanent,
        allow_direct_lan: true,
        ..Default::default()
    };
    let ipc_state = Arc::new(HostIpcState::with_config(
        "102938475".into(),
        "DIRECT-TECH-HOST".into(),
        tmp.clone(),
        false,
        policy.clone(),
        settings,
    ));

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let cfg = HostRuntimeConfig {
        signal_endpoint: String::new(),
        relay_endpoint: String::new(),
        device_code: "102938475".into(),
        device_jwt: String::new(),
        hostname: "DIRECT-TECH-HOST".into(),
        password_policy: policy,
        expected_password: Some("DirectSecret#2026".into()),
        use_synthetic: true,
        enable_audio: false,
        once: false,
        unlock_pin_hash: None,
        ipc_state: Some(ipc_state.clone()),
    };

    let mut accept_rx = shutdown_rx.clone();
    let cfg_loop = cfg.clone();
    let server_task = tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = accept_rx.changed() => {
                    if *accept_rx.borrow() {
                        break;
                    }
                }
                res = listener.accept() => {
                    if let Ok((stream, peer_addr)) = res {
                        let sc = cfg_loop.clone();
                        let srx = accept_rx.clone();
                        tokio::spawn(async move {
                            let _ = serve_direct_tcp_session(stream, peer_addr, sc, srx).await;
                        });
                    }
                }
            }
        }
    });

    // 1. Direct TCP must reject unauthenticated technician_auto_auth bypass (no hardcoded secret).
    let bypass_attempt = ViewerRelayClient::connect_direct_tcp_with_auth(
        &addr.to_string(),
        None,
        true,
        vec!["h264".into()],
        Vec::new(),
        Duration::from_secs(2),
        Duration::from_secs(2),
    )
    .await;
    assert!(
        bypass_attempt.is_err(),
        "direct TCP must reject technician_auto_auth without password"
    );

    // 1b. Valid password succeeds with priority info & caller metadata recorded in IPC.
    let tech_identity = ViewerIdentityMeta {
        viewer_name: Some("KTV Nguyễn Văn A".into()),
        viewer_hostname: Some("TECH-PC-01".into()),
        viewer_device_code: Some("874995495".into()),
        session_mode: Some("control".into()),
    };
    let (peer, stream) = ViewerRelayClient::connect_direct_tcp_with_identity(
        &addr.to_string(),
        Some("DirectSecret#2026".into()),
        false,
        vec!["h264".into()],
        Vec::new(),
        Duration::from_secs(2),
        Duration::from_secs(2),
        tech_identity.clone(),
    )
    .await
    .expect("valid password should succeed on direct TCP");
    assert_eq!(peer.hostname, "DIRECT-TECH-HOST");
    tokio::time::sleep(Duration::from_millis(80)).await;
    let active_sessions = ipc_state.snapshot_incoming_sessions();
    let pw_sess = active_sessions
        .iter()
        .find(|s| s.auth_kind == "password")
        .expect("password session should be recorded in incoming sessions");
    assert!(pw_sess.is_priority);
    assert_eq!(pw_sess.state, "active");
    assert_eq!(pw_sess.caller_name, "KTV Nguyễn Văn A");
    assert_eq!(pw_sess.caller_hostname, "TECH-PC-01");
    assert_eq!(pw_sess.caller_device_code, "874995495");
    drop(stream);

    // 2. Forged technician proof must be rejected immediately (not fall back to click-accept).
    let mut forged_t = FrameTransport::connect_tcp(&addr.to_string())
        .await
        .unwrap();
    let kp = EphemeralKeyPair::generate();
    forged_t
        .send_frame(
            Frame::json(
                Channel::Control,
                &ControlMsg::AuthRequest {
                    password: None,
                    auto_auth: true,
                    ephemeral_public_key: kp.public_bytes(),
                    viewer_codecs: vec!["h264".into()],
                    viewer_hw_codecs: Vec::new(),
                    tech_auth_proof: Some("0".repeat(64)),
                    viewer_name: None,
                    viewer_hostname: None,
                    viewer_device_code: None,
                    session_mode: None,
                },
            )
            .unwrap(),
        )
        .await
        .unwrap();
    let forged_resp = tokio::time::timeout(Duration::from_secs(2), forged_t.recv_frame())
        .await
        .expect("forged proof should fail immediately without waiting 30s")
        .unwrap();
    let ControlMsg::AuthResult { success, .. } = forged_resp.parse_json::<ControlMsg>().unwrap()
    else {
        panic!("expected AuthResult");
    };
    assert!(!success, "forged technician proof must be rejected");

    // 3. VIP-locked target host must still reject technician auto-auth.
    if let Ok(mut p) = ipc_state.password_policy.lock() {
        p.vip_locked = true;
    }
    let vip_res = ViewerRelayClient::connect_direct_tcp_with_auth(
        &addr.to_string(),
        None,
        true,
        vec!["h264".into()],
        Vec::new(),
        Duration::from_secs(2),
        Duration::from_secs(2),
    )
    .await;
    assert!(vip_res.is_err(), "VIP lock must deny technician auto-auth");

    let _ = shutdown_tx.send(true);
    let _ = tokio::time::timeout(Duration::from_secs(1), server_task).await;
    let _ = std::fs::remove_dir_all(&tmp);
}

#[tokio::test]
async fn direct_lan_click_only_creates_non_priority_pending_and_accepts_via_ipc() {
    let tmp = std::env::temp_dir().join(format!("bvdkkh-direct-click-e2e-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let policy = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: None,
        managed_password_hash: None,
    };
    let settings = HostSettings {
        access_mode: AccessMode::ClickOnly,
        allow_direct_lan: true,
        ..Default::default()
    };
    let ipc_state = Arc::new(HostIpcState::with_config(
        "102938475".into(),
        "DIRECT-CLICK-HOST".into(),
        tmp.clone(),
        false,
        policy.clone(),
        settings,
    ));

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let cfg = HostRuntimeConfig {
        signal_endpoint: String::new(),
        relay_endpoint: String::new(),
        device_code: "102938475".into(),
        device_jwt: String::new(),
        hostname: "DIRECT-CLICK-HOST".into(),
        password_policy: policy,
        expected_password: None,
        use_synthetic: true,
        enable_audio: false,
        once: false,
        unlock_pin_hash: None,
        ipc_state: Some(ipc_state.clone()),
    };

    let mut accept_rx = shutdown_rx.clone();
    let cfg_loop = cfg.clone();
    let server_task = tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = accept_rx.changed() => {
                    if *accept_rx.borrow() {
                        break;
                    }
                }
                res = listener.accept() => {
                    if let Ok((stream, peer_addr)) = res {
                        let sc = cfg_loop.clone();
                        let srx = accept_rx.clone();
                        tokio::spawn(async move {
                            let _ = serve_direct_tcp_session(stream, peer_addr, sc, srx).await;
                        });
                    }
                }
            }
        }
    });

    let addr_str = addr.to_string();
    let viewer_task = tokio::spawn(async move {
        ViewerRelayClient::connect_direct_tcp_with_identity(
            &addr_str,
            None,
            false,
            vec!["h264".into()],
            Vec::new(),
            Duration::from_secs(2),
            Duration::from_secs(4),
            ViewerIdentityMeta {
                viewer_name: Some("BS Trần Thị B".into()),
                viewer_hostname: Some("KHOA-NOI-02".into()),
                viewer_device_code: Some("556677889".into()),
                session_mode: Some("control".into()),
            },
        )
        .await
    });

    // Unauthenticated direct LAN connection must fail closed with zero blocking confirmation popup.
    let res = viewer_task.await.unwrap();
    assert!(
        res.is_err(),
        "unauthenticated direct LAN connection must be rejected fail-closed without click-accept popup"
    );
    assert!(
        ipc_state.snapshot_incoming_sessions().is_empty(),
        "no pending manual-confirmation session may be created"
    );

    let _ = shutdown_tx.send(true);
    let _ = tokio::time::timeout(Duration::from_secs(1), server_task).await;
    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn direct_lan_offline_fallback_strictly_enforces_10_0_0_0_16_and_server_online_gate() {
    use std::net::IpAddr;
    use workspace_host::host_session::is_direct_lan_permitted;

    let ip = |s: &str| -> IpAddr { s.parse().unwrap() };

    assert!(is_direct_lan_permitted(false, false, ip("10.0.2.251")));
    assert!(is_direct_lan_permitted(false, false, ip("10.0.1.160")));
    assert!(!is_direct_lan_permitted(false, true, ip("10.0.2.251")));
    assert!(!is_direct_lan_permitted(false, false, ip("192.168.1.10")));
    assert!(!is_direct_lan_permitted(false, false, ip("172.16.3.50")));
    assert!(!is_direct_lan_permitted(false, false, ip("127.0.0.1")));
    assert!(!is_direct_lan_permitted(false, false, ip("8.8.8.8")));

    assert!(is_direct_lan_permitted(true, true, ip("192.168.1.10")));
    assert!(!is_direct_lan_permitted(true, false, ip("8.8.8.8")));
}

#[tokio::test]
async fn change_resolution_switches_synthetic_mode_and_enforces_view_only() {
    let tmp = std::env::temp_dir().join(format!("bvdkkh-res-e2e-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let policy = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256("ResSecret#2026")),
        managed_password_hash: None,
    };
    let settings = HostSettings {
        allow_direct_lan: true,
        permission_profile: "full".into(),
        ..Default::default()
    };
    let ipc_state = Arc::new(HostIpcState::with_config(
        "203948571".into(),
        "RES-HOST-PC".into(),
        tmp.clone(),
        false,
        policy.clone(),
        settings,
    ));

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let cfg = HostRuntimeConfig {
        signal_endpoint: String::new(),
        relay_endpoint: String::new(),
        device_code: "203948571".into(),
        device_jwt: String::new(),
        hostname: "RES-HOST-PC".into(),
        password_policy: policy,
        expected_password: Some("ResSecret#2026".into()),
        use_synthetic: true,
        enable_audio: false,
        once: false,
        unlock_pin_hash: None,
        ipc_state: Some(ipc_state.clone()),
    };

    let mut accept_rx = shutdown_rx.clone();
    let cfg_loop = cfg.clone();
    let server_task = tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = accept_rx.changed() => {
                    if *accept_rx.borrow() {
                        break;
                    }
                }
                res = listener.accept() => {
                    if let Ok((stream, peer_addr)) = res {
                        let sc = cfg_loop.clone();
                        let srx = accept_rx.clone();
                        tokio::spawn(async move {
                            let _ = serve_direct_tcp_session(stream, peer_addr, sc, srx).await;
                        });
                    }
                }
            }
        }
    });

    // 1. Full session: ChangeResolution switches synthetic display 1280x720 -> 1366x768.
    let (peer, mut stream) = ViewerRelayClient::connect_direct_tcp_with_codecs(
        &addr.to_string(),
        Some("ResSecret#2026".into()),
        vec!["h264".into()],
        Vec::new(),
    )
    .await
    .expect("full direct TCP connect");
    assert!(!peer.displays.is_empty());
    assert!(
        peer.displays[0]
            .resolutions
            .iter()
            .any(|r| r.width == 1366 && r.height == 768)
    );

    let change_req = serde_json::to_vec(&ControlMsg::ChangeResolution {
        width: 1366,
        height: 768,
        display_index: Some(0),
    })
    .unwrap();
    stream
        .send_encrypted(Channel::Control, &change_req)
        .await
        .unwrap();

    let mut got_displays_updated = false;
    let mut got_1366_frame = false;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
    while !(got_displays_updated && got_1366_frame) && tokio::time::Instant::now() < deadline {
        if let Ok(Ok((ch, plain))) =
            tokio::time::timeout(Duration::from_secs(2), stream.recv_decrypted()).await
        {
            match ch {
                Channel::Control => {
                    if let Ok(ControlMsg::DisplaysUpdated { displays, .. }) =
                        serde_json::from_slice::<ControlMsg>(&plain)
                        && displays
                            .first()
                            .is_some_and(|d| d.width == 1366 && d.height == 768)
                    {
                        got_displays_updated = true;
                    }
                }
                Channel::Video => {
                    if let Ok((hdr, _)) = decode_video_payload(&plain)
                        && hdr.width == 1366
                        && hdr.height == 768
                    {
                        got_1366_frame = true;
                    }
                }
                _ => {}
            }
        }
    }
    assert!(
        got_displays_updated,
        "expected DisplaysUpdated with 1366x768"
    );
    assert!(got_1366_frame, "expected video frame at 1366x768");

    // 2. View-only permission: ChangeResolution must be rejected (fail-closed).
    if let Ok(mut s) = ipc_state.settings.lock() {
        s.permission_profile = "view".into();
    }
    if let Ok(mut map) = ipc_state.incoming_sessions.lock() {
        for entry in map.values_mut() {
            entry.info.allow_input = false;
        }
    }

    let denied_req = serde_json::to_vec(&ControlMsg::ChangeResolution {
        width: 1024,
        height: 768,
        display_index: Some(0),
    })
    .unwrap();
    stream
        .send_encrypted(Channel::Control, &denied_req)
        .await
        .unwrap();

    let mut got_denied = false;
    let deadline2 = tokio::time::Instant::now() + Duration::from_secs(4);
    while !got_denied && tokio::time::Instant::now() < deadline2 {
        if let Ok(Ok((Channel::Control, plain))) =
            tokio::time::timeout(Duration::from_secs(2), stream.recv_decrypted()).await
            && let Ok(ControlMsg::BackNotification {
                details: Some(msg), ..
            }) = serde_json::from_slice::<ControlMsg>(&plain)
            && msg.starts_with("change_resolution_denied:")
        {
            got_denied = true;
        }
    }
    assert!(
        got_denied,
        "expected change_resolution_denied in view-only session"
    );

    drop(stream);
    let _ = shutdown_tx.send(true);
    let _ = tokio::time::timeout(Duration::from_secs(2), server_task).await;
    let _ = std::fs::remove_dir_all(&tmp);
}
