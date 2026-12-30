use anyhow::Result;
use clap::Parser;
use std::path::PathBuf;
use workspace_migrator::checksum::redact_db_url;
use workspace_migrator::{MigrationConfig, run_migration};

#[derive(Debug, Parser)]
#[command(
    name = "workspace-migrator",
    about = "Idempotent legacy DB migrator for BVDKKH Workspace (Message PG + Remote SQLite/PG -> PostgreSQL 17)"
)]
struct Cli {
    #[arg(long, env = "TARGET_DATABASE_URL")]
    target_pg_url: String,

    #[arg(long, env = "LEGACY_MESSAGE_DATABASE_URL")]
    message_pg_url: Option<String>,

    #[arg(long, env = "LEGACY_REMOTE_SQLITE_PATH")]
    remote_sqlite_path: Option<PathBuf>,

    #[arg(long, env = "LEGACY_REMOTE_DATABASE_URL")]
    remote_pg_url: Option<String>,

    #[arg(long, default_value_t = false)]
    dry_run: bool,

    #[arg(long, default_value_t = false)]
    skip_migrations: bool,

    #[arg(long)]
    report_json: Option<PathBuf>,

    #[arg(long, env = "ENVELOPE_MASTER_KEY_HEX")]
    envelope_master_key_hex: Option<String>,

    #[arg(long, env = "ENVELOPE_KEY_VERSION", default_value_t = 1)]
    envelope_key_version: u16,

    #[arg(long, env = "LEGACY_HOSPITAL_PASSWORD_SALT")]
    legacy_hospital_salt: Option<String>,
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::from_default_env())
        .init();

    let cli = Cli::parse();
    println!("Target PG: {}", redact_db_url(&cli.target_pg_url));
    if let Some(ref u) = cli.message_pg_url {
        println!("Message PG source: {}", redact_db_url(u));
    }
    if let Some(ref p) = cli.remote_sqlite_path {
        println!("Remote SQLite source: {}", p.display());
    }
    if let Some(ref u) = cli.remote_pg_url {
        println!("Remote PG source: {}", redact_db_url(u));
    }

    let report = run_migration(&MigrationConfig {
        target_pg_url: cli.target_pg_url,
        message_pg_url: cli.message_pg_url,
        remote_sqlite_path: cli.remote_sqlite_path,
        remote_pg_url: cli.remote_pg_url,
        dry_run: cli.dry_run,
        apply_migrations: !cli.skip_migrations,
        envelope_master_key_hex: cli.envelope_master_key_hex,
        envelope_key_version: cli.envelope_key_version,
        legacy_hospital_salt: cli.legacy_hospital_salt,
    })
    .await?;

    report.print_summary();
    if let Some(path) = cli.report_json {
        std::fs::write(&path, serde_json::to_string_pretty(&report)?)?;
        println!("JSON report written to {}", path.display());
    }
    Ok(())
}
