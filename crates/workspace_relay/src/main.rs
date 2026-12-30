use tracing::info;
use workspace_relay::{RelayConfig, start_relay_servers};

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "workspace_relay=info".into()),
        )
        .init();

    let cfg = match RelayConfig::from_env() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Configuration error: {e}");
            std::process::exit(1);
        }
    };

    let handle = match start_relay_servers(cfg).await {
        Ok(h) => h,
        Err(e) => {
            eprintln!("Failed to bind relay servers: {e}");
            std::process::exit(1);
        }
    };

    info!(
        ws = %handle.ws_addr,
        tcp_signal = %handle.tcp_signal_addr,
        tcp_media = %handle.tcp_media_addr,
        internal = %handle.internal_addr,
        "BVDKKH-Relay started"
    );

    let _ = tokio::signal::ctrl_c().await;
    info!("Shutting down BVDKKH-Relay");
    handle.shutdown();
}
