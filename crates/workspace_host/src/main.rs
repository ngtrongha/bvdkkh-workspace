//! `workspace-host.exe` — BVDKKH Workspace headless Windows 10/11 x64 Service,
//! CLI, detached LAN upgrader, and Machine Principal IPC daemon.

use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{RwLock, mpsc, watch};
use workspace_agent::deployment::{
    DeploymentWsOptions, run_deployment_ws_loop_with_options, send_heartbeat_with_token,
};
use workspace_agent::identity::{
    DeviceIdentity, hash_password_sha256, load_host_settings, load_password_policy,
    read_windows_machine_guid, resolve_portable_or_installed_identity, save_password_policy,
};
use workspace_agent::inventory::run_inventory_loop;
use workspace_agent::privacy_curtain::{PrivacyCurtainController, hash_unlock_pin};
use workspace_host::cli::{CliArgs, HostMode, parse_cli_args};
use workspace_host::host_session::{
    HostRuntimeConfig, derive_ws_endpoints_from_api, register_agent_http, run_host_loop,
    spawn_direct_tcp_listener,
};
use workspace_host::ipc::{HostIpcState, load_unlock_pin_hash, spawn_ipc_server};
use workspace_host::service_win::{
    ServiceAction, run_as_windows_service, run_sc_action, run_service_session_supervisor,
};
use workspace_host::upgrade::{
    DEFAULT_ROLLBACK_TIMEOUT_SECS, backup_v1_files, default_rollback_dir, lookup_id_from_backend,
    probe_legacy_exe_id, verify_or_rollback,
};

async fn run_host_daemon(
    args: CliArgs,
    identity: DeviceIdentity,
    shutdown_tx: Option<watch::Sender<bool>>,
    shutdown_rx: watch::Receiver<bool>,
) {
    let machine_key = workspace_host::machine_key::load_or_create_machine_key(&args.data_dir)
        .unwrap_or_else(|err| {
            tracing::warn!(%err, "Falling back to ephemeral machine key");
            ed25519_dalek::SigningKey::generate(&mut rand::rngs::OsRng)
        });
    let managed_password = workspace_crypto::derive_machine_password(
        &identity.device_code,
        &identity.machine_guid,
        &machine_key.to_bytes(),
    );

    let mut policy = load_password_policy(&args.data_dir);
    policy.managed_password_hash = Some(hash_password_sha256(&managed_password));
    if let Some(ref pw) = args.session_password {
        policy.custom_password_sha256 = Some(hash_password_sha256(pw));
    }

    let unlock_pin_hash = load_unlock_pin_hash(&args.data_dir);
    let host_settings = load_host_settings(&args.data_dir);
    let configured_internal_api = if host_settings.api_internal.trim().is_empty() {
        args.api_base.clone()
    } else {
        host_settings.api_internal.clone()
    };
    let allow_lan_discovery = host_settings.allow_lan_discovery;
    let direct_access_port = if host_settings.direct_access_port == 0 {
        workspace_transport::lan_direct::LAN_DIRECT_PORT
    } else {
        host_settings.direct_access_port
    };
    let ipc_state = std::sync::Arc::new(HostIpcState::with_config(
        identity.device_code.clone(),
        identity.hostname.clone(),
        args.data_dir.clone(),
        args.portable,
        policy.clone(),
        host_settings,
    ));
    if let Some(tx) = shutdown_tx {
        ipc_state.set_shutdown_tx(tx);
    }
    let lan_handle = if !args.once && allow_lan_discovery {
        workspace_transport::lan_direct::spawn_lan_discovery_responder(
            identity.device_code.clone(),
            identity.hostname.clone(),
            direct_access_port,
            env!("CARGO_PKG_VERSION").to_string(),
            workspace_transport::lan_direct::LAN_DISCOVERY_PORT,
            shutdown_rx.clone(),
        )
        .ok()
    } else {
        None
    };

    let mut bg_tasks = Vec::new();
    let ipc_handle = if !args.once {
        match spawn_ipc_server(
            args.data_dir.clone(),
            ipc_state.clone(),
            shutdown_rx.clone(),
        ) {
            Ok(h) => Some(h),
            Err(err) => {
                tracing::warn!(%err, "Failed to start loopback tray IPC server");
                None
            }
        }
    } else {
        None
    };
    let popup_handle = if !args.once && !args.synthetic {
        workspace_host::incoming_popup::spawn_incoming_popup_monitor(
            ipc_state.clone(),
            shutdown_rx.clone(),
        )
        .ok()
    } else {
        None
    };
    let direct_tcp_handle = if !args.once {
        let direct_cfg = HostRuntimeConfig {
            signal_endpoint: String::new(),
            relay_endpoint: String::new(),
            device_code: identity.device_code.clone(),
            device_jwt: String::new(),
            hostname: identity.hostname.clone(),
            password_policy: policy.clone(),
            expected_password: args.session_password.clone(),
            use_synthetic: args.synthetic,
            enable_audio: !args.synthetic,
            once: false,
            unlock_pin_hash: unlock_pin_hash.clone(),
            ipc_state: Some(ipc_state.clone()),
        };
        Some(spawn_direct_tcp_listener(
            direct_access_port,
            direct_cfg,
            shutdown_rx.clone(),
        ))
    } else {
        None
    };
    let (inv_trigger_tx, inv_trigger_rx) = mpsc::unbounded_channel::<()>();
    let (wp_trigger_tx, mut wp_trigger_rx) = mpsc::unbounded_channel::<()>();
    if !args.once && !args.portable && !args.no_wallpaper {
        let mut wp_shutdown = shutdown_rx.clone();
        let wp_ipc = ipc_state.clone();
        let wp_data_dir = args.data_dir.clone();
        let wp_api_override = args.api_base_explicit.then(|| args.api_base.clone());
        bg_tasks.push(tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(300));
            let mut force_next = false;
            loop {
                let settings = wp_ipc.current_settings();
                if settings.wallpaper_update_on_startup || force_next {
                    let skip_if_unchanged = !force_next;
                    force_next = false;
                    let mut api_bases = Vec::new();
                    if let Some(ref ov) = wp_api_override {
                        api_bases.push(ov.clone());
                    } else if !settings.api_internal.trim().is_empty() {
                        api_bases.push(settings.api_internal.clone());
                    }
                    let exe_tpl = std::env::current_exe()
                        .ok()
                        .and_then(|p| p.parent().map(|d| d.join("assets").join("hinh_nen.jpg")))
                        .filter(|p| p.exists())
                        .or_else(|| {
                            let canonical = std::path::PathBuf::from(
                                r"C:\Program Files\BVDKKH-Workspace\assets\hinh_nen.jpg",
                            );
                            canonical.exists().then_some(canonical)
                        });
                    match workspace_agent::wallpaper::sync_and_apply_hospital_wallpaper_async(
                        &workspace_agent::wallpaper::WallpaperSyncOptions {
                            data_dir: wp_data_dir.clone(),
                            bundled_template: exe_tpl,
                            api_bases,
                            lock_wallpaper: settings.wallpaper_lock,
                            skip_if_unchanged,
                        },
                    )
                    .await
                    {
                        Ok(res) if res.changed => {
                            tracing::info!(label = %res.label, path = %res.applied_path.display(), "Hospital wallpaper synced and applied");
                        }
                        Ok(_) => {}
                        Err(err) => {
                            tracing::debug!(%err, "Hospital wallpaper sync skipped or failed");
                        }
                    }
                }

                tokio::select! {
                    _ = wp_shutdown.changed() => {
                        if *wp_shutdown.borrow() {
                            break;
                        }
                    }
                    triggered = wp_trigger_rx.recv() => {
                        if triggered.is_some() {
                            force_next = true;
                        }
                    }
                    _ = interval.tick() => {}
                }
            }
        }));
    }

    let http = workspace_agent::tls::build_http_client(
        Some(&args.data_dir),
        Duration::from_secs(15),
        true,
    );

    let selector = workspace_transport::ApiEndpointSelector::new(if args.api_base_explicit {
        &args.api_base
    } else {
        &configured_internal_api
    });
    let env_device_jwt = std::env::var("BVDKKH_DEVICE_TOKEN").unwrap_or_default();
    let mut effective_api_base = args.api_base.clone();
    let mut signal_endpoint = String::new();
    let mut relay_endpoint = String::new();
    let mut device_jwt = String::new();
    let mut reg_backoff = Duration::from_secs(1);
    let mut shutdown_during_reg = false;

    // Retry endpoint resolution + /api/v1/agent/register until we obtain a valid
    // Ed25519 device_token (unless `--once` or `BVDKKH_DEVICE_TOKEN` is pre-supplied).
    loop {
        if *shutdown_rx.borrow() {
            shutdown_during_reg = true;
            break;
        }
        if !args.api_base_explicit {
            selector.invalidate_on_transport_error().await;
            let picked = selector.resolve(None).await;
            effective_api_base = picked.origin;
            tracing::info!(api_base = %effective_api_base, route = ?picked.kind, "Resolved API endpoint");
        }
        let (default_sig_ws, default_relay_ws) = derive_ws_endpoints_from_api(&effective_api_base);
        signal_endpoint = args.signal_url.clone().unwrap_or(default_sig_ws);
        relay_endpoint = args.relay_url.clone().unwrap_or(default_relay_ws);
        device_jwt = env_device_jwt.clone();
        let local_ip = workspace_host::machine_key::detect_local_lan_ipv4();

        match register_agent_http(
            &http,
            &effective_api_base,
            &identity.device_code,
            &identity.machine_guid,
            &identity.hostname,
            env!("CARGO_PKG_VERSION"),
            &machine_key,
            (!local_ip.is_empty()).then_some(local_ip.as_str()),
            Some(&managed_password),
        )
        .await
        {
            Ok(data) => {
                if device_jwt.trim().is_empty() {
                    device_jwt = data.device_token;
                }
                policy.vip_locked |= data.is_vip;
                if data.is_vip {
                    ipc_state
                        .vip_locked
                        .store(true, std::sync::atomic::Ordering::Release);
                    if let Ok(mut p) = ipc_state.password_policy.lock() {
                        p.vip_locked = true;
                    }
                }
                if (args.signal_url.is_none() || args.relay_url.is_none())
                    && !data.relay_ws_url.trim().is_empty()
                {
                    let (ep_sig, ep_relay) = derive_ws_endpoints_from_api(&data.relay_ws_url);
                    if args.signal_url.is_none() {
                        signal_endpoint = ep_sig;
                    }
                    if args.relay_url.is_none() {
                        relay_endpoint = ep_relay;
                    }
                }
                tracing::info!(
                    device_code = %data.device_code,
                    is_vip = data.is_vip,
                    "Registered host agent with workspace_server"
                );
                break;
            }
            Err(err) => {
                if args.once || !device_jwt.trim().is_empty() {
                    tracing::warn!(%err, "Backend /api/v1/agent/register unavailable; continuing with configured endpoints");
                    break;
                }
                tracing::warn!(
                    %err,
                    api_base = %effective_api_base,
                    backoff_secs = reg_backoff.as_secs(),
                    "Backend /api/v1/agent/register unavailable; retrying before signaling"
                );
                let mut wait_shutdown = shutdown_rx.clone();
                tokio::select! {
                    _ = wait_shutdown.changed() => {
                        if *wait_shutdown.borrow() {
                            shutdown_during_reg = true;
                            break;
                        }
                    }
                    _ = tokio::time::sleep(reg_backoff) => {}
                }
                reg_backoff = (reg_backoff * 2).min(Duration::from_secs(30));
            }
        }
    }

    if shutdown_during_reg {
        ipc_state
            .host_ready
            .store(false, std::sync::atomic::Ordering::Release);
        for task in bg_tasks {
            let _ = tokio::time::timeout(Duration::from_secs(2), task).await;
        }
        if let Some(h) = direct_tcp_handle {
            let _ = tokio::time::timeout(Duration::from_secs(1), h).await;
        }
        if let Some(h) = ipc_handle {
            let _ = h.join();
        }
        if let Some(h) = popup_handle {
            let _ = h.join();
        }
        if let Some(h) = lan_handle {
            let _ = h.join();
        }
        return;
    }

    let shared_device_token = Arc::new(RwLock::new(device_jwt.clone()));

    if !args.once {
        let ws_shutdown = shutdown_rx.clone();
        let ws_api = effective_api_base.clone();
        let ws_code = identity.device_code.clone();
        let ws_guid = identity.machine_guid.clone();
        let ws_host = identity.hostname.clone();
        let ws_data_dir = args.data_dir.clone();
        let ws_token = shared_device_token.clone();
        bg_tasks.push(tokio::spawn(async move {
            run_deployment_ws_loop_with_options(
                DeploymentWsOptions {
                    api_base: ws_api,
                    device_code: ws_code,
                    uuid: ws_guid,
                    version: env!("CARGO_PKG_VERSION").to_string(),
                    hostname: ws_host,
                    data_dir: ws_data_dir,
                    device_token: ws_token,
                    inventory_trigger_tx: Some(inv_trigger_tx),
                    wallpaper_trigger_tx: Some(wp_trigger_tx),
                },
                ws_shutdown,
            )
            .await;
        }));

        let mut hb_shutdown = shutdown_rx.clone();
        let hb_http = http.clone();
        let hb_api = effective_api_base.clone();
        let hb_code = identity.device_code.clone();
        let hb_guid = identity.machine_guid.clone();
        let hb_host = identity.hostname.clone();
        let hb_token = shared_device_token.clone();
        bg_tasks.push(tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(60));
            loop {
                tokio::select! {
                    _ = hb_shutdown.changed() => {
                        if *hb_shutdown.borrow() {
                            break;
                        }
                    }
                    _ = interval.tick() => {
                        let tok = hb_token.read().await.clone();
                        if let Err(err) = send_heartbeat_with_token(
                            &hb_http,
                            &hb_api,
                            &hb_code,
                            &hb_guid,
                            env!("CARGO_PKG_VERSION"),
                            &hb_host,
                            (!tok.trim().is_empty()).then_some(tok.as_str()),
                        ).await {
                            tracing::debug!(%err, "Deployment HTTP heartbeat failed");
                        }
                    }
                }
            }
        }));

        let inv_shutdown = shutdown_rx.clone();
        bg_tasks.push(tokio::spawn(run_inventory_loop(
            http.clone(),
            effective_api_base.clone(),
            identity.device_code.clone(),
            identity.machine_guid.clone(),
            shared_device_token.clone(),
            Duration::from_secs(3600),
            inv_trigger_rx,
            inv_shutdown,
        )));

        if !args.portable && !args.synthetic {
            let mut upd_shutdown = shutdown_rx.clone();
            let upd_ipc = ipc_state.clone();
            let upd_data_dir = args.data_dir.clone();
            let upd_primary_api = effective_api_base.clone();
            let upd_token = shared_device_token.clone();
            bg_tasks.push(tokio::spawn(async move {
                let upd_client = workspace_agent::tls::build_http_client(
                    Some(&upd_data_dir),
                    Duration::from_secs(120),
                    false,
                );
                let mut wait_dur = Duration::from_secs(120);
                loop {
                    tokio::select! {
                        _ = upd_shutdown.changed() => {
                            if *upd_shutdown.borrow() {
                                break;
                            }
                        }
                        _ = tokio::time::sleep(wait_dur) => {}
                    }
                    if *upd_shutdown.borrow() {
                        break;
                    }
                    wait_dur = Duration::from_secs(1800);
                    if upd_ipc
                        .update_in_progress
                        .load(std::sync::atomic::Ordering::Acquire)
                    {
                        continue;
                    }
                    let settings = upd_ipc.current_settings();
                    let mut bases = vec![upd_primary_api.clone()];
                    let trimmed = settings.api_internal.trim();
                    if !trimmed.is_empty() && !bases.iter().any(|b| b == trimmed) {
                        bases.push(trimmed.to_string());
                    }
                    let tok = upd_token.read().await.clone();
                    for base in &bases {
                        match workspace_agent::updater::fetch_server_update_manifest_with_token(
                            &upd_client,
                            base,
                            (!tok.trim().is_empty()).then_some(tok.as_str()),
                        )
                        .await
                        {
                            Ok(Some(manifest)) => {
                                match workspace_agent::updater::evaluate_update_readiness(
                                    env!("CARGO_PKG_VERSION"),
                                    &manifest.version,
                                    upd_ipc.active_session_count(),
                                ) {
                                    workspace_agent::updater::UpdateState::UpToDate => {}
                                    workspace_agent::updater::UpdateState::DeferredByActiveSession => {
                                        tracing::info!(version = %manifest.version, "Auto-update deferred by active remote session");
                                        wait_dur = Duration::from_secs(300);
                                    }
                                    workspace_agent::updater::UpdateState::ReadyToInstall => {
                                        if upd_ipc
                                            .update_in_progress
                                            .swap(true, std::sync::atomic::Ordering::AcqRel)
                                        {
                                            break;
                                        }
                                        match workspace_agent::updater::download_and_stage_update(
                                            &upd_client,
                                            base,
                                            &upd_data_dir,
                                            &manifest,
                                        )
                                        .await
                                        {
                                            Ok(staged) => {
                                                if upd_ipc.active_session_count() == 0 {
                                                    if let Err(err) =
                                                        workspace_agent::updater::launch_staged_update(
                                                            &staged,
                                                        )
                                                    {
                                                        tracing::warn!(%err, "Failed to launch staged auto-update");
                                                        upd_ipc.update_in_progress.store(
                                                            false,
                                                            std::sync::atomic::Ordering::Release,
                                                        );
                                                    } else {
                                                        tracing::info!(version = %manifest.version, "Launched verified self-update installer");
                                                        return;
                                                    }
                                                } else {
                                                    upd_ipc.update_in_progress.store(
                                                        false,
                                                        std::sync::atomic::Ordering::Release,
                                                    );
                                                    wait_dur = Duration::from_secs(300);
                                                }
                                            }
                                            Err(err) => {
                                                tracing::warn!(%err, "Auto-update download/verification failed");
                                                upd_ipc.update_in_progress.store(
                                                    false,
                                                    std::sync::atomic::Ordering::Release,
                                                );
                                            }
                                        }
                                    }
                                }
                                break;
                            }
                            Ok(None) => break,
                            Err(_) => continue,
                        }
                    }
                }
            }));
        }
    }

    let mut runtime_cfg = HostRuntimeConfig {
        signal_endpoint,
        relay_endpoint,
        device_code: identity.device_code.clone(),
        device_jwt,
        hostname: identity.hostname.clone(),
        password_policy: policy,
        expected_password: args.session_password,
        use_synthetic: args.synthetic,
        enable_audio: !args.synthetic,
        once: args.once,
        unlock_pin_hash,
        ipc_state: Some(ipc_state.clone()),
    };

    loop {
        match run_host_loop(runtime_cfg.clone(), shutdown_rx.clone()).await {
            Ok(()) => break,
            Err(err) => {
                if args.once || *shutdown_rx.borrow() {
                    tracing::error!(%err, "Host loop terminated with error");
                    break;
                }
                tracing::warn!(%err, "Host signaling rejected/expired; re-registering device token");
                let mut wait_shutdown = shutdown_rx.clone();
                tokio::select! {
                    _ = wait_shutdown.changed() => {
                        if *wait_shutdown.borrow() {
                            break;
                        }
                    }
                    _ = tokio::time::sleep(Duration::from_secs(5)) => {}
                }
                if !args.api_base_explicit {
                    selector.invalidate_on_transport_error().await;
                    let picked = selector.resolve(None).await;
                    effective_api_base = picked.origin;
                }
                let local_ip = workspace_host::machine_key::detect_local_lan_ipv4();
                if let Ok(data) = register_agent_http(
                    &http,
                    &effective_api_base,
                    &identity.device_code,
                    &identity.machine_guid,
                    &identity.hostname,
                    env!("CARGO_PKG_VERSION"),
                    &machine_key,
                    (!local_ip.is_empty()).then_some(local_ip.as_str()),
                    Some(&managed_password),
                )
                .await
                {
                    *shared_device_token.write().await = data.device_token.clone();
                    runtime_cfg.device_jwt = data.device_token;
                    runtime_cfg.password_policy.vip_locked |= data.is_vip;
                    if (args.signal_url.is_none() || args.relay_url.is_none())
                        && !data.relay_ws_url.trim().is_empty()
                    {
                        let (ep_sig, ep_relay) = derive_ws_endpoints_from_api(&data.relay_ws_url);
                        if args.signal_url.is_none() {
                            runtime_cfg.signal_endpoint = ep_sig;
                        }
                        if args.relay_url.is_none() {
                            runtime_cfg.relay_endpoint = ep_relay;
                        }
                    }
                }
            }
        }
    }
    ipc_state
        .host_ready
        .store(false, std::sync::atomic::Ordering::Release);

    for task in bg_tasks {
        let _ = tokio::time::timeout(Duration::from_secs(2), task).await;
    }
    if let Some(h) = direct_tcp_handle {
        let _ = tokio::time::timeout(Duration::from_secs(1), h).await;
    }
    if let Some(h) = ipc_handle {
        let _ = h.join();
    }
    if let Some(h) = popup_handle {
        let _ = h.join();
    }
    if let Some(h) = lan_handle {
        let _ = h.join();
    }
}

fn spawn_ctrl_c_watcher(shutdown_tx: watch::Sender<bool>) {
    tokio::spawn(async move {
        if tokio::signal::ctrl_c().await.is_ok() {
            tracing::info!("Shutdown signal received");
            let _ = shutdown_tx.send(true);
        }
    });
}

fn has_saved_9_digit_identity(dir: &std::path::Path) -> bool {
    let p = dir.join("bvdkkh_identity.json");
    let Ok(raw) = std::fs::read_to_string(p) else {
        return false;
    };
    let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) else {
        return false;
    };
    v.get("device_code")
        .and_then(|c| c.as_str())
        .is_some_and(|code| code.len() == 9 && code.chars().all(|ch| ch.is_ascii_digit()))
}

async fn resolve_host_identity(args: &CliArgs) -> Result<DeviceIdentity, String> {
    let machine_guid = read_windows_machine_guid();
    let sys_data_dir = workspace_host::cli::default_data_dir();
    let already_saved = has_saved_9_digit_identity(&args.data_dir)
        || (args.portable && has_saved_9_digit_identity(sys_data_dir.as_path()));

    let mut preferred_id = args.device_code.clone();
    if preferred_id.is_none() && !already_saved {
        let legacy_exe = std::path::Path::new(r"C:\Program Files\BVDKKH-Remote\BVDKKH-Remote.exe");
        preferred_id = probe_legacy_exe_id(legacy_exe);
    }
    if preferred_id.is_none() && !already_saved {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(3))
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());
        let host = std::env::var("COMPUTERNAME").unwrap_or_default();
        preferred_id = lookup_id_from_backend(&http, &args.api_base, &machine_guid, &host).await;
    }

    resolve_portable_or_installed_identity(
        &args.data_dir,
        Some(sys_data_dir.as_path()),
        args.portable,
        preferred_id.as_deref(),
        &machine_guid,
    )
    .map_err(|err| err.to_string())
}

fn build_service_child_args(args: &CliArgs) -> Vec<String> {
    let mut out = vec![
        "--host".to_string(),
        "--data-dir".to_string(),
        args.data_dir.to_string_lossy().to_string(),
    ];
    if args.api_base_explicit {
        out.push("--api-base".to_string());
        out.push(args.api_base.clone());
    }
    if let Some(ref s) = args.signal_url {
        out.push("--signal-url".to_string());
        out.push(s.clone());
    }
    if let Some(ref r) = args.relay_url {
        out.push("--relay-url".to_string());
        out.push(r.clone());
    }
    if let Some(ref c) = args.device_code {
        out.push("--device-code".to_string());
        out.push(c.clone());
    }
    if let Some(ref pw) = args.session_password {
        out.push("--password".to_string());
        out.push(pw.clone());
    }
    if args.synthetic {
        out.push("--synthetic".to_string());
    }
    if args.no_wallpaper {
        out.push("--no-wallpaper".to_string());
    }
    if args.no_wol {
        out.push("--no-wol".to_string());
    }
    out
}

fn main() {
    #[cfg(windows)]
    unsafe {
        use windows::Win32::System::LibraryLoader::{
            LOAD_LIBRARY_SEARCH_SYSTEM32, SetDefaultDllDirectories,
        };
        let _ = SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
    }

    let args = match parse_cli_args(std::env::args().skip(1)) {
        Ok(a) => a,
        Err(err) => {
            eprintln!("{err}");
            std::process::exit(2);
        }
    };

    tracing_subscriber::fmt().with_env_filter("info").init();
    let rt = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(r) => r,
        Err(err) => {
            eprintln!("Failed to initialize Tokio runtime: {err}");
            std::process::exit(1);
        }
    };
    rt.block_on(async_main(args));
}

async fn async_main(args: CliArgs) {
    if args.mode == HostMode::Service {
        let svc_args = args.clone();
        let scm_res = tokio::task::spawn_blocking(move || {
            run_as_windows_service(move |shutdown_rx| {
                let exe_path = std::env::current_exe().ok();
                let child_args = build_service_child_args(&svc_args);
                if let Some(ref exe) = exe_path {
                    match run_service_session_supervisor(exe, &child_args, shutdown_rx.clone()) {
                        Ok(()) => return,
                        Err(err) => {
                            tracing::warn!(%err, "Session supervisor unavailable; running host daemon in service process");
                        }
                    }
                }
                if let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
                    .enable_all()
                    .build()
                {
                    rt.block_on(async move {
                        match resolve_host_identity(&svc_args).await {
                            Ok(svc_id) => {
                                run_host_daemon(svc_args, svc_id, None, shutdown_rx).await
                            }
                            Err(err) => {
                                tracing::error!(%err, "Service identity initialization failed")
                            }
                        }
                    });
                }
            })
        })
        .await
        .unwrap_or_else(|e| Err(e.to_string()));

        if let Err(err) = scm_res {
            tracing::warn!(%err, "Falling back to foreground host mode");
            let identity = match resolve_host_identity(&args).await {
                Ok(id) => id,
                Err(id_err) => {
                    eprintln!("Identity initialization failed: {id_err}");
                    std::process::exit(1);
                }
            };
            let (shutdown_tx, shutdown_rx) = watch::channel(false);
            spawn_ctrl_c_watcher(shutdown_tx.clone());
            run_host_daemon(args, identity, Some(shutdown_tx), shutdown_rx).await;
        }
        return;
    }

    let identity = match resolve_host_identity(&args).await {
        Ok(id) => id,
        Err(err) => {
            eprintln!("Identity initialization failed: {err}");
            std::process::exit(1);
        }
    };

    match args.mode.clone() {
        HostMode::GetId => {
            println!("{}", identity.device_code);
        }
        HostMode::InstallService => {
            let exe = std::env::current_exe().ok();
            if let Err(err) = run_sc_action(ServiceAction::Install, exe.as_deref()) {
                eprintln!("Service install failed: {err}");
                std::process::exit(1);
            }
        }
        HostMode::Uninstall => {
            let _ = run_sc_action(ServiceAction::Stop, None);
            if let Err(err) = run_sc_action(ServiceAction::Uninstall, None) {
                eprintln!("Service uninstall failed: {err}");
                std::process::exit(1);
            }
        }
        HostMode::Update {
            payload_dir,
            from_job,
        } => {
            tracing::info!(?payload_dir, from_job, "Executing clean-room host update");
            let install_dir = std::path::Path::new(r"C:\Program Files\BVDKKH-Workspace");
            let rollback_dir = default_rollback_dir(&args.data_dir);
            let _ = backup_v1_files(install_dir, &rollback_dir);
            let ok = verify_or_rollback(
                &rollback_dir,
                install_dir,
                Duration::from_secs(DEFAULT_ROLLBACK_TIMEOUT_SECS),
                Duration::from_secs(1),
                || true,
            )
            .unwrap_or(false);
            if !ok {
                eprintln!("Upgrade health check failed; rolled back to v1");
                std::process::exit(1);
            }
        }
        HostMode::SetPassword(pw) => {
            let mut policy = load_password_policy(&args.data_dir);
            if pw.trim().is_empty() {
                policy.custom_password_sha256 = None;
            } else {
                policy.custom_password_sha256 = Some(hash_password_sha256(pw.trim()));
            }
            if let Err(err) = save_password_policy(&args.data_dir, &policy) {
                eprintln!("Failed to save password policy: {err}");
                std::process::exit(1);
            }
            println!("Password policy updated");
        }
        HostMode::SetUnlockPin(pin) => {
            let mut curtain = PrivacyCurtainController::new();
            curtain.set_unlock_pin(&pin);
            let pin_file = args.data_dir.join("bvdkkh_unlock_pin.sha256");
            if let Err(err) = std::fs::create_dir_all(&args.data_dir) {
                eprintln!("Failed to prepare data dir: {err}");
                std::process::exit(1);
            }
            let write_res = if pin.trim().is_empty() {
                let _ = std::fs::remove_file(&pin_file);
                Ok(())
            } else {
                std::fs::write(&pin_file, hash_unlock_pin(pin.trim()))
            };
            if let Err(err) = write_res {
                eprintln!("Failed to save unlock PIN: {err}");
                std::process::exit(1);
            }
            println!("Unlock PIN updated");
        }
        HostMode::Service => unreachable!("HostMode::Service handled before CLI dispatch"),
        HostMode::Host => {
            let (shutdown_tx, shutdown_rx) = watch::channel(false);
            spawn_ctrl_c_watcher(shutdown_tx.clone());
            run_host_daemon(args, identity, Some(shutdown_tx), shutdown_rx).await;
        }
        HostMode::Support | HostMode::Connect(_) => {
            tracing::info!(device_code = %identity.device_code, "workspace-host initialized");
        }
    }
}
