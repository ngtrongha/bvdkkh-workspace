use axum::{Router, routing::get};
use std::net::IpAddr;
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use workspace_capture::{ScreenCapturer, SyntheticCapturer};
use workspace_codec::{OpenH264Decoder, OpenH264Encoder, VideoDecoder, VideoEncoder};
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_hs256};
use workspace_proto::{
    Channel, DisplayInfo, FileControlMsg, InputMsg, MouseEvent, PeerInfo, SessionMode,
    SignalingMsg, VideoPacketHeader, decode_file_chunk, decode_video_payload, encode_video_payload,
};
use workspace_relay::{RelayConfig, start_relay_servers};
use workspace_transport::{
    ApiEndpointSelector, ApiRouteKind, ClipboardGuard, DirectServerGate, FileSystemHandler,
    FrameTransport, HostRelayClient, SERVER_OFFLINE_GRACE, TransportFallbackPolicy,
    ViewerRelayClient, WEBRTC_FALLBACK_COOLDOWN, is_allowed_lan_ip, redact_origin,
};

const TEST_SECRET: &[u8] = b"bvdkkh-e2e-signing-secret-must-be-32-bytes!";

#[tokio::test]
async fn api_selector_is_lan_only_and_fail_closed() {
    // Boot fake internal health server
    let app = Router::new().route("/healthz", get(|| async { "ok" }));
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let srv = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let internal_url = format!("http://{addr}");
    let selector =
        ApiEndpointSelector::new(&internal_url).with_probe_timeout(Duration::from_millis(500));

    let s1 = selector.resolve(None).await;
    assert_eq!(s1.kind, ApiRouteKind::Internal);
    assert_eq!(s1.origin, internal_url);
    assert!(s1.reachable);

    // Custom origin untouched and redacted
    let custom = selector
        .resolve(Some("https://user:pass@custom.example.com:8443/api?foo=1"))
        .await;
    assert_eq!(custom.kind, ApiRouteKind::Custom);
    assert_eq!(custom.origin, "https://custom.example.com:8443");
    assert_eq!(
        redact_origin("http://admin:123@10.0.0.5:21114/path"),
        "http://10.0.0.5:21114"
    );

    // Stop internal server, invalidate cache -> stays LAN-only with reachable = false (no public fallback)
    srv.abort();
    selector.invalidate_on_transport_error().await;
    let s2 = selector.resolve(None).await;
    assert_eq!(s2.kind, ApiRouteKind::Internal);
    assert_eq!(s2.origin, internal_url);
    assert!(!s2.reachable);
}

#[test]
fn lan_direct_fence_fallback_policy_and_clipboard_guard() {
    // Strict 10.0.0.0/16 fence
    assert!(is_allowed_lan_ip("10.0.0.1".parse::<IpAddr>().unwrap()));
    assert!(is_allowed_lan_ip(
        "::ffff:10.0.255.254".parse::<IpAddr>().unwrap()
    ));
    assert!(!is_allowed_lan_ip("10.1.0.1".parse::<IpAddr>().unwrap()));
    assert!(!is_allowed_lan_ip("172.16.3.28".parse::<IpAddr>().unwrap()));
    assert!(!is_allowed_lan_ip(
        "192.168.1.10".parse::<IpAddr>().unwrap()
    ));

    // 12s offline grace gate
    let t0 = Instant::now();
    let mut gate = DirectServerGate::new(SERVER_OFFLINE_GRACE);
    gate.update_server_status(false, t0);
    assert!(!gate.should_listen(true, false, t0 + Duration::from_secs(11)));
    assert!(gate.should_listen(true, false, t0 + Duration::from_secs(12)));
    assert!(!gate.should_listen(true, true, t0 + Duration::from_secs(20)));
    gate.update_server_status(true, t0 + Duration::from_secs(21));
    assert!(!gate.should_listen(true, false, t0 + Duration::from_secs(22)));

    // 10-minute WebRTC cooldown
    let mut policy = TransportFallbackPolicy::new();
    assert!(!policy.is_in_cooldown("123", t0));
    policy.mark_fallback("123", t0);
    assert!(policy.is_in_cooldown("123", t0 + Duration::from_secs(300)));
    assert!(!policy.is_in_cooldown(
        "123",
        t0 + WEBRTC_FALLBACK_COOLDOWN + Duration::from_secs(1)
    ));

    // Clipboard anti-loop (including A -> B -> A round-trip)
    let mut clip = ClipboardGuard::new();
    assert!(clip.on_remote_received("abc"));
    assert!(!clip.should_send_local("abc")); // echo suppressed
    assert!(clip.should_send_local("xyz"));
    assert!(!clip.should_send_local("xyz")); // duplicate suppressed
    assert!(clip.on_remote_received("abc")); // A -> B -> A allowed again
    assert!(!clip.should_send_local("abc")); // immediate echo suppressed
}

#[tokio::test]
async fn full_e2e_capture_encode_e2ee_relay_decode_input_and_file_transfer() {
    let relay = start_relay_servers(RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: TEST_SECRET.to_vec(),
        ed25519_verifying_key: None,
        internal_secret: "int-secret".into(),
        max_queue_frames: 256,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    })
    .await
    .unwrap();

    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64;
    let dev_token = sign_hs256(
        &DeviceAuthClaims {
            device_code: "123456789".into(),
            machine_guid: "guid-e2e".into(),
            is_vip: false,
            iat: now,
            exp: now + 300,
        },
        TEST_SECRET,
    )
    .unwrap();

    let sess_token = sign_hs256(
        &RelaySessionClaims {
            sub: "1".into(),
            actor_name: "KTV".into(),
            target_device_code: "123456789".into(),
            session_id: "e2e-sess-1".into(),
            mode: "desktop".into(),
            is_vip: false,
            auto_auth_allowed: true,
            iat: now,
            exp: now + 60,
        },
        TEST_SECRET,
    )
    .unwrap();

    // Prepare sandboxed temp file for FileTransfer test
    let temp_dir = std::env::temp_dir().join("bvdkkh_e2e_fs_test");
    let _ = std::fs::remove_dir_all(&temp_dir);
    std::fs::create_dir_all(&temp_dir).unwrap();
    let sample_bytes = vec![0x5Au8; 100_000]; // > 64KB to exercise multi-chunk streaming
    std::fs::write(temp_dir.join("printer-driver.bin"), &sample_bytes).unwrap();
    let fs_root = temp_dir.clone();

    let mut host_sig = HostRelayClient::register_tcp(
        &relay.tcp_signal_addr.to_string(),
        SignalingMsg::HostRegister {
            device_code: "123456789".into(),
            device_token: dev_token,
            hostname: "KHOA-CAPCUU-01".into(),
            os: "windows".into(),
            arch: "x86_64".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec!["10.0.1.50".into()],
        },
    )
    .await
    .unwrap();

    let tcp_media_addr = relay.tcp_media_addr.to_string();
    let host_task = tokio::spawn(async move {
        let inc = host_sig.recv_frame().await.unwrap();
        let SignalingMsg::SessionIncoming {
            session_id,
            relay_token,
            ..
        } = inc.parse_json().unwrap()
        else {
            panic!("expected SessionIncoming");
        };

        let relay_conn = FrameTransport::connect_tcp(&tcp_media_addr).await.unwrap();
        let peer_info = PeerInfo {
            device_code: "123456789".into(),
            username: "bs_hoa".into(),
            hostname: "KHOA-CAPCUU-01".into(),
            platform: "windows".into(),
            version: "2.0.0".into(),
            current_display: 0,
            displays: vec![DisplayInfo {
                index: 0,
                x: 0,
                y: 0,
                width: 160,
                height: 120,
                name: "DISPLAY1".into(),
                scale: 100,
                resolutions: Vec::new(),
            }],
            windows_sessions: vec![],
            sas_enabled: true,
            is_vip: false,
            capabilities: None,
            active_codec: None,
            recommended_preset: None,
        };
        let mut stream = HostRelayClient::accept_relay_and_handshake(
            relay_conn,
            session_id,
            relay_token,
            peer_info,
            Some("Bv@Test12345"),
        )
        .await
        .unwrap();

        // Capture + H264 encode + E2EE send
        let mut cap = SyntheticCapturer::new(160, 120);
        let mut enc = OpenH264Encoder::new(1_000_000);
        let captured = cap.capture_next(16).unwrap();
        let encoded = enc
            .encode_bgra(&captured.bgra, captured.width, captured.height)
            .unwrap();
        let video_payload = encode_video_payload(
            &VideoPacketHeader {
                codec: encoded.codec,
                display_index: 0,
                is_key: encoded.is_key,
                width: encoded.width,
                height: encoded.height,
                timestamp_us: captured.timestamp_us,
            },
            &encoded.data,
        );
        stream
            .send_encrypted(Channel::Video, &video_payload)
            .await
            .unwrap();

        // Receive encrypted InputMsg
        let (ch, input_bytes) = stream.recv_decrypted().await.unwrap();
        assert_eq!(ch, Channel::Input);
        let input: InputMsg = serde_json::from_slice(&input_bytes).unwrap();
        assert!(matches!(
            input,
            InputMsg::Mouse(MouseEvent { x: 80, y: 60, .. })
        ));

        // Handle encrypted FileTransfer ReadDir + DownloadStart
        let fs = FileSystemHandler::with_root(fs_root);
        let (ch_ft1, req1) = stream.recv_decrypted().await.unwrap();
        assert_eq!(ch_ft1, Channel::FileTransfer);
        let ft1: FileControlMsg = serde_json::from_slice(&req1).unwrap();
        let resp1 = fs.handle_control(&ft1);
        stream
            .send_encrypted(Channel::FileTransfer, &serde_json::to_vec(&resp1).unwrap())
            .await
            .unwrap();

        let (ch_ft2, req2) = stream.recv_decrypted().await.unwrap();
        assert_eq!(ch_ft2, Channel::FileTransfer);
        if let FileControlMsg::DownloadStart {
            transfer_id,
            remote_path,
        } = serde_json::from_slice(&req2).unwrap()
        {
            for chunk in fs.read_file_chunks(transfer_id, &remote_path).unwrap() {
                stream
                    .send_encrypted(Channel::FileTransfer, &chunk)
                    .await
                    .unwrap();
            }
        }
        // Keep host relay stream alive until viewer finishes reading all chunks and closes
        let _ = stream.recv_decrypted().await;
    });

    // Viewer side over WS
    let (peer, mut v_stream) = ViewerRelayClient::connect_ws(
        &format!("ws://{}/ws/bvdkkh/signal", relay.ws_addr),
        &format!("ws://{}/ws/bvdkkh/relay", relay.ws_addr),
        "e2e-sess-1".into(),
        "123456789".into(),
        sess_token,
        SessionMode::Desktop,
        Some("Bv@Test12345".into()),
        false,
    )
    .await
    .unwrap();
    assert_eq!(peer.hostname, "KHOA-CAPCUU-01");

    // 1. Receive encrypted H.264 video frame & decode it
    let (ch, v_bytes) = v_stream.recv_decrypted().await.unwrap();
    assert_eq!(ch, Channel::Video);
    let (vh, h264_data) = decode_video_payload(&v_bytes).unwrap();
    assert_eq!(vh.width, 160);
    assert_eq!(vh.height, 120);
    let mut dec = OpenH264Decoder::new().unwrap();
    let decoded = dec.decode(h264_data).unwrap().expect("decoded frame");
    assert_eq!(decoded.width, 160);
    assert_eq!(decoded.height, 120);

    // 2. Send encrypted InputMsg
    let mouse = InputMsg::Mouse(MouseEvent {
        mask: 1 | (1 << 3),
        x: 80,
        y: 60,
        modifiers: vec![],
    });
    v_stream
        .send_encrypted(Channel::Input, &serde_json::to_vec(&mouse).unwrap())
        .await
        .unwrap();

    // 3. FileTransfer: list dir & download 100KB file over encrypted relay
    let read_dir = FileControlMsg::ReadDir {
        request_id: 1,
        path: "".into(),
        include_hidden: false,
    };
    v_stream
        .send_encrypted(
            Channel::FileTransfer,
            &serde_json::to_vec(&read_dir).unwrap(),
        )
        .await
        .unwrap();
    let (_, dir_bytes) = v_stream.recv_decrypted().await.unwrap();
    let FileControlMsg::DirList { entries, .. } = serde_json::from_slice(&dir_bytes).unwrap()
    else {
        panic!("expected DirList");
    };
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0].name, "printer-driver.bin");

    let dl = FileControlMsg::DownloadStart {
        transfer_id: 7,
        remote_path: "printer-driver.bin".into(),
    };
    v_stream
        .send_encrypted(Channel::FileTransfer, &serde_json::to_vec(&dl).unwrap())
        .await
        .unwrap();

    let mut reassembled = Vec::new();
    loop {
        let (ch_c, chunk_bytes) = v_stream.recv_decrypted().await.unwrap();
        assert_eq!(ch_c, Channel::FileTransfer);
        let (hdr, data) = decode_file_chunk(&chunk_bytes).unwrap();
        assert_eq!(hdr.transfer_id, 7);
        reassembled.extend_from_slice(data);
        if hdr.is_last {
            break;
        }
    }
    assert_eq!(reassembled, sample_bytes);

    host_task.await.unwrap();
    let _ = std::fs::remove_dir_all(&temp_dir);
    relay.shutdown();
}

#[tokio::test]
async fn encrypted_stream_rejects_plaintext_frames_and_auto_auth_policy() {
    use tokio::net::{TcpListener, TcpStream};
    use workspace_crypto::EphemeralKeyPair;
    use workspace_proto::{ControlMsg, FrameFlags, PeerRole};
    use workspace_transport::{
        EncryptedSessionStream, FrameTransport, HostRelayClient, TransportError,
    };

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    // 1. EncryptedSessionStream::recv_decrypted rejects FrameFlags::NONE
    let server = tokio::spawn(async move {
        let (stream, _) = listener.accept().await.unwrap();
        let mut t = FrameTransport::from_tcp_stream(stream);
        t.send_frame(workspace_proto::Frame::new(
            Channel::Control,
            FrameFlags::NONE,
            b"{}".to_vec(),
        ))
        .await
        .unwrap();
    });
    let client_tcp = TcpStream::connect(addr).await.unwrap();
    let client_t = FrameTransport::from_tcp_stream(client_tcp);
    let kp1 = EphemeralKeyPair::generate();
    let kp2 = EphemeralKeyPair::generate();
    let cipher = kp1.derive_session_cipher(kp2.public_bytes(), true).unwrap();
    let mut e2ee = EncryptedSessionStream::new(client_t, cipher);
    let err = e2ee.recv_decrypted().await.unwrap_err();
    assert!(matches!(err, TransportError::Crypto(_)));
    server.await.unwrap();

    // 2. HostRelayClient::accept_relay_and_handshake_with_policy rejects auto_auth when disallowed or VIP locked
    for (auto_allowed, vip_locked) in [(false, false), (true, true)] {
        let l2 = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let a2 = l2.local_addr().unwrap();
        let mock_relay = tokio::spawn(async move {
            let (stream, _) = l2.accept().await.unwrap();
            let mut t = FrameTransport::from_tcp_stream(stream);
            let _bind = t.recv_frame().await.unwrap();
            t.send_frame(
                workspace_proto::Frame::json(
                    Channel::Signaling,
                    &workspace_proto::SignalingMsg::RelayBound {
                        session_id: "s-auto".into(),
                        role: PeerRole::Host,
                    },
                )
                .unwrap(),
            )
            .await
            .unwrap();
            t.send_frame(
                workspace_proto::Frame::json(
                    Channel::Control,
                    &ControlMsg::AuthRequest {
                        password: None,
                        auto_auth: true,
                        ephemeral_public_key: EphemeralKeyPair::generate().public_bytes(),
                        viewer_codecs: vec![],
                        viewer_hw_codecs: vec![],
                        tech_auth_proof: None,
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
            let _res = t.recv_frame().await;
        });

        let host_tcp = TcpStream::connect(a2).await.unwrap();
        let host_t = FrameTransport::from_tcp_stream(host_tcp);
        let peer_info = PeerInfo {
            device_code: "123456789".into(),
            username: "u".into(),
            hostname: "h".into(),
            platform: "windows".into(),
            version: "2.0.0".into(),
            current_display: 0,
            displays: vec![],
            windows_sessions: vec![],
            sas_enabled: false,
            is_vip: vip_locked,
            capabilities: None,
            active_codec: None,
            recommended_preset: None,
        };
        let res = HostRelayClient::accept_relay_and_handshake_with_policy(
            host_t,
            "s-auto".into(),
            "tok".into(),
            peer_info,
            Some("secret"),
            auto_allowed,
            vip_locked,
        )
        .await;
        assert!(matches!(res, Err(TransportError::AuthFailed(_))));
        mock_relay.await.unwrap();
    }
}
