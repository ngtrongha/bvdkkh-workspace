pub mod checksum;
pub mod message_source;
pub mod remote_source;
pub mod report;

use anyhow::{Result, bail};
use message_source::migrate_message_pg;
use remote_source::{RemoteSourcePool, migrate_remote};
use report::MigrationReport;
use sqlx::postgres::PgPoolOptions;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePoolOptions};
use std::path::PathBuf;

#[derive(Debug, Clone)]
pub struct MigrationConfig {
    pub target_pg_url: String,
    pub message_pg_url: Option<String>,
    pub remote_sqlite_path: Option<PathBuf>,
    pub remote_pg_url: Option<String>,
    pub dry_run: bool,
    pub apply_migrations: bool,
    pub envelope_master_key_hex: Option<String>,
    pub envelope_key_version: u16,
    pub legacy_hospital_salt: Option<String>,
}

/// Executes an idempotent, transactional migration from legacy Message/Remote DBs into PG 17.
pub async fn run_migration(cfg: &MigrationConfig) -> Result<MigrationReport> {
    if cfg.message_pg_url.is_none()
        && cfg.remote_sqlite_path.is_none()
        && cfg.remote_pg_url.is_none()
    {
        bail!(
            "at least one source (--message-pg-url, --remote-sqlite-path, or --remote-pg-url) must be provided"
        );
    }
    if cfg.remote_sqlite_path.is_some() && cfg.remote_pg_url.is_some() {
        bail!("cannot specify both --remote-sqlite-path and --remote-pg-url");
    }

    let target_pool = PgPoolOptions::new()
        .max_connections(4)
        .connect(&cfg.target_pg_url)
        .await?;

    if cfg.apply_migrations {
        sqlx::migrate!("../workspace_server/migrations")
            .run(&target_pool)
            .await?;
    }

    let mut report = MigrationReport::new(cfg.dry_run, cfg.apply_migrations);
    let mut tx = target_pool.begin().await?;

    if let Some(ref msg_url) = cfg.message_pg_url {
        let msg_pool = PgPoolOptions::new()
            .max_connections(2)
            .connect(msg_url)
            .await?;
        migrate_message_pg(&msg_pool, &mut tx, &mut report).await?;
    }

    let remote_opts = remote_source::RemoteMigrateOptions {
        envelope_master_key_hex: cfg.envelope_master_key_hex.clone(),
        envelope_key_version: cfg.envelope_key_version.max(1),
        legacy_hospital_salt: cfg.legacy_hospital_salt.clone(),
    };

    if let Some(ref sqlite_path) = cfg.remote_sqlite_path {
        let opts = SqliteConnectOptions::new()
            .filename(sqlite_path)
            .read_only(true);
        let pool = SqlitePoolOptions::new()
            .max_connections(2)
            .connect_with(opts)
            .await?;
        migrate_remote(
            &RemoteSourcePool::Sqlite(pool),
            &mut tx,
            &mut report,
            &remote_opts,
        )
        .await?;
    } else if let Some(ref remote_pg_url) = cfg.remote_pg_url {
        let pool = PgPoolOptions::new()
            .max_connections(2)
            .connect(remote_pg_url)
            .await?;
        migrate_remote(
            &RemoteSourcePool::Postgres(pool),
            &mut tx,
            &mut report,
            &remote_opts,
        )
        .await?;
    }

    if !report.all_checksums_match {
        let _ = tx.rollback().await;
        bail!("migration aborted and rolled back: one or more table checksums mismatched");
    }

    if cfg.dry_run {
        tx.rollback().await?;
    } else {
        tx.commit().await?;
    }

    Ok(report)
}
