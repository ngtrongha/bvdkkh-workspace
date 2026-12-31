use crate::state::AppState;
use crate::store::DataStore;
use sqlx::Row;
use std::time::Duration;
use tokio::sync::watch;

#[derive(Debug, Default, Clone, Copy)]
pub struct GcStats {
    pub deleted_pending_attachments: u64,
    pub deleted_revoked_devices: u64,
    pub deleted_expired_activations: u64,
}

/// Cleans up abandoned pending attachments (>24h), old revoked device rows (>30d),
/// and used/expired activation codes (>7d). No-op for the in-memory dev store.
pub async fn run_gc_once(state: &AppState) -> GcStats {
    let DataStore::Postgres(pool) = &state.store else {
        return GcStats::default();
    };

    let mut stats = GcStats::default();

    match sqlx::query(
        r#"
        DELETE FROM attachments
        WHERE scan_status = 'pending'
          AND message_id IS NULL
          AND created_at < NOW() - INTERVAL '24 hours'
        RETURNING object_key
        "#,
    )
    .fetch_all(pool)
    .await
    {
        Ok(rows) => {
            stats.deleted_pending_attachments = rows.len() as u64;
            if let Some(minio) = &state.infra.minio {
                for row in rows {
                    let key: String = row.get("object_key");
                    let still_referenced: bool = sqlx::query_scalar(
                        "SELECT EXISTS (SELECT 1 FROM attachments WHERE object_key = $1)",
                    )
                    .bind(&key)
                    .fetch_one(pool)
                    .await
                    .unwrap_or(true);
                    if !still_referenced && let Err(e) = minio.delete_object(&key).await {
                        tracing::warn!(object_key = %key, error = %e, "GC failed to delete MinIO object");
                    }
                }
            }
        }
        Err(e) => {
            tracing::warn!(error = %e, "GC failed deleting stale pending attachments");
        }
    }

    match sqlx::query(
        "DELETE FROM user_devices WHERE revoked_at IS NOT NULL AND revoked_at < NOW() - INTERVAL '30 days'",
    )
    .execute(pool)
    .await
    {
        Ok(res) => stats.deleted_revoked_devices = res.rows_affected(),
        Err(e) => tracing::warn!(error = %e, "GC failed deleting old revoked devices"),
    }

    match sqlx::query(
        r#"
        DELETE FROM activation_codes
        WHERE (used_at IS NOT NULL AND used_at < NOW() - INTERVAL '7 days')
           OR expires_at < NOW() - INTERVAL '7 days'
        "#,
    )
    .execute(pool)
    .await
    {
        Ok(res) => stats.deleted_expired_activations = res.rows_affected(),
        Err(e) => tracing::warn!(error = %e, "GC failed deleting expired activation codes"),
    }

    if stats.deleted_pending_attachments > 0
        || stats.deleted_revoked_devices > 0
        || stats.deleted_expired_activations > 0
    {
        tracing::info!(
            deleted_pending_attachments = stats.deleted_pending_attachments,
            deleted_revoked_devices = stats.deleted_revoked_devices,
            deleted_expired_activations = stats.deleted_expired_activations,
            "background GC cycle completed"
        );
    }

    stats
}

/// Spawns a periodic background GC task that stops cleanly when `stop_rx` receives `true`.
pub fn spawn_gc_task(state: AppState, mut stop_rx: watch::Receiver<bool>) {
    let interval_secs = state.config.gc_interval_seconds.max(60);
    tokio::spawn(async move {
        // Delay first cycle briefly so startup remains responsive.
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(60.min(interval_secs))) => {}
            _ = stop_rx.changed() => {
                if *stop_rx.borrow() {
                    return;
                }
            }
        }
        let mut ticker = tokio::time::interval(Duration::from_secs(interval_secs));
        loop {
            tokio::select! {
                _ = ticker.tick() => {
                    let _ = run_gc_once(&state).await;
                }
                _ = stop_rx.changed() => {
                    if *stop_rx.borrow() {
                        break;
                    }
                }
            }
        }
        tracing::info!("background GC task stopped");
    });
}

#[derive(Debug, Default, Clone, Copy)]
pub struct ItOpsMaintenanceStats {
    pub devices_marked_offline: u64,
    pub deployment_results_timed_out: u64,
    pub deployment_jobs_completed: u64,
    pub wol_logs_timed_out: u64,
}

/// Runs periodic IT Ops maintenance matching legacy Go `app/jobs.go`:
/// 1) Mark devices offline when `last_seen_at` > 90s and no live AgentWS connection exists.
/// 2) Fail deployment results stuck past `timeout_seconds` and close completed jobs.
/// 3) Mark pending WOL boot checks older than 3 minutes as `timeout`.
pub async fn run_it_ops_maintenance_once(state: &AppState) -> ItOpsMaintenanceStats {
    let mut stats = ItOpsMaintenanceStats::default();
    let DataStore::Postgres(pool) = &state.store else {
        return stats;
    };

    // 1. Stale device offline sweep (90s threshold)
    if let Ok(rows) = sqlx::query(
        r#"SELECT device_code FROM devices
           WHERE is_online = TRUE
             AND COALESCE(last_seen_at, updated_at) <= NOW() - INTERVAL '90 seconds'"#,
    )
    .fetch_all(pool)
    .await
    {
        for row in rows {
            let code: String = row.get("device_code");
            if state.agent_hub.is_connected(&code) {
                let _ = sqlx::query(
                    "UPDATE devices SET last_seen_at = NOW(), updated_at = NOW() WHERE device_code = $1",
                )
                .bind(&code)
                .execute(pool)
                .await;
            } else if sqlx::query(
                "UPDATE devices SET is_online = FALSE, updated_at = NOW() WHERE device_code = $1",
            )
            .bind(&code)
            .execute(pool)
            .await
            .is_ok_and(|r| r.rows_affected() > 0)
            {
                stats.devices_marked_offline += 1;
            }
        }
    }

    // 2. Deployment job timeout & completion sweep
    if let Ok(res) = sqlx::query(
        r#"UPDATE deployment_results r
           SET status = 'failed',
               message = 'Timeout exceeded',
               finished_at = NOW()
           FROM deployment_jobs j
           WHERE r.job_id = j.id
             AND j.status = 'running'
             AND r.status IN ('downloading', 'installing', 'running')
             AND r.started_at IS NOT NULL
             AND NOW() - r.started_at > make_interval(secs => GREATEST(60, j.timeout_seconds))"#,
    )
    .execute(pool)
    .await
    {
        stats.deployment_results_timed_out = res.rows_affected();
    }
    let _ = sqlx::query(
        r#"UPDATE deployment_targets t
           SET status = 'failed'
           FROM deployment_results r
           WHERE t.job_id = r.job_id AND t.device_code = r.device_code
             AND r.status = 'failed' AND t.status <> 'failed'"#,
    )
    .execute(pool)
    .await;
    if let Ok(res) = sqlx::query(
        r#"UPDATE deployment_jobs j
           SET status = 'completed', updated_at = NOW()
           WHERE j.status IN ('pending', 'running')
             AND EXISTS (SELECT 1 FROM deployment_results r WHERE r.job_id = j.id)
             AND NOT EXISTS (
                 SELECT 1 FROM deployment_results r
                 WHERE r.job_id = j.id
                   AND r.status NOT IN ('success', 'failed', 'cancelled', 'need_reboot')
             )"#,
    )
    .execute(pool)
    .await
    {
        stats.deployment_jobs_completed = res.rows_affected();
    }

    // 3. WOL boot verification timeout (3 minutes)
    if let Ok(res) = sqlx::query(
        r#"UPDATE wol_logs
           SET boot_status = 'timeout',
               detail = CASE WHEN detail = '' THEN 'Quá thời gian chờ (180s) nhưng thiết bị chưa kết nối lại' ELSE detail || ' | Timeout 180s' END,
               updated_at = NOW()
           WHERE boot_status = 'pending'
             AND created_at < NOW() - INTERVAL '3 minutes'"#,
    )
    .execute(pool)
    .await
    {
        stats.wol_logs_timed_out = res.rows_affected();
    }

    if stats.devices_marked_offline > 0
        || stats.deployment_results_timed_out > 0
        || stats.deployment_jobs_completed > 0
        || stats.wol_logs_timed_out > 0
    {
        tracing::info!(
            devices_marked_offline = stats.devices_marked_offline,
            deployment_results_timed_out = stats.deployment_results_timed_out,
            deployment_jobs_completed = stats.deployment_jobs_completed,
            wol_logs_timed_out = stats.wol_logs_timed_out,
            "IT Ops maintenance cycle completed"
        );
    }

    stats
}

/// Spawns the 30-second IT Ops maintenance task (device offline, job timeouts, WOL boot timeout).
pub fn spawn_it_ops_jobs_task(state: AppState, mut stop_rx: watch::Receiver<bool>) {
    tokio::spawn(async move {
        let mut ticker = tokio::time::interval(Duration::from_secs(30));
        ticker.tick().await;
        loop {
            tokio::select! {
                _ = ticker.tick() => {
                    let _ = run_it_ops_maintenance_once(&state).await;
                }
                _ = stop_rx.changed() => {
                    if *stop_rx.borrow() {
                        break;
                    }
                }
            }
        }
        tracing::info!("IT Ops maintenance task stopped");
    });
}
