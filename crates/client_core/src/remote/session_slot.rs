//! Per-target viewer session runner, RGBA buffer, and event forwarding.

use crate::remote::audio_out::AudioPlayerHandle;
use crate::remote::file_client::{
    ActiveDownload, BridgeEvent, handle_inbound_file_frame, push_event,
};
use crate::remote::{
    DIRECT_AUTH_CLICK_ACCEPT_TIMEOUT, DIRECT_AUTH_PASSWORD_TIMEOUT, DIRECT_DIAL_TIMEOUT,
    OUTBOUND_QUEUE_CAP, PING_INTERVAL, ParsedConnect, RELAY_CONNECT_TIMEOUT, RemoteConfig,
    now_epoch_ms,
};
use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, watch};
use tokio::task::JoinHandle;
use workspace_codec::{DynamicVideoDecoder, probe_host_decoder_capabilities};
use workspace_proto::{Channel, ControlMsg, PingPayload, decode_video_payload};
use workspace_transport::{ViewerIdentityMeta, ViewerRelayClient};

pub struct SessionSlot {
    pub target: String,
    pub session_gen: u64,
    pub connected: bool,
    pub connecting: bool,
    pub peer_hostname: Option<String>,
    pub frame_seq: u64,
    pub last_rgba: Vec<u8>,
    pub last_width: u32,
    pub last_height: u32,
    pub exported_seq: u64,
    pub fps: f32,
    pub rtt_ms: Option<u32>,
    pub last_error: Option<String>,
    pub supported_codecs: Vec<String>,
    pub hw_codecs: Vec<String>,
    pub peer_codecs: Vec<String>,
    pub active_codec: Option<String>,
    pub codec_hw: bool,
    pub audio_player: AudioPlayerHandle,
    pub outbound_tx: Option<mpsc::Sender<(Channel, Vec<u8>)>>,
    pub cancel_tx: Option<watch::Sender<bool>>,
    pub session_task: Option<JoinHandle<()>>,
    pub active_downloads: Arc<Mutex<HashMap<u32, ActiveDownload>>>,
    pub cancelled_transfers: Arc<Mutex<HashSet<u32>>>,
    pub next_transfer_id: u32,
}

impl SessionSlot {
    pub fn new(target: String) -> Self {
        let (supported_codecs, hw_codecs) = probe_host_decoder_capabilities();
        Self {
            target,
            session_gen: 0,
            connected: false,
            connecting: false,
            peer_hostname: None,
            frame_seq: 0,
            last_rgba: Vec::new(),
            last_width: 0,
            last_height: 0,
            exported_seq: 0,
            fps: 0.0,
            rtt_ms: None,
            last_error: None,
            supported_codecs,
            hw_codecs,
            peer_codecs: Vec::new(),
            active_codec: None,
            codec_hw: false,
            audio_player: AudioPlayerHandle::new(),
            outbound_tx: None,
            cancel_tx: None,
            session_task: None,
            active_downloads: Arc::new(Mutex::new(HashMap::new())),
            cancelled_transfers: Arc::new(Mutex::new(HashSet::new())),
            next_transfer_id: 1,
        }
    }

    pub fn alloc_transfer_id(&mut self) -> u32 {
        let id = self.next_transfer_id;
        self.next_transfer_id = self.next_transfer_id.wrapping_add(1).max(1);
        id
    }

    pub fn reset_state(&mut self) {
        self.connected = false;
        self.connecting = false;
        self.peer_hostname = None;
        self.frame_seq = 0;
        self.last_rgba.clear();
        self.last_width = 0;
        self.last_height = 0;
        self.exported_seq = 0;
        self.fps = 0.0;
        self.rtt_ms = None;
        self.last_error = None;
        self.peer_codecs.clear();
        self.active_codec = None;
        self.codec_hw = false;
        self.outbound_tx = None;
        if let Ok(mut dl) = self.active_downloads.lock() {
            dl.clear();
        }
        if let Ok(mut c) = self.cancelled_transfers.lock() {
            c.clear();
        }
    }

    pub fn stop(&mut self) {
        self.session_gen = self.session_gen.wrapping_add(1);
        self.reset_state();
        if let Some(tx) = self.cancel_tx.take() {
            let _ = tx.send(true);
        }
        if let Some(task) = self.session_task.take() {
            task.abort();
        }
    }
}

#[derive(Debug, serde::Deserialize)]
struct SessionTokenResponse {
    #[serde(default)]
    relay_token: String,
    #[serde(default)]
    session_token: String,
    #[serde(default)]
    session_id: Option<String>,
}

async fn fetch_session_token(
    api_url: &str,
    api_auth_token: &str,
    target_device_code: &str,
    mode_str: &str,
) -> Result<(String, Option<String>), String> {
    if api_url.trim().is_empty() || api_auth_token.trim().is_empty() {
        return Err("missing relay session token (provide JWT or configure api_auth_token)".into());
    }
    let url = format!(
        "{}/api/v1/remote/session-token",
        api_url.trim_end_matches('/')
    );
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(5))
        .build()
        .map_err(|e| format!("http client init failed: {e}"))?;
    let resp = client
        .post(&url)
        .bearer_auth(api_auth_token)
        .json(&serde_json::json!({
            "target": { "kind": "device_code", "device_code": target_device_code },
            "mode": mode_str,
        }))
        .send()
        .await
        .map_err(|e| format!("session-token request failed: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("session-token HTTP {}", resp.status()));
    }
    let body: SessionTokenResponse = resp
        .json()
        .await
        .map_err(|e| format!("invalid session-token response: {e}"))?;
    let token = if !body.relay_token.is_empty() {
        body.relay_token
    } else {
        body.session_token
    };
    if token.is_empty() {
        return Err("session-token response missing relay_token".into());
    }
    Ok((token, body.session_id.filter(|s| !s.trim().is_empty())))
}

fn set_slot_failed(
    slot: &Arc<Mutex<SessionSlot>>,
    events: &Arc<Mutex<VecDeque<BridgeEvent>>>,
    expected_gen: u64,
    target: &str,
    err: String,
) {
    let mut guard = slot.lock().expect("slot mutex poisoned");
    if guard.session_gen == expected_gen {
        guard.connected = false;
        guard.connecting = false;
        guard.outbound_tx = None;
        guard.last_error = Some(err.clone());
        drop(guard);
        push_event(
            events,
            target,
            "session_closed",
            serde_json::json!({ "error": err }),
        );
    }
}

pub async fn run_viewer_session(
    slot: Arc<Mutex<SessionSlot>>,
    events: Arc<Mutex<VecDeque<BridgeEvent>>>,
    expected_gen: u64,
    cfg: RemoteConfig,
    target: String,
    params: ParsedConnect,
    mut cancel_rx: watch::Receiver<bool>,
) {
    let (viewer_codecs, viewer_hw_codecs, active_downloads, audio_player) = {
        let guard = slot.lock().expect("slot mutex poisoned");
        (
            guard.supported_codecs.clone(),
            guard.hw_codecs.clone(),
            guard.active_downloads.clone(),
            guard.audio_player.clone(),
        )
    };

    let viewer_meta = ViewerIdentityMeta::local_default(
        (!cfg.device_code.trim().is_empty()).then_some(cfg.device_code.trim()),
        params.viewer_name.as_deref(),
        Some(params.mode_str),
    );

    let (peer, stream) = if let Some(direct_addr) =
        workspace_transport::lan_direct::parse_direct_ip_target(
            &target,
            workspace_transport::lan_direct::LAN_DIRECT_PORT,
        ) {
        let addr_str = direct_addr.to_string();
        let direct_password = params.password.clone().or_else(|| {
            (!params.session_token.trim().is_empty())
                .then(|| params.session_token.trim().to_string())
        });
        let direct_auth_timeout = if direct_password.is_some() {
            DIRECT_AUTH_PASSWORD_TIMEOUT
        } else {
            DIRECT_AUTH_CLICK_ACCEPT_TIMEOUT
        };
        let connect_fut = ViewerRelayClient::connect_direct_tcp_with_identity(
            &addr_str,
            direct_password,
            false,
            viewer_codecs.clone(),
            viewer_hw_codecs.clone(),
            DIRECT_DIAL_TIMEOUT,
            direct_auth_timeout,
            viewer_meta.clone(),
        );
        let connect_res = tokio::select! {
            _ = cancel_rx.changed() => return,
            res = connect_fut => res,
        };
        match connect_res {
            Ok(pair) => pair,
            Err(e) => {
                set_slot_failed(&slot, &events, expected_gen, &target, e.to_string());
                return;
            }
        }
    } else {
        let mut session_token = params.session_token;
        let mut session_id = params.session_id;
        let mut relay_err: Option<String> = None;

        if session_token.is_empty() {
            let fetched = tokio::select! {
                _ = cancel_rx.changed() => return,
                res = fetch_session_token(
                    &cfg.api_internal_url,
                    &cfg.api_auth_token,
                    &target,
                    params.mode_str,
                ) => res,
            };
            match fetched {
                Ok((tok, maybe_sid)) => {
                    session_token = tok;
                    if let Some(sid) = maybe_sid {
                        session_id = sid;
                    }
                }
                Err(e) => relay_err = Some(e),
            }
        }

        let relay_pair = if relay_err.is_none() {
            let connect_fut = tokio::time::timeout(
                RELAY_CONNECT_TIMEOUT,
                ViewerRelayClient::connect_ws_with_identity(
                    &params.signal_ws_url,
                    &params.relay_ws_url,
                    session_id,
                    target.clone(),
                    session_token,
                    params.mode,
                    params.password.clone(),
                    true,
                    false,
                    viewer_codecs.clone(),
                    viewer_hw_codecs.clone(),
                    viewer_meta.clone(),
                ),
            );
            let connect_res = tokio::select! {
                _ = cancel_rx.changed() => return,
                res = connect_fut => res,
            };
            match connect_res {
                Ok(Ok(pair)) => Some(pair),
                Ok(Err(e)) => {
                    relay_err = Some(e.to_string());
                    None
                }
                Err(_) => {
                    relay_err = Some("connection timed out".into());
                    None
                }
            }
        } else {
            None
        };

        if let Some(pair) = relay_pair {
            pair
        } else {
            set_slot_failed(
                &slot,
                &events,
                expected_gen,
                &target,
                relay_err.unwrap_or_else(|| "server unavailable".into()),
            );
            return;
        }
    };

    let mut decoder = match DynamicVideoDecoder::new() {
        Ok(d) => d,
        Err(e) => {
            set_slot_failed(
                &slot,
                &events,
                expected_gen,
                &target,
                format!("video decoder init failed: {e}"),
            );
            return;
        }
    };

    let (mut enc_tx, mut enc_rx) = stream.into_split();
    let (outbound_tx, mut outbound_rx) = mpsc::channel::<(Channel, Vec<u8>)>(OUTBOUND_QUEUE_CAP);

    {
        let mut guard = slot.lock().expect("slot mutex poisoned");
        if guard.session_gen != expected_gen {
            return;
        }
        guard.connected = true;
        guard.connecting = false;
        guard.peer_hostname = Some(peer.hostname.clone());
        guard.peer_codecs = peer
            .capabilities
            .as_ref()
            .map(|c| c.supported_codecs.clone())
            .unwrap_or_else(|| vec!["h264".into()]);
        guard.active_codec = peer.active_codec.clone();
        guard.last_error = None;
        guard.outbound_tx = Some(outbound_tx.clone());
    }

    if let Ok(peer_val) = serde_json::to_value(&peer) {
        push_event(&events, &target, "peer_info", peer_val);
    }

    let writer_task = tokio::spawn(async move {
        while let Some((channel, payload)) = outbound_rx.recv().await {
            if enc_tx.send_encrypted(channel, &payload).await.is_err() {
                break;
            }
        }
    });

    let mut ping_interval = tokio::time::interval(PING_INTERVAL);
    let mut fps_window_start = Instant::now();
    let mut fps_frames: u32 = 0;
    let mut rgba_scratch = Vec::new();

    loop {
        tokio::select! {
            _ = cancel_rx.changed() => break,
            _ = ping_interval.tick() => {
                let ping = PingPayload {
                    timestamp_ms: now_epoch_ms(),
                    is_pong: false,
                };
                let _ = outbound_tx.try_send((Channel::Ping, ping.encode().to_vec()));
            }
            recv_res = enc_rx.recv_decrypted() => {
                let (channel, plain) = match recv_res {
                    Ok(item) => item,
                    Err(e) => {
                        let mut guard = slot.lock().expect("slot mutex poisoned");
                        if guard.session_gen == expected_gen {
                            guard.connected = false;
                            guard.connecting = false;
                            guard.outbound_tx = None;
                            if !*cancel_rx.borrow() {
                                guard.last_error = Some(e.to_string());
                            }
                        }
                        if !*cancel_rx.borrow() {
                            push_event(
                                &events,
                                &target,
                                "session_closed",
                                serde_json::json!({ "error": e.to_string() }),
                            );
                        }
                        break;
                    }
                };
                match channel {
                    Channel::Video => {
                        let Ok((header, data)) = decode_video_payload(&plain) else {
                            continue;
                        };
                        if let Ok(ack) = serde_json::to_vec(&ControlMsg::VideoAck {
                            timestamp_us: header.timestamp_us,
                        }) {
                            let _ = outbound_tx.try_send((Channel::Control, ack));
                        }
                        match decoder.decode_packet_into_rgba(
                            header.codec,
                            header.width as u32,
                            header.height as u32,
                            data,
                            &mut rgba_scratch,
                        ) {
                            Ok(Some((w, h))) => {
                                fps_frames = fps_frames.saturating_add(1);
                                let elapsed = fps_window_start.elapsed();
                                let fps_update = if elapsed >= Duration::from_millis(500) {
                                    let val = fps_frames as f32 / elapsed.as_secs_f32();
                                    fps_frames = 0;
                                    fps_window_start = Instant::now();
                                    Some(val)
                                } else {
                                    None
                                };
                                let mut guard = slot.lock().expect("slot mutex poisoned");
                                if guard.session_gen != expected_gen {
                                    break;
                                }
                                guard.active_codec =
                                    Some(decoder.active_codec().as_wire_name().to_string());
                                guard.codec_hw = decoder.is_hardware_accelerated();
                                std::mem::swap(&mut guard.last_rgba, &mut rgba_scratch);
                                guard.last_width = w as u32;
                                guard.last_height = h as u32;
                                guard.frame_seq = guard.frame_seq.wrapping_add(1);
                                if let Some(fps) = fps_update {
                                    guard.fps = fps;
                                }
                            }
                            Ok(None) => {}
                            Err(e) => {
                                let mut guard = slot.lock().expect("slot mutex poisoned");
                                if guard.session_gen == expected_gen {
                                    guard.last_error = Some(format!(
                                        "{} decode error: {e}",
                                        header.codec.as_wire_name()
                                    ));
                                }
                            }
                        }
                    }
                    Channel::Audio => audio_player.push_encoded_packet(&plain),
                    Channel::Ping => {
                        if let Ok(ping) = PingPayload::decode(&plain) {
                            if ping.is_pong {
                                let rtt = now_epoch_ms().saturating_sub(ping.timestamp_ms);
                                let mut guard = slot.lock().expect("slot mutex poisoned");
                                if guard.session_gen == expected_gen {
                                    guard.rtt_ms = Some(rtt.min(u32::MAX as u64) as u32);
                                }
                            } else {
                                let pong = PingPayload {
                                    timestamp_ms: ping.timestamp_ms,
                                    is_pong: true,
                                };
                                let _ = outbound_tx.try_send((Channel::Ping, pong.encode().to_vec()));
                            }
                        }
                    }
                    Channel::Control => {
                        if let Ok(ctrl) = serde_json::from_slice::<ControlMsg>(&plain) {
                            match ctrl {
                                ControlMsg::DisplaysUpdated { current_display, displays } => {
                                    push_event(&events, &target, "displays_updated", serde_json::json!({
                                        "current_display": current_display,
                                        "displays": displays,
                                    }));
                                }
                                ControlMsg::ClipboardSync { text, compressed } => {
                                    push_event(&events, &target, "clipboard", serde_json::json!({
                                        "text": text,
                                        "compressed": compressed,
                                    }));
                                }
                                ControlMsg::ChatMessage { sender, text, timestamp_ms } => {
                                    push_event(&events, &target, "chat", serde_json::json!({
                                        "sender": sender,
                                        "text": text,
                                        "timestamp_ms": timestamp_ms,
                                    }));
                                }
                                ControlMsg::BackNotification {
                                    block_input_state,
                                    privacy_mode_state,
                                    uac_active,
                                    foreground_elevated,
                                    details,
                                } => {
                                    push_event(&events, &target, "back_notification", serde_json::json!({
                                        "block_input_state": block_input_state,
                                        "privacy_mode_state": privacy_mode_state,
                                        "uac_active": uac_active,
                                        "foreground_elevated": foreground_elevated,
                                        "details": details,
                                    }));
                                }
                                ControlMsg::ElevationResponse { status } => {
                                    push_event(&events, &target, "elevation_response", serde_json::json!({
                                        "status": status,
                                    }));
                                }
                                ControlMsg::CodecStatus {
                                    active_codec,
                                    hardware_accelerated,
                                    auto_preset,
                                } => {
                                    if let Ok(mut guard) = slot.lock() {
                                        guard.active_codec = Some(active_codec.clone());
                                        guard.codec_hw = hardware_accelerated;
                                    }
                                    push_event(&events, &target, "codec_status", serde_json::json!({
                                        "active_codec": active_codec,
                                        "hardware_accelerated": hardware_accelerated,
                                        "auto_preset": auto_preset,
                                    }));
                                }
                                ControlMsg::WhiteboardStroke {
                                    stroke_id,
                                    color_argb,
                                    width,
                                    points,
                                    clear_all,
                                } => {
                                    push_event(&events, &target, "whiteboard_stroke", serde_json::json!({
                                        "stroke_id": stroke_id,
                                        "color_argb": color_argb,
                                        "width": width,
                                        "points": points,
                                        "clear_all": clear_all,
                                    }));
                                }
                                _ => {}
                            }
                        }
                    }
                    Channel::FileTransfer => {
                        if let Ok(mut dl) = active_downloads.lock() {
                            handle_inbound_file_frame(&target, &plain, &mut dl, &events);
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    writer_task.abort();
    let mut guard = slot.lock().expect("slot mutex poisoned");
    if guard.session_gen == expected_gen {
        guard.connected = false;
        guard.connecting = false;
        guard.outbound_tx = None;
    }
}
