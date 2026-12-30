pub mod config;
pub mod engine;
pub mod internal_api;
pub mod state;
pub mod tcp_server;
pub mod ws_server;

pub use config::{ConfigError, RelayConfig};
pub use state::RelayState;

use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

pub struct RelayServerHandle {
    pub ws_addr: SocketAddr,
    pub tcp_signal_addr: SocketAddr,
    pub tcp_media_addr: SocketAddr,
    pub internal_addr: SocketAddr,
    pub state: Arc<RelayState>,
    tasks: Vec<JoinHandle<()>>,
}

impl RelayServerHandle {
    pub fn shutdown(self) {
        for task in self.tasks {
            task.abort();
        }
    }
}

pub async fn start_relay_servers(cfg: RelayConfig) -> Result<RelayServerHandle, std::io::Error> {
    let state = RelayState::new(cfg.clone());

    let ws_listener = TcpListener::bind(cfg.ws_addr).await?;
    let ws_addr = ws_listener.local_addr()?;

    let tcp_sig_listener = TcpListener::bind(cfg.tcp_signal_addr).await?;
    let tcp_signal_addr = tcp_sig_listener.local_addr()?;

    let tcp_media_listener = TcpListener::bind(cfg.tcp_media_addr).await?;
    let tcp_media_addr = tcp_media_listener.local_addr()?;

    let internal_listener = TcpListener::bind(cfg.internal_addr).await?;
    let internal_addr = internal_listener.local_addr()?;

    let ws_router = ws_server::router(state.clone());
    let internal_router = internal_api::router(state.clone());

    let t_ws = tokio::spawn(async move {
        let _ = axum::serve(ws_listener, ws_router).await;
    });
    let t_sig = tokio::spawn(tcp_server::serve_tcp_signaling(
        state.clone(),
        tcp_sig_listener,
    ));
    let t_med = tokio::spawn(tcp_server::serve_tcp_relay(
        state.clone(),
        tcp_media_listener,
    ));
    let t_int = tokio::spawn(async move {
        let _ = axum::serve(internal_listener, internal_router).await;
    });

    let reaper_state = state.clone();
    let t_reap = tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(15));
        loop {
            interval.tick().await;
            reaper_state.reap_stale_hosts();
        }
    });

    Ok(RelayServerHandle {
        ws_addr,
        tcp_signal_addr,
        tcp_media_addr,
        internal_addr,
        state,
        tasks: vec![t_ws, t_sig, t_med, t_int, t_reap],
    })
}
