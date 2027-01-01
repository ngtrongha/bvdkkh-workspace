use crate::engine::{run_binary_relay_loop, run_host_signaling_loop, run_viewer_signaling_loop};
use crate::state::RelayState;
use futures_util::StreamExt;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;
use tokio_util::codec::Framed;
use workspace_proto::{Channel, FrameCodec, SignalingMsg};

pub async fn serve_tcp_signaling(state: Arc<RelayState>, listener: TcpListener) {
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let state = state.clone();
                tokio::spawn(async move {
                    let _ = stream.set_nodelay(true);
                    handle_tcp_signaling(state, stream).await;
                });
            }
            Err(e) => {
                tracing::warn!(error = %e, "tcp signaling accept error; backing off");
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        }
    }
}

async fn handle_tcp_signaling(state: Arc<RelayState>, stream: TcpStream) {
    let mut framed = Framed::new(stream, FrameCodec);
    let Some(Ok(first)) = timeout(Duration::from_secs(10), framed.next())
        .await
        .ok()
        .flatten()
    else {
        return;
    };
    if first.channel != Channel::Signaling {
        return;
    }
    let Ok(msg) = first.parse_json::<SignalingMsg>() else {
        return;
    };

    // Re-wrap first frame through a prepended iter stream (Unpin) so host/viewer loops process it identically.
    let first_stream = futures_util::stream::iter(std::iter::once(Ok(first)));
    let combined = StreamChain {
        first: Some(first_stream),
        rest: framed,
    };

    match msg {
        SignalingMsg::HostRegister { .. } => run_host_signaling_loop(state, combined).await,
        SignalingMsg::SessionOpen { .. } => run_viewer_signaling_loop(state, combined).await,
        _ => {}
    }
}

pub async fn serve_tcp_relay(state: Arc<RelayState>, listener: TcpListener) {
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let state = state.clone();
                tokio::spawn(async move {
                    let _ = stream.set_nodelay(true);
                    let framed = Framed::new(stream, FrameCodec);
                    run_binary_relay_loop(state, framed).await;
                });
            }
            Err(e) => {
                tracing::warn!(error = %e, "tcp relay accept error; backing off");
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        }
    }
}

struct StreamChain<F, R> {
    first: Option<F>,
    rest: R,
}

impl<F, R> Unpin for StreamChain<F, R>
where
    F: Unpin,
    R: Unpin,
{
}

impl<F, R, Item> futures_util::Stream for StreamChain<F, R>
where
    F: futures_util::Stream<Item = Item> + Unpin,
    R: futures_util::Stream<Item = Item> + Unpin,
{
    type Item = Item;

    fn poll_next(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Option<Self::Item>> {
        if let Some(first) = self.first.as_mut() {
            match std::pin::Pin::new(first).poll_next(cx) {
                std::task::Poll::Ready(Some(item)) => return std::task::Poll::Ready(Some(item)),
                std::task::Poll::Ready(None) => self.first = None,
                std::task::Poll::Pending => return std::task::Poll::Pending,
            }
        }
        std::pin::Pin::new(&mut self.rest).poll_next(cx)
    }
}

impl<F, R, T> futures_util::Sink<T> for StreamChain<F, R>
where
    F: Unpin,
    R: futures_util::Sink<T> + Unpin,
{
    type Error = R::Error;

    fn poll_ready(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Result<(), Self::Error>> {
        std::pin::Pin::new(&mut self.rest).poll_ready(cx)
    }

    fn start_send(mut self: std::pin::Pin<&mut Self>, item: T) -> Result<(), Self::Error> {
        std::pin::Pin::new(&mut self.rest).start_send(item)
    }

    fn poll_flush(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Result<(), Self::Error>> {
        std::pin::Pin::new(&mut self.rest).poll_flush(cx)
    }

    fn poll_close(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Result<(), Self::Error>> {
        std::pin::Pin::new(&mut self.rest).poll_close(cx)
    }
}
