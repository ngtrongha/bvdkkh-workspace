use bytes::{BufMut, Bytes, BytesMut};
use tokio_util::codec::{Decoder, Encoder};
use workspace_proto::*;

#[test]
fn frame_round_trip_and_partial_tcp_fragmentation() {
    let msg = SignalingMsg::HostRegister {
        device_code: "123456789".to_string(),
        device_token: "tok".to_string(),
        hostname: "KHOA-NOI-01".to_string(),
        os: "windows".to_string(),
        arch: "x86_64".to_string(),
        agent_version: "2.0.0".to_string(),
        is_vip: true,
        lan_ips: vec!["10.0.12.34".to_string()],
    };
    let frame = Frame::json(Channel::Signaling, &msg).unwrap();
    let encoded = frame.encode().unwrap();

    let mut codec = FrameCodec;
    let mut partial = BytesMut::from(&encoded[..5]);
    assert!(codec.decode(&mut partial).unwrap().is_none());

    partial.extend_from_slice(&encoded[5..12]);
    assert!(codec.decode(&mut partial).unwrap().is_none());

    partial.extend_from_slice(&encoded[12..]);
    let decoded = codec.decode(&mut partial).unwrap().expect("complete frame");
    assert_eq!(decoded.channel, Channel::Signaling);
    let parsed: SignalingMsg = decoded.parse_json().unwrap();
    assert_eq!(parsed, msg);
}

#[test]
fn frame_rejects_invalid_magic_version_channel_and_oversize() {
    let mut bad_magic = BytesMut::from(&b"XX\x01\x01\x00\x00\x00\x00\x00\x00"[..]);
    assert!(matches!(
        Frame::decode(&mut bad_magic),
        Err(ProtoError::InvalidMagic)
    ));

    let mut bad_ver = BytesMut::from(&b"BK\x09\x01\x00\x00\x00\x00\x00\x00"[..]);
    assert!(matches!(
        Frame::decode(&mut bad_ver),
        Err(ProtoError::UnsupportedVersion(9))
    ));

    let mut bad_chan = BytesMut::from(&b"BK\x01\x63\x00\x00\x00\x00\x00\x00"[..]);
    assert!(matches!(
        Frame::decode(&mut bad_chan),
        Err(ProtoError::UnknownChannel(99))
    ));

    let mut oversized = BytesMut::new();
    oversized.put_slice(&FRAME_MAGIC);
    oversized.put_u8(PROTOCOL_VERSION);
    oversized.put_u8(Channel::Video as u8);
    oversized.put_u8(0);
    oversized.put_u8(0);
    oversized.put_u32((MAX_PAYLOAD_LEN + 1) as u32);
    assert!(matches!(
        Frame::decode(&mut oversized),
        Err(ProtoError::PayloadTooLarge(_))
    ));
}

#[test]
fn video_audio_ping_binary_round_trip() {
    let vh = VideoPacketHeader {
        codec: VideoCodec::H264,
        display_index: 1,
        is_key: true,
        width: 1920,
        height: 1080,
        timestamp_us: 1_234_567_890,
    };
    let v_payload = encode_video_payload(&vh, &[0x00, 0x00, 0x00, 0x01, 0x67]);
    let (vh2, v_data) = decode_video_payload(&v_payload).unwrap();
    assert_eq!(vh2, vh);
    assert_eq!(v_data, &[0x00, 0x00, 0x00, 0x01, 0x67]);

    let ah = AudioPacketHeader {
        codec: AudioCodec::Opus,
        channels: 2,
        sample_rate: 48_000,
        timestamp_us: 9_876_543,
    };
    let a_payload = encode_audio_payload(&ah, &[1, 2, 3, 4]);
    let (ah2, a_data) = decode_audio_payload(&a_payload).unwrap();
    assert_eq!(ah2, ah);
    assert_eq!(a_data, &[1, 2, 3, 4]);

    let ping = PingPayload {
        timestamp_ms: 1700000000123,
        is_pong: true,
    };
    let p_bytes = ping.encode();
    assert_eq!(PingPayload::decode(&p_bytes).unwrap(), ping);
}

#[test]
fn control_input_and_file_chunk_round_trip() {
    let ctrl = ControlMsg::AuthResult {
        success: true,
        error: None,
        peer_info: Some(PeerInfo {
            device_code: "987654321".to_string(),
            username: "bs_lan".to_string(),
            hostname: "PC-XETNGHIEM".to_string(),
            platform: "windows".to_string(),
            version: "2.0.0".to_string(),
            current_display: 0,
            displays: vec![DisplayInfo {
                index: 0,
                x: 0,
                y: 0,
                width: 1366,
                height: 768,
                name: "DISPLAY1".to_string(),
                scale: 100,
                resolutions: vec![
                    DisplayResolution {
                        width: 1366,
                        height: 768,
                    },
                    DisplayResolution {
                        width: 1280,
                        height: 720,
                    },
                ],
            }],
            windows_sessions: vec![WindowsSessionInfo {
                sid: 1,
                name: "Console".to_string(),
            }],
            sas_enabled: true,
            is_vip: false,
            capabilities: None,
            active_codec: None,
            recommended_preset: None,
        }),
        ephemeral_public_key: Some([7u8; 32]),
    };
    let f = Frame::json(Channel::Control, &ctrl).unwrap();
    assert_eq!(f.parse_json::<ControlMsg>().unwrap(), ctrl);

    let input = InputMsg::Key(KeyEvent {
        down: true,
        press: false,
        control_key: Some(RemoteControlKey::F8),
        chr: None,
        unicode: None,
        modifiers: vec![RemoteControlKey::Control, RemoteControlKey::Alt],
    });
    let mut buf = BytesMut::new();
    let mut codec = FrameCodec;
    codec
        .encode(Frame::json(Channel::Input, &input).unwrap(), &mut buf)
        .unwrap();
    let decoded = codec.decode(&mut buf).unwrap().unwrap();
    assert_eq!(decoded.parse_json::<InputMsg>().unwrap(), input);

    let ch = FileChunkHeader {
        transfer_id: 42,
        offset: 131_072,
        is_last: true,
    };
    let chunk = encode_file_chunk(&ch, &[0xAB; 512]).unwrap();
    let (ch2, data) = decode_file_chunk(&chunk).unwrap();
    assert_eq!(ch2, ch);
    assert_eq!(data.len(), 512);

    let too_big = vec![0u8; MAX_FILE_CHUNK_BYTES + 1];
    assert!(matches!(
        encode_file_chunk(&ch, &too_big),
        Err(ProtoError::PayloadTooLarge(_))
    ));
    let _ = Bytes::new();
}

#[test]
fn display_info_resolutions_compat_and_displays_updated_round_trip() {
    let legacy_json =
        r#"{"index":0,"x":0,"y":0,"width":1366,"height":768,"name":"DISPLAY1","scale":100}"#;
    let legacy: DisplayInfo = serde_json::from_str(legacy_json).unwrap();
    assert!(legacy.resolutions.is_empty());

    let msg = ControlMsg::DisplaysUpdated {
        current_display: 0,
        displays: vec![DisplayInfo {
            index: 0,
            x: 0,
            y: 0,
            width: 1280,
            height: 720,
            name: "DISPLAY1".into(),
            scale: 100,
            resolutions: vec![
                DisplayResolution {
                    width: 1366,
                    height: 768,
                },
                DisplayResolution {
                    width: 1280,
                    height: 720,
                },
            ],
        }],
    };
    let f = Frame::json(Channel::Control, &msg).unwrap();
    assert_eq!(f.parse_json::<ControlMsg>().unwrap(), msg);

    let req = ControlMsg::ChangeResolution {
        width: 1280,
        height: 720,
        display_index: Some(0),
    };
    let rf = Frame::json(Channel::Control, &req).unwrap();
    assert_eq!(rf.parse_json::<ControlMsg>().unwrap(), req);
}
