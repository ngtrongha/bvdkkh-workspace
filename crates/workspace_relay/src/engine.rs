use crate::state::RelayState;
use futures_util::{Sink, SinkExt, Stream, StreamExt};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::timeout;
use uuid::Uuid;
use workspace_proto::{Channel, Frame, PeerRole, SignalingMsg};

pub async fn run_host_signaling_loop<S, E>(state: Arc<RelayState>, mut stream: S)
where
    S: Stream<Item = Result<Frame, E>> + Sink<Frame> + Unpin + Send + 'static,
    E: std::fmt::Display,
{
    let mut registered: Option<(String, Uuid)> = None;
    let (tx, mut rx) = mpsc::channel::<Frame>(state.config.max_queue_frames);
    let idle_dur = Duration::from_secs(state.config.host_timeout_secs.max(1));
    let idle_sleep = tokio::time::sleep(idle_dur);
    tokio::pin!(idle_sleep);

    loop {
        tokio::select! {
            _ = &mut idle_sleep => {
                if let Some((ref dev, _)) = registered {
                    tracing::debug!(device_code = %dev, "host signaling idle timeout; closing zombie socket");
                }
                break;
            }
            Some(outbound) = rx.recv() => {
                if stream.send(outbound).await.is_err() {
                    break;
                }
            }
            incoming = stream.next() => {
                let Some(Ok(frame)) = incoming else { break; };
                idle_sleep.as_mut().reset(tokio::time::Instant::now() + idle_dur);
                if frame.channel != Channel::Signaling {
                    continue;
                }
                let Ok(msg) = frame.parse_json::<SignalingMsg>() else {
                    let _ = send_err_direct(&mut stream, "bad_signaling", "invalid signaling payload").await;
                    break;
                };
                match msg {
                    SignalingMsg::HostRegister {
                        device_code,
                        device_token,
                        hostname,
                        os,
                        arch,
                        agent_version,
                        is_vip,
                        lan_ips,
                    } => {
                        match state.verify_device_token(&device_token) {
                            Ok(claims) if claims.device_code == device_code => {
                                let conn_id = state.register_host(
                                    device_code.clone(),
                                    tx.clone(),
                                    hostname,
                                    os,
                                    arch,
                                    agent_version,
                                    is_vip || claims.is_vip,
                                    lan_ips,
                                );
                                registered = Some((device_code.clone(), conn_id));
                                let ack = SignalingMsg::HostRegistered {
                                    device_code,
                                    server_time_unix: crate::state::now_unix_secs(),
                                };
                                if let Ok(f) = Frame::json(Channel::Signaling, &ack) {
                                    let _ = tx.send(f).await;
                                }
                            }
                            _ => {
                                let _ = send_err_direct(&mut stream, "unauthorized", "invalid device token").await;
                                break;
                            }
                        }
                    }
                    SignalingMsg::HostHeartbeat { device_code, lan_ips } => {
                        if let Some((ref reg_code, conn_id)) = registered
                            && reg_code == &device_code {
                                state.update_host_heartbeat(reg_code, conn_id, lan_ips).await;
                            }
                    }
                    SignalingMsg::WebRtcAnswer { ref session_id, .. }
                    | SignalingMsg::WebRtcIceCandidate { ref session_id, .. }
                    | SignalingMsg::SessionReject { ref session_id, .. }
                    | SignalingMsg::SessionClose { ref session_id, .. } => {
                        if let Some((ref reg_code, _)) = registered
                            && state.session_belongs_to_host(session_id, reg_code) {
                                state.forward_to_viewer(session_id, &msg);
                            }
                    }
                    _ => {}
                }
            }
        }
    }

    if let Some((device_code, conn_id)) = registered {
        state.unregister_host_if_same(&device_code, conn_id);
    }
    let _ = stream.close().await;
}

pub async fn run_viewer_signaling_loop<S, E>(state: Arc<RelayState>, mut stream: S)
where
    S: Stream<Item = Result<Frame, E>> + Sink<Frame> + Unpin + Send + 'static,
    E: std::fmt::Display,
{
    let (tx, mut rx) = mpsc::channel::<Frame>(state.config.max_queue_frames);
    let mut active_sessions: Vec<String> = Vec::new();

    loop {
        tokio::select! {
            Some(outbound) = rx.recv() => {
                if stream.send(outbound).await.is_err() {
                    break;
                }
            }
            incoming = stream.next() => {
                let Some(Ok(frame)) = incoming else { break; };
                if frame.channel != Channel::Signaling {
                    continue;
                }
                let Ok(msg) = frame.parse_json::<SignalingMsg>() else {
                    let _ = send_err_direct(&mut stream, "bad_signaling", "invalid signaling payload").await;
                    break;
                };
                match msg {
                    SignalingMsg::SessionOpen {
                        session_id,
                        target_device_code,
                        session_token,
                        mode,
                    } => {
                        match state.verify_session_token(&session_token) {
                            Ok(claims) => {
                                match state
                                    .open_session(
                                        &claims,
                                        session_id.clone(),
                                        target_device_code,
                                        mode,
                                        tx.clone(),
                                    )
                                    .await
                                {
                                    Ok(ready) => {
                                        active_sessions.push(session_id);
                                        if let Ok(f) = Frame::json(Channel::Signaling, &ready) {
                                            let _ = tx.send(f).await;
                                        }
                                    }
                                    Err(reject) => {
                                        if let Ok(f) = Frame::json(Channel::Signaling, reject.as_ref()) {
                                            let _ = tx.send(f).await;
                                        }
                                    }
                                }
                            }
                            Err(reason) => {
                                let reject = SignalingMsg::SessionReject {
                                    session_id,
                                    code: "unauthorized".to_string(),
                                    message: reason,
                                };
                                if let Ok(f) = Frame::json(Channel::Signaling, &reject) {
                                    let _ = tx.send(f).await;
                                }
                            }
                        }
                    }
                    SignalingMsg::WebRtcOffer { ref session_id, .. }
                    | SignalingMsg::WebRtcIceCandidate { ref session_id, .. } => {
                        if active_sessions.iter().any(|s| s == session_id) {
                            state.forward_to_host(session_id, &msg);
                        }
                    }
                    SignalingMsg::SessionClose { ref session_id, .. }
                        if active_sessions.iter().any(|s| s == session_id) =>
                    {
                        state.forward_to_host(session_id, &msg);
                        state.remove_session(session_id);
                        active_sessions.retain(|s| s != session_id);
                    }
                    _ => {}
                }
            }
        }
    }

    for sid in active_sessions {
        state.remove_session(&sid);
    }
    let _ = stream.close().await;
}

pub async fn run_binary_relay_loop<S, E>(state: Arc<RelayState>, mut stream: S)
where
    S: Stream<Item = Result<Frame, E>> + Sink<Frame> + Unpin + Send + 'static,
    E: std::fmt::Display,
{
    let first = match timeout(Duration::from_secs(10), stream.next()).await {
        Ok(Some(Ok(frame))) => frame,
        _ => return,
    };
    if first.channel != Channel::Signaling {
        return;
    }
    let Ok(SignalingMsg::RelayBind {
        session_id,
        relay_token,
        role,
    }) = first.parse_json::<SignalingMsg>()
    else {
        return;
    };

    let Ok((mut my_rx, mut my_close_rx, ready_rx)) =
        state.bind_relay_peer(&session_id, &relay_token, role).await
    else {
        let err = SignalingMsg::Error {
            code: "relay_bind_failed".to_string(),
            message: "invalid session or relay token".to_string(),
        };
        if let Ok(f) = Frame::json(Channel::Signaling, &err) {
            let _ = stream.send(f).await;
        }
        return;
    };

    let peer = match timeout(Duration::from_secs(30), ready_rx).await {
        Ok(Ok(p)) => p,
        _ => return,
    };

    if let Ok(bound) = Frame::json(
        Channel::Signaling,
        &SignalingMsg::RelayBound {
            session_id: session_id.clone(),
            role,
        },
    ) && stream.send(bound).await.is_err()
    {
        state.decrement_active_relays();
        return;
    }

    let idle_dur = Duration::from_secs(state.config.session_idle_secs);
    let mut close_watch_active = true;

    loop {
        tokio::select! {
            res = &mut my_close_rx, if close_watch_active => {
                if res.is_ok() {
                    break;
                }
                close_watch_active = false;
            }
            Some(from_peer) = my_rx.recv() => {
                if stream.send(from_peer).await.is_err() {
                    break;
                }
            }
            incoming = timeout(idle_dur, stream.next()) => {
                match incoming {
                    Ok(Some(Ok(frame))) => {
                        if peer.peer_tx.send(frame).await.is_err() {
                            break;
                        }
                    }
                    _ => break,
                }
            }
        }
    }

    if role == PeerRole::Viewer {
        state.decrement_active_relays();
    }
    state.remove_session(&session_id);
    let _ = stream.close().await;
}

async fn send_err_direct<S>(stream: &mut S, code: &str, message: &str) -> Result<(), ()>
where
    S: Sink<Frame> + Unpin,
{
    let err = SignalingMsg::Error {
        code: code.to_string(),
        message: message.to_string(),
    };
    if let Ok(f) = Frame::json(Channel::Signaling, &err) {
        let _ = stream.send(f).await;
        let _ = stream.flush().await;
    }
    Ok(())
}
