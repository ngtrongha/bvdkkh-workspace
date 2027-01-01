use crate::engine::{run_binary_relay_loop, run_host_signaling_loop, run_viewer_signaling_loop};
use crate::state::RelayState;
use axum::{
    Router,
    extract::{
        State, WebSocketUpgrade,
        ws::{Message, WebSocket},
    },
    response::IntoResponse,
    routing::get,
};
use bytes::BytesMut;
use futures_util::{Sink, Stream};
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};
use workspace_proto::Frame;

const MAX_SIGNALING_WS_MESSAGE_BYTES: usize = 256 * 1024;
const MAX_RELAY_WS_MESSAGE_BYTES: usize =
    workspace_proto::HEADER_LEN + workspace_proto::MAX_PAYLOAD_LEN;

pub fn router(state: Arc<RelayState>) -> Router {
    Router::new()
        .route("/healthz", get(|| async { "ok\n" }))
        .route("/ws/bvdkkh/host", get(ws_host))
        .route("/ws/bvdkkh/signal", get(ws_signal))
        .route("/ws/bvdkkh/relay", get(ws_relay))
        .with_state(state)
}

async fn ws_host(ws: WebSocketUpgrade, State(state): State<Arc<RelayState>>) -> impl IntoResponse {
    ws.max_message_size(MAX_SIGNALING_WS_MESSAGE_BYTES)
        .on_upgrade(move |socket| run_host_signaling_loop(state, WsFrameAdapter(socket)))
}

async fn ws_signal(
    ws: WebSocketUpgrade,
    State(state): State<Arc<RelayState>>,
) -> impl IntoResponse {
    ws.max_message_size(MAX_SIGNALING_WS_MESSAGE_BYTES)
        .on_upgrade(move |socket| run_viewer_signaling_loop(state, WsFrameAdapter(socket)))
}

async fn ws_relay(ws: WebSocketUpgrade, State(state): State<Arc<RelayState>>) -> impl IntoResponse {
    ws.max_message_size(MAX_RELAY_WS_MESSAGE_BYTES)
        .on_upgrade(move |socket| run_binary_relay_loop(state, WsFrameAdapter(socket)))
}

struct WsFrameAdapter(WebSocket);

impl Stream for WsFrameAdapter {
    type Item = Result<Frame, String>;

    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        loop {
            match Pin::new(&mut self.0).poll_next(cx) {
                Poll::Pending => return Poll::Pending,
                Poll::Ready(None) => return Poll::Ready(None),
                Poll::Ready(Some(Err(e))) => return Poll::Ready(Some(Err(e.to_string()))),
                Poll::Ready(Some(Ok(Message::Binary(bytes)))) => {
                    let mut buf = BytesMut::from(bytes.as_ref());
                    return match Frame::decode(&mut buf) {
                        Ok(Some(frame)) => Poll::Ready(Some(Ok(frame))),
                        Ok(None) => Poll::Ready(Some(Err("incomplete frame in ws message".into()))),
                        Err(e) => Poll::Ready(Some(Err(e.to_string()))),
                    };
                }
                Poll::Ready(Some(Ok(Message::Close(_)))) => return Poll::Ready(None),
                Poll::Ready(Some(Ok(_))) => continue,
            }
        }
    }
}

impl Sink<Frame> for WsFrameAdapter {
    type Error = String;

    fn poll_ready(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Result<(), Self::Error>> {
        Pin::new(&mut self.0)
            .poll_ready(cx)
            .map_err(|e| e.to_string())
    }

    fn start_send(mut self: Pin<&mut Self>, item: Frame) -> Result<(), Self::Error> {
        let encoded = item.encode().map_err(|e| e.to_string())?;
        Pin::new(&mut self.0)
            .start_send(Message::Binary(encoded))
            .map_err(|e| e.to_string())
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Result<(), Self::Error>> {
        Pin::new(&mut self.0)
            .poll_flush(cx)
            .map_err(|e| e.to_string())
    }

    fn poll_close(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Result<(), Self::Error>> {
        Pin::new(&mut self.0)
            .poll_close(cx)
            .map_err(|e| e.to_string())
    }
}
