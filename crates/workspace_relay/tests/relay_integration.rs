use futures_util::{SinkExt, StreamExt};
use tokio::net::TcpStream;
use tokio_tungstenite::{connect_async, tungstenite::Message};
use tokio_util::codec::Framed;
use workspace_crypto::{DeviceAuthClaims, RelaySessionClaims, sign_hs256};
use workspace_proto::{
    Channel, Frame, FrameCodec, FrameFlags, InputMsg, MouseEvent, PeerRole, SessionMode,
    SignalingMsg, VideoCodec, VideoPacketHeader, encode_video_payload,
};
use workspace_relay::{ConfigError, RelayConfig, RelayServerHandle, start_relay_servers};

const SIGNING_SECRET: &[u8] = b"bvdkkh-integration-signing-secret-32-bytes!";
const INTERNAL_SECRET: &str = "bvdkkh-internal-admin-secret";

fn test_config() -> RelayConfig {
    RelayConfig {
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
    }
}

fn now_unix() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

fn make_device_token(device_code: &str, is_vip: bool, exp_offset: i64) -> String {
    let now = now_unix();
    sign_hs256(
        &DeviceAuthClaims {
            device_code: device_code.to_string(),
            machine_guid: "guid-123".to_string(),
            is_vip,
            iat: now,
            exp: now + exp_offset,
        },
        SIGNING_SECRET,
    )
    .unwrap()
}

fn make_session_token(
    session_id: &str,
    target_device_code: &str,
    is_vip: bool,
    exp_offset: i64,
) -> String {
    let now = now_unix();
    sign_hs256(
        &RelaySessionClaims {
            sub: "7".to_string(),
            actor_name: "KTV Ha".to_string(),
            target_device_code: target_device_code.to_string(),
            session_id: session_id.to_string(),
            mode: "desktop".to_string(),
            is_vip,
            auto_auth_allowed: !is_vip,
            iat: now,
            exp: now + exp_offset,
        },
        SIGNING_SECRET,
    )
    .unwrap()
}

async fn boot() -> RelayServerHandle {
    start_relay_servers(test_config()).await.unwrap()
}

#[test]
fn config_rejects_weak_secrets() {
    let mut cfg = test_config();
    cfg.signing_secret = b"too-short".to_vec();
    assert!(matches!(
        cfg.validate(),
        Err(ConfigError::WeakSigningSecret)
    ));

    let mut cfg2 = test_config();
    cfg2.internal_secret = "   ".to_string();
    assert!(matches!(
        cfg2.validate(),
        Err(ConfigError::EmptyInternalSecret)
    ));
}

#[tokio::test]
async fn host_registration_and_internal_online_api() {
    let srv = boot().await;

    // Bad token gets rejected with Error frame
    let (mut bad_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let bad_reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "100000001".into(),
            device_token: "bad.token.sig".into(),
            hostname: "PC-1".into(),
            os: "windows".into(),
            arch: "x86_64".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec![],
        },
    )
    .unwrap();
    bad_ws
        .send(Message::Binary(bad_reg.encode().unwrap()))
        .await
        .unwrap();
    if let Some(Ok(Message::Binary(raw))) = bad_ws.next().await {
        let mut buf = bytes::BytesMut::from(raw.as_ref());
        let f = Frame::decode(&mut buf).unwrap().unwrap();
        let msg: SignalingMsg = f.parse_json().unwrap();
        assert!(matches!(msg, SignalingMsg::Error { code, .. } if code == "unauthorized"));
    } else {
        panic!("expected Error frame for invalid device token");
    }

    // Valid host registration
    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "100000001".into(),
            device_token: make_device_token("100000001", true, 300),
            hostname: "KHOA-NOI-01".into(),
            os: "windows".into(),
            arch: "x86_64".into(),
            agent_version: "2.0.0".into(),
            is_vip: true,
            lan_ips: vec!["10.0.10.25".into()],
        },
    )
    .unwrap();
    host_ws
        .send(Message::Binary(reg.encode().unwrap()))
        .await
        .unwrap();
    let ack_raw = match host_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary ack"),
    };
    let mut ack_buf = bytes::BytesMut::from(ack_raw.as_ref());
    let ack: SignalingMsg = Frame::decode(&mut ack_buf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(
        matches!(ack, SignalingMsg::HostRegistered { device_code, .. } if device_code == "100000001")
    );

    // Internal API unauthorized check + online check
    let http = reqwest::Client::new();
    let unauth = http
        .get(format!(
            "http://{}/internal/online?ids=100000001",
            srv.internal_addr
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(unauth.status(), 401);

    let online_resp: serde_json::Value = http
        .get(format!(
            "http://{}/internal/online?ids=100000001,999999999",
            srv.internal_addr
        ))
        .header("x-internal-secret", INTERNAL_SECRET)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(online_resp["devices"]["100000001"]["online"], true);
    assert_eq!(online_resp["devices"]["100000001"]["is_vip"], true);
    assert_eq!(online_resp["devices"]["999999999"]["online"], false);

    srv.shutdown();
}

#[tokio::test]
async fn viewer_jwt_enforcement_signaling_and_cross_transport_relay() {
    let srv = boot().await;

    // 1. Register Host via WS
    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "200000002".into(),
            device_token: make_device_token("200000002", false, 300),
            hostname: "PC-XETNGHIEM".into(),
            os: "windows".into(),
            arch: "x86".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec!["10.0.20.5".into()],
        },
    )
    .unwrap();
    host_ws
        .send(Message::Binary(reg.encode().unwrap()))
        .await
        .unwrap();
    let _ = host_ws.next().await;

    // 2. Connect Viewer via WS
    let (mut viewer_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr))
        .await
        .unwrap();

    // 2a. Expired session_token must be rejected with unauthorized
    let expired_open = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-exp".into(),
            target_device_code: "200000002".into(),
            session_token: make_session_token("s-exp", "200000002", false, -10),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(expired_open.encode().unwrap()))
        .await
        .unwrap();
    let exp_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut ebuf = bytes::BytesMut::from(exp_raw.as_ref());
    let exp_rej: SignalingMsg = Frame::decode(&mut ebuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(exp_rej, SignalingMsg::SessionReject { code, .. } if code == "unauthorized"));

    // 2b. Offline target device must return host_offline
    let offline_open = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-off".into(),
            target_device_code: "888888888".into(),
            session_token: make_session_token("s-off", "888888888", false, 60),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(offline_open.encode().unwrap()))
        .await
        .unwrap();
    let off_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut obuf = bytes::BytesMut::from(off_raw.as_ref());
    let off_rej: SignalingMsg = Frame::decode(&mut obuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(off_rej, SignalingMsg::SessionReject { code, .. } if code == "host_offline"));

    // 2c. VIP/target mismatch must be rejected
    let mismatch = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-bad".into(),
            target_device_code: "200000002".into(),
            session_token: make_session_token("s-bad", "999999999", true, 60),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(mismatch.encode().unwrap()))
        .await
        .unwrap();
    let rej_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut buf = bytes::BytesMut::from(rej_raw.as_ref());
    let rej: SignalingMsg = Frame::decode(&mut buf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(rej, SignalingMsg::SessionReject { code, .. } if code == "forbidden_target"));

    // 2b. Valid SessionOpen
    let open = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-ok".into(),
            target_device_code: "200000002".into(),
            session_token: make_session_token("s-ok", "200000002", false, 60),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(open.encode().unwrap()))
        .await
        .unwrap();

    let ready_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected SessionReady"),
    };
    let mut rbuf = bytes::BytesMut::from(ready_raw.as_ref());
    let relay_token = match Frame::decode(&mut rbuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap()
    {
        SignalingMsg::SessionReady { relay_token, .. } => relay_token,
        other => panic!("unexpected msg: {other:?}"),
    };

    let inc_raw = match host_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected SessionIncoming"),
    };
    let mut ibuf = bytes::BytesMut::from(inc_raw.as_ref());
    let host_relay_token = match Frame::decode(&mut ibuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap()
    {
        SignalingMsg::SessionIncoming {
            session_id,
            relay_token,
            ..
        } if session_id == "s-ok" => relay_token,
        other => panic!("unexpected host msg: {other:?}"),
    };

    // 2c. WebRTC Offer -> Answer bridging
    let offer = Frame::json(
        Channel::Signaling,
        &SignalingMsg::WebRtcOffer {
            session_id: "s-ok".into(),
            sdp: "v=0-offer".into(),
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(offer.encode().unwrap()))
        .await
        .unwrap();
    let host_offer_raw = match host_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected forwarded offer"),
    };
    let mut hobuf = bytes::BytesMut::from(host_offer_raw.as_ref());
    assert!(matches!(
        Frame::decode(&mut hobuf).unwrap().unwrap().parse_json().unwrap(),
        SignalingMsg::WebRtcOffer { sdp, .. } if sdp == "v=0-offer"
    ));

    // 3. Cross-transport Binary Relay: WS Viewer <-> TCP Host
    let (mut viewer_relay_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr))
        .await
        .unwrap();
    let v_bind = Frame::json(
        Channel::Signaling,
        &SignalingMsg::RelayBind {
            session_id: "s-ok".into(),
            relay_token: relay_token.clone(),
            role: PeerRole::Viewer,
        },
    )
    .unwrap();
    viewer_relay_ws
        .send(Message::Binary(v_bind.encode().unwrap()))
        .await
        .unwrap();

    let tcp_stream = TcpStream::connect(srv.tcp_media_addr).await.unwrap();
    let mut host_relay_tcp = Framed::new(tcp_stream, FrameCodec);
    let h_bind = Frame::json(
        Channel::Signaling,
        &SignalingMsg::RelayBind {
            session_id: "s-ok".into(),
            relay_token: host_relay_token,
            role: PeerRole::Host,
        },
    )
    .unwrap();
    host_relay_tcp.send(h_bind).await.unwrap();

    // Both receive RelayBound
    let _ = viewer_relay_ws.next().await.unwrap().unwrap();
    let bound = host_relay_tcp.next().await.unwrap().unwrap();
    assert!(matches!(
        bound.parse_json::<SignalingMsg>().unwrap(),
        SignalingMsg::RelayBound {
            role: PeerRole::Host,
            ..
        }
    ));

    // Stream 1000 video frames from TCP Host -> WS Viewer
    for i in 0..1000u64 {
        let payload = encode_video_payload(
            &VideoPacketHeader {
                codec: VideoCodec::H264,
                display_index: 0,
                is_key: i == 0,
                width: 1920,
                height: 1080,
                timestamp_us: i,
            },
            &[0x00, 0x00, 0x01, (i & 0xFF) as u8],
        );
        host_relay_tcp
            .send(Frame::new(Channel::Video, FrameFlags::NONE, payload))
            .await
            .unwrap();
    }

    for i in 0..1000u64 {
        let raw = match viewer_relay_ws.next().await.unwrap().unwrap() {
            Message::Binary(b) => b,
            _ => panic!("expected video binary"),
        };
        let mut fbuf = bytes::BytesMut::from(raw.as_ref());
        let frame = Frame::decode(&mut fbuf).unwrap().unwrap();
        assert_eq!(frame.channel, Channel::Video);
        let (vh, data) = workspace_proto::decode_video_payload(&frame.payload).unwrap();
        assert_eq!(vh.timestamp_us, i);
        assert_eq!(data, &[0x00, 0x00, 0x01, (i & 0xFF) as u8]);
    }

    // Stream 100 Input frames in reverse direction: WS Viewer -> TCP Host
    for i in 0..100i32 {
        let input = InputMsg::Mouse(MouseEvent {
            mask: 0,
            x: i * 10,
            y: i * 5,
            modifiers: vec![],
        });
        let f = Frame::json(Channel::Input, &input).unwrap();
        viewer_relay_ws
            .send(Message::Binary(f.encode().unwrap()))
            .await
            .unwrap();
    }
    for i in 0..100i32 {
        let frame = host_relay_tcp.next().await.unwrap().unwrap();
        assert_eq!(frame.channel, Channel::Input);
        let parsed: InputMsg = frame.parse_json().unwrap();
        assert_eq!(
            parsed,
            InputMsg::Mouse(MouseEvent {
                mask: 0,
                x: i * 10,
                y: i * 5,
                modifiers: vec![],
            })
        );
    }

    // 4. Internal stats & disconnect API terminate active session
    let http = reqwest::Client::new();
    let stats: serde_json::Value = http
        .get(format!("http://{}/internal/stats", srv.internal_addr))
        .header("x-internal-secret", INTERNAL_SECRET)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert!(stats["online_hosts"].as_u64().unwrap() >= 1);

    let disc: serde_json::Value = http
        .post(format!("http://{}/internal/disconnect", srv.internal_addr))
        .header("x-internal-secret", INTERNAL_SECRET)
        .json(&serde_json::json!({ "device_code": "200000002" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(disc["disconnected"], 1);

    srv.shutdown();
}

#[tokio::test]
async fn relay_blocks_cross_session_hijack_replay_and_token_reuse() {
    let srv = boot().await;

    // Register victim host 300000001
    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "300000001".into(),
            device_token: make_device_token("300000001", false, 300),
            hostname: "PC-VICTIM".into(),
            os: "windows".into(),
            arch: "x86_64".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec![],
        },
    )
    .unwrap();
    host_ws
        .send(Message::Binary(reg.encode().unwrap()))
        .await
        .unwrap();
    let _ = host_ws.next().await.unwrap().unwrap();

    // Viewer opens session "s-sec-1"
    let (mut viewer_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr))
        .await
        .unwrap();
    let open = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-sec-1".into(),
            target_device_code: "300000001".into(),
            session_token: make_session_token("s-sec-1", "300000001", false, 120),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(open.encode().unwrap()))
        .await
        .unwrap();
    let ready_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected SessionReady"),
    };
    let mut rbuf = bytes::BytesMut::from(ready_raw.as_ref());
    let viewer_tok = match Frame::decode(&mut rbuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap()
    {
        SignalingMsg::SessionReady { relay_token, .. } => relay_token,
        other => panic!("expected SessionReady, got {other:?}"),
    };
    let inc_raw = match host_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected SessionIncoming"),
    };
    let mut ibuf = bytes::BytesMut::from(inc_raw.as_ref());
    let host_tok = match Frame::decode(&mut ibuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap()
    {
        SignalingMsg::SessionIncoming { relay_token, .. } => relay_token,
        other => panic!("expected SessionIncoming, got {other:?}"),
    };
    assert_ne!(viewer_tok, host_tok);

    // 1. Replay of same session_id is rejected
    let replay_open = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionOpen {
            session_id: "s-sec-1".into(),
            target_device_code: "300000001".into(),
            session_token: make_session_token("s-sec-1", "300000001", false, 120),
            mode: SessionMode::Desktop,
        },
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(replay_open.encode().unwrap()))
        .await
        .unwrap();
    let rej_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected SessionReject"),
    };
    let mut rjbuf = bytes::BytesMut::from(rej_raw.as_ref());
    assert!(matches!(
        Frame::decode(&mut rjbuf).unwrap().unwrap().parse_json().unwrap(),
        SignalingMsg::SessionReject { code, .. } if code == "replayed_session"
    ));

    // 2. Attacker viewer cannot close "s-sec-1"
    let (mut attacker_viewer, _) = connect_async(format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr))
        .await
        .unwrap();
    let close_msg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::SessionClose {
            session_id: "s-sec-1".into(),
            reason: "hijack".into(),
        },
    )
    .unwrap();
    attacker_viewer
        .send(Message::Binary(close_msg.encode().unwrap()))
        .await
        .unwrap();
    assert!(
        tokio::time::timeout(std::time::Duration::from_millis(120), host_ws.next())
            .await
            .is_err(),
        "attacker viewer SessionClose must not reach host"
    );

    // 3. Unauthenticated host cannot close "s-sec-1"
    let (mut attacker_host, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    attacker_host
        .send(Message::Binary(close_msg.encode().unwrap()))
        .await
        .unwrap();
    assert!(
        tokio::time::timeout(std::time::Duration::from_millis(120), viewer_ws.next())
            .await
            .is_err(),
        "unauthenticated host SessionClose must not reach viewer"
    );

    // 4. Host cannot bind with viewer's relay_token
    let tcp_bad = TcpStream::connect(srv.tcp_media_addr).await.unwrap();
    let mut bad_host_relay = Framed::new(tcp_bad, FrameCodec);
    bad_host_relay
        .send(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id: "s-sec-1".into(),
                    relay_token: viewer_tok.clone(),
                    role: PeerRole::Host,
                },
            )
            .unwrap(),
        )
        .await
        .unwrap();
    let bad_resp = bad_host_relay.next().await.unwrap().unwrap();
    assert!(matches!(
        bad_resp.parse_json().unwrap(),
        SignalingMsg::Error { code, .. } if code == "relay_bind_failed"
    ));

    // 5. Valid Host + Viewer bind succeeds, then 3rd bind after Bound fails
    let tcp_ok = TcpStream::connect(srv.tcp_media_addr).await.unwrap();
    let mut ok_host_relay = Framed::new(tcp_ok, FrameCodec);
    ok_host_relay
        .send(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id: "s-sec-1".into(),
                    relay_token: host_tok.clone(),
                    role: PeerRole::Host,
                },
            )
            .unwrap(),
        )
        .await
        .unwrap();
    let (mut ok_viewer_relay, _) = connect_async(format!("ws://{}/ws/bvdkkh/relay", srv.ws_addr))
        .await
        .unwrap();
    ok_viewer_relay
        .send(Message::Binary(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id: "s-sec-1".into(),
                    relay_token: viewer_tok.clone(),
                    role: PeerRole::Viewer,
                },
            )
            .unwrap()
            .encode()
            .unwrap(),
        ))
        .await
        .unwrap();
    let _ = ok_host_relay.next().await.unwrap().unwrap();
    let _ = ok_viewer_relay.next().await.unwrap().unwrap();

    let tcp_third = TcpStream::connect(srv.tcp_media_addr).await.unwrap();
    let mut third_relay = Framed::new(tcp_third, FrameCodec);
    third_relay
        .send(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id: "s-sec-1".into(),
                    relay_token: host_tok,
                    role: PeerRole::Host,
                },
            )
            .unwrap(),
        )
        .await
        .unwrap();
    let third_resp = third_relay.next().await.unwrap().unwrap();
    assert!(matches!(
        third_resp.parse_json().unwrap(),
        SignalingMsg::Error { code, .. } if code == "relay_bind_failed"
    ));

    srv.shutdown();
}

#[tokio::test]
async fn ed25519_relay_accepts_signed_tokens_and_rejects_hs256_confusion() {
    use ed25519_dalek::SigningKey;
    use workspace_crypto::sign_ed25519;

    let signing_key = SigningKey::from_bytes(&[21u8; 32]);
    let other_key = SigningKey::from_bytes(&[22u8; 32]);

    let cfg = RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: Vec::new(),
        ed25519_verifying_key: Some(signing_key.verifying_key().to_bytes()),
        internal_secret: INTERNAL_SECRET.to_string(),
        max_queue_frames: 256,
        session_idle_secs: 30,
        host_timeout_secs: 60,
    };
    let srv = start_relay_servers(cfg).await.unwrap();
    let now = now_unix();

    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();

    // 1. HS256 token MUST be rejected when relay is configured for Ed25519.
    let hs_dev = sign_hs256(
        &DeviceAuthClaims {
            device_code: "300000001".into(),
            machine_guid: "guid-300".into(),
            is_vip: false,
            iat: now,
            exp: now + 300,
        },
        SIGNING_SECRET,
    )
    .unwrap();
    let bad_reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "300000001".into(),
            device_token: hs_dev,
            hostname: "PC-ED".into(),
            os: "windows".into(),
            arch: "x64".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec!["10.0.30.1".into()],
        },
    )
    .unwrap();
    host_ws
        .send(Message::Binary(bad_reg.encode().unwrap()))
        .await
        .unwrap();
    let err_raw = match host_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut err_buf = bytes::BytesMut::from(err_raw.as_ref());
    let err_msg: SignalingMsg = Frame::decode(&mut err_buf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(err_msg, SignalingMsg::Error { code, .. } if code == "unauthorized"));

    // 2. Valid Ed25519 host registration succeeds.
    let (mut host_ws2, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let ed_dev = sign_ed25519(
        &DeviceAuthClaims {
            device_code: "300000001".into(),
            machine_guid: "guid-300".into(),
            is_vip: false,
            iat: now,
            exp: now + 300,
        },
        &signing_key,
    )
    .unwrap();
    let ok_reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "300000001".into(),
            device_token: ed_dev,
            hostname: "PC-ED".into(),
            os: "windows".into(),
            arch: "x64".into(),
            agent_version: "2.0.0".into(),
            is_vip: false,
            lan_ips: vec!["10.0.30.1".into()],
        },
    )
    .unwrap();
    host_ws2
        .send(Message::Binary(ok_reg.encode().unwrap()))
        .await
        .unwrap();
    let ack_raw = match host_ws2.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut ack_buf = bytes::BytesMut::from(ack_raw.as_ref());
    let ack_msg: SignalingMsg = Frame::decode(&mut ack_buf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(
        matches!(ack_msg, SignalingMsg::HostRegistered { device_code, .. } if device_code == "300000001")
    );

    // 3. Wrong-key Ed25519 session token rejected; valid Ed25519 session token accepted.
    let (mut viewer_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/signal", srv.ws_addr))
        .await
        .unwrap();
    let wrong_tok = sign_ed25519(
        &RelaySessionClaims {
            sub: "u-1".into(),
            actor_name: "KTV".into(),
            target_device_code: "300000001".into(),
            session_id: "s-ed-wrong".into(),
            mode: "desktop".into(),
            is_vip: false,
            auto_auth_allowed: true,
            iat: now,
            exp: now + 60,
        },
        &other_key,
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::SessionOpen {
                    session_id: "s-ed-wrong".into(),
                    target_device_code: "300000001".into(),
                    session_token: wrong_tok,
                    mode: SessionMode::Desktop,
                },
            )
            .unwrap()
            .encode()
            .unwrap(),
        ))
        .await
        .unwrap();
    let rej_raw = match viewer_ws.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut rbuf = bytes::BytesMut::from(rej_raw.as_ref());
    let rej_msg: SignalingMsg = Frame::decode(&mut rbuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(matches!(rej_msg, SignalingMsg::SessionReject { code, .. } if code == "unauthorized"));

    let ok_tok = sign_ed25519(
        &RelaySessionClaims {
            sub: "u-1".into(),
            actor_name: "KTV".into(),
            target_device_code: "300000001".into(),
            session_id: "s-ed-ok".into(),
            mode: "desktop".into(),
            is_vip: false,
            auto_auth_allowed: true,
            iat: now,
            exp: now + 60,
        },
        &signing_key,
    )
    .unwrap();
    viewer_ws
        .send(Message::Binary(
            Frame::json(
                Channel::Signaling,
                &SignalingMsg::SessionOpen {
                    session_id: "s-ed-ok".into(),
                    target_device_code: "300000001".into(),
                    session_token: ok_tok,
                    mode: SessionMode::Desktop,
                },
            )
            .unwrap()
            .encode()
            .unwrap(),
        ))
        .await
        .unwrap();
    let inc_raw = match host_ws2.next().await.unwrap().unwrap() {
        Message::Binary(b) => b,
        _ => panic!("expected binary"),
    };
    let mut ibuf = bytes::BytesMut::from(inc_raw.as_ref());
    let inc_msg: SignalingMsg = Frame::decode(&mut ibuf)
        .unwrap()
        .unwrap()
        .parse_json()
        .unwrap();
    assert!(
        matches!(inc_msg, SignalingMsg::SessionIncoming { session_id, auto_auth_allowed: true, .. } if session_id == "s-ed-ok")
    );

    srv.shutdown();
}

#[tokio::test]
async fn idle_host_signaling_socket_disconnects_and_unregisters() {
    let cfg = RelayConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_signal_addr: "127.0.0.1:0".parse().unwrap(),
        tcp_media_addr: "127.0.0.1:0".parse().unwrap(),
        internal_addr: "127.0.0.1:0".parse().unwrap(),
        signing_secret: SIGNING_SECRET.to_vec(),
        ed25519_verifying_key: None,
        internal_secret: INTERNAL_SECRET.to_string(),
        max_queue_frames: 64,
        session_idle_secs: 5,
        host_timeout_secs: 1,
    };
    let srv = start_relay_servers(cfg).await.unwrap();
    let now = now_unix();
    let dev_tok = sign_hs256(
        &DeviceAuthClaims {
            device_code: "900000001".into(),
            machine_guid: "guid-idle".into(),
            is_vip: false,
            iat: now,
            exp: now + 60,
        },
        SIGNING_SECRET,
    )
    .unwrap();

    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();
    let reg = Frame::json(
        Channel::Signaling,
        &SignalingMsg::HostRegister {
            device_code: "900000001".into(),
            device_token: dev_tok,
            hostname: "PC-IDLE".into(),
            os: "windows".into(),
            arch: "x64".into(),
            agent_version: "1.0.0".into(),
            is_vip: false,
            lan_ips: vec!["10.0.99.1".into()],
        },
    )
    .unwrap();
    host_ws
        .send(Message::Binary(reg.encode().unwrap()))
        .await
        .unwrap();
    let ack_msg = host_ws.next().await.unwrap().unwrap();
    assert!(matches!(ack_msg, Message::Binary(_)));
    assert_eq!(srv.state.stats().0, 1);

    // Without sending heartbeats, server must close and unregister after ~host_timeout_secs.
    let closed = tokio::time::timeout(std::time::Duration::from_secs(3), host_ws.next()).await;
    assert!(
        matches!(closed, Ok(None) | Ok(Some(Ok(Message::Close(_)))) | Ok(Some(Err(_)))),
        "expected idle host WS to close, got: {closed:?}"
    );
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    assert_eq!(srv.state.stats().0, 0);

    srv.shutdown();
}

#[tokio::test]
async fn signaling_ws_rejects_oversized_frame() {
    let srv = start_relay_servers(test_config()).await.unwrap();
    let (mut host_ws, _) = connect_async(format!("ws://{}/ws/bvdkkh/host", srv.ws_addr))
        .await
        .unwrap();

    // Exceeds MAX_SIGNALING_WS_MESSAGE_BYTES (256 KiB).
    let oversized = vec![0u8; 300 * 1024];
    let _ = host_ws.send(Message::Binary(oversized.into())).await;
    let resp = tokio::time::timeout(std::time::Duration::from_secs(3), host_ws.next()).await;
    assert!(
        matches!(resp, Ok(None) | Ok(Some(Err(_))) | Ok(Some(Ok(Message::Close(_))))),
        "expected oversized signaling WS frame to be rejected, got: {resp:?}"
    );

    srv.shutdown();
}
