use crate::checksum::{
    canonical_sha256, is_forbidden_setting_key, is_safe_filename, is_valid_sha256,
    parse_legacy_timestamp,
};
use crate::report::{MigrationReport, TableMigrationReport};
use aes_gcm::{
    Aes256Gcm, Nonce,
    aead::{Aead, KeyInit},
};
use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use rand::RngCore;
use sha2::{Digest, Sha256};
use shared_protocol::auth::{POS_ADMIN_IT, POS_IT_TECH, POS_STAFF, POS_SUPER_ADMIN, Permission};
use sqlx::{PgPool, Postgres, Row, SqlitePool, Transaction};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

#[derive(Debug, Clone, Default)]
pub struct RemoteMigrateOptions {
    pub envelope_master_key_hex: Option<String>,
    pub envelope_key_version: u16,
    pub legacy_hospital_salt: Option<String>,
}

fn build_envelope_cipher(hex_key: Option<&str>) -> Result<Option<Aes256Gcm>> {
    let Some(raw) = hex_key.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let key_bytes = hex::decode(raw).context("invalid ENVELOPE_MASTER_KEY_HEX")?;
    if key_bytes.len() != 32 {
        anyhow::bail!("ENVELOPE_MASTER_KEY_HEX must decode to 32 bytes");
    }
    let cipher = Aes256Gcm::new_from_slice(&key_bytes)
        .map_err(|_| anyhow::anyhow!("failed to initialize AES-256-GCM cipher"))?;
    Ok(Some(cipher))
}

fn is_valid_migrated_password_hash(hash: &str) -> bool {
    let trimmed = hash.trim();
    if trimmed.starts_with("$argon2") {
        return trimmed.len() >= 32;
    }
    (trimmed.starts_with("$2a$") || trimmed.starts_with("$2b$") || trimmed.starts_with("$2y$"))
        && trimmed.len() >= 59
}

fn derive_legacy_hostname_password(hostname: &str, runtime_salt: &str) -> Option<String> {
    let clean_host = hostname
        .trim()
        .split('.')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_uppercase();
    if clean_host.is_empty() || runtime_salt.is_empty() {
        return None;
    }
    let input = format!("{clean_host}:{runtime_salt}");
    let digest = Sha256::digest(input.as_bytes());
    const CHARS: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
    let mut out = String::with_capacity(12);
    out.push_str("Bv@");
    for &b in &digest[..9] {
        out.push(CHARS[(b as usize) % CHARS.len()] as char);
    }
    Some(out)
}

fn parse_legacy_permissions(raw: &str) -> Vec<Permission> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let tokens: Vec<String> = if trimmed.starts_with('[') {
        serde_json::from_str::<Vec<String>>(trimmed).unwrap_or_default()
    } else {
        trimmed.split(',').map(|s| s.trim().to_string()).collect()
    };
    let mut set = HashSet::<Permission>::new();
    for tok in tokens {
        let low = tok.trim().to_ascii_lowercase();
        if low == "*" {
            return Permission::all();
        }
        if let Some(p) = Permission::from_str_opt(&low) {
            set.insert(p);
            continue;
        }
        if let Some(prefix) = low.strip_suffix(":*") {
            for candidate in Permission::all() {
                if candidate.as_str().starts_with(prefix) {
                    set.insert(candidate);
                }
            }
        }
    }
    let mut out: Vec<Permission> = set.into_iter().collect();
    out.sort_by_key(|p| p.as_str());
    out
}

async fn ensure_legacy_custom_position(
    tx: &mut Transaction<'_, Postgres>,
    perms: &[Permission],
) -> Result<Uuid> {
    let wire_list: Vec<&str> = perms.iter().map(|p| p.as_str()).collect();
    let perm_json = serde_json::to_value(&wire_list)?;
    let digest = Sha256::digest(serde_json::to_string(&wire_list)?.as_bytes());
    let suffix = hex::encode(&digest[..4]).to_ascii_uppercase();
    let code = format!("LEGACY_PERM_{suffix}");
    let pos_id = deterministic_legacy_uuid(&format!("position:{code}"));
    sqlx::query(
        r#"INSERT INTO positions (id, code, name, description, level, is_system, permissions, default_visibility_scope, default_visible_department_ids)
           VALUES ($1, $2, $3, 'Auto-created by workspace-migrator from legacy user permissions', 60, FALSE, $4, 'all_hospital', '[]'::jsonb)
           ON CONFLICT (code) DO UPDATE SET permissions = EXCLUDED.permissions"#,
    )
    .bind(pos_id)
    .bind(&code)
    .bind(format!("Quyền cũ Remote ({suffix})"))
    .bind(&perm_json)
    .execute(&mut **tx)
    .await?;
    let actual: Uuid = sqlx::query_scalar("SELECT id FROM positions WHERE code = $1")
        .bind(&code)
        .fetch_one(&mut **tx)
        .await?;
    Ok(actual)
}

fn extract_ip_from_device_row(row: &serde_json::Value) -> String {
    let direct = j_str(row, "ip_address").trim().to_string();
    if direct.parse::<std::net::IpAddr>().is_ok() {
        return direct;
    }
    let net = j_json_obj(row, "network_info");
    for key in ["ip_address", "ip", "ipv4"] {
        let candidate = j_str(&net, key).trim().to_string();
        if candidate.parse::<std::net::IpAddr>().is_ok() {
            return candidate;
        }
    }
    String::new()
}

use shared_protocol::crypto::normalize_vietnamese;

const LEGACY_NS: Uuid = Uuid::from_bytes([
    0x6b, 0xa7, 0xb8, 0x12, 0x9d, 0xad, 0x11, 0xd1, 0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
]);

fn deterministic_legacy_uuid(tag: &str) -> Uuid {
    let mut hasher = Sha256::new();
    hasher.update(LEGACY_NS.as_bytes());
    hasher.update(tag.as_bytes());
    let digest = hasher.finalize();
    let mut bytes = [0u8; 16];
    bytes.copy_from_slice(&digest[..16]);
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes)
}

/// Abstraction over legacy `bvdkkh-remote` source databases (SQLite or PostgreSQL).
pub enum RemoteSourcePool {
    Sqlite(SqlitePool),
    Postgres(PgPool),
}

impl RemoteSourcePool {
    async fn table_exists(&self, table: &str) -> Result<bool> {
        match self {
            Self::Sqlite(pool) => {
                let exists: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?",
                )
                .bind(table)
                .fetch_one(pool)
                .await?;
                Ok(exists > 0)
            }
            Self::Postgres(pool) => {
                let exists: bool = sqlx::query_scalar(
                    "SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = $1)",
                )
                .bind(table)
                .fetch_one(pool)
                .await?;
                Ok(exists)
            }
        }
    }

    async fn column_exists(&self, table: &str, col: &str) -> Result<bool> {
        match self {
            Self::Sqlite(pool) => {
                let sql = format!("PRAGMA table_info(\"{table}\")");
                let rows = sqlx::query(sqlx::AssertSqlSafe(sql.as_str()))
                    .fetch_all(pool)
                    .await?;
                Ok(rows.iter().any(|r| {
                    let name: String = r.get("name");
                    name.eq_ignore_ascii_case(col)
                }))
            }
            Self::Postgres(pool) => {
                let exists: bool = sqlx::query_scalar(
                    "SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2)",
                )
                .bind(table)
                .bind(col)
                .fetch_one(pool)
                .await?;
                Ok(exists)
            }
        }
    }

    async fn fetch_rows_json(&self, sql: &str) -> Result<Vec<serde_json::Value>> {
        match self {
            Self::Sqlite(pool) => {
                let wrapped = format!(
                    "SELECT json_object({}) AS row_json FROM ({sql})",
                    sqlite_column_projection(pool, sql).await?
                );
                let rows = sqlx::query(sqlx::AssertSqlSafe(wrapped.as_str()))
                    .fetch_all(pool)
                    .await?;
                let mut out = Vec::with_capacity(rows.len());
                for r in rows {
                    let raw: String = r.get("row_json");
                    out.push(serde_json::from_str(&raw)?);
                }
                Ok(out)
            }
            Self::Postgres(pool) => {
                let wrapped = format!("SELECT row_to_json(t)::text AS row_json FROM ({sql}) t");
                let rows = sqlx::query(sqlx::AssertSqlSafe(wrapped.as_str()))
                    .fetch_all(pool)
                    .await?;
                let mut out = Vec::with_capacity(rows.len());
                for r in rows {
                    let raw: String = r.get("row_json");
                    out.push(serde_json::from_str(&raw)?);
                }
                Ok(out)
            }
        }
    }
}

async fn sqlite_column_projection(pool: &SqlitePool, sql: &str) -> Result<String> {
    let table_name = sql
        .split_whitespace()
        .collect::<Vec<_>>()
        .windows(2)
        .find(|w| w[0].eq_ignore_ascii_case("FROM"))
        .map(|w| w[1].trim_matches(|c| c == '"' || c == '`'))
        .context("unable to determine table name for SQLite query")?;
    let pragma = format!("PRAGMA table_info(\"{table_name}\")");
    let rows = sqlx::query(sqlx::AssertSqlSafe(pragma.as_str()))
        .fetch_all(pool)
        .await?;
    let pairs: Vec<String> = rows
        .into_iter()
        .map(|r| {
            let name: String = r.get("name");
            format!("'{name}', \"{name}\"")
        })
        .collect();
    Ok(pairs.join(", "))
}

fn j_str(v: &serde_json::Value, key: &str) -> String {
    match v.get(key) {
        Some(serde_json::Value::String(s)) => s.clone(),
        Some(serde_json::Value::Number(n)) => n.to_string(),
        Some(serde_json::Value::Bool(b)) => b.to_string(),
        _ => String::new(),
    }
}

fn j_i64(v: &serde_json::Value, key: &str) -> i64 {
    match v.get(key) {
        Some(serde_json::Value::Number(n)) => n.as_i64().unwrap_or(0),
        Some(serde_json::Value::String(s)) => s.trim().parse::<i64>().unwrap_or(0),
        Some(serde_json::Value::Bool(b)) => i64::from(*b),
        _ => 0,
    }
}

fn j_f64(v: &serde_json::Value, key: &str, default: f64) -> f64 {
    match v.get(key) {
        Some(serde_json::Value::Number(n)) => n.as_f64().unwrap_or(default),
        Some(serde_json::Value::String(s)) => s.trim().parse::<f64>().unwrap_or(default),
        _ => default,
    }
}

fn j_bool(v: &serde_json::Value, key: &str) -> bool {
    match v.get(key) {
        Some(serde_json::Value::Bool(b)) => *b,
        Some(serde_json::Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
        Some(serde_json::Value::String(s)) => {
            matches!(
                s.trim().to_ascii_lowercase().as_str(),
                "1" | "true" | "t" | "yes"
            )
        }
        _ => false,
    }
}

fn j_ts(v: &serde_json::Value, key: &str) -> Option<DateTime<Utc>> {
    match v.get(key) {
        Some(serde_json::Value::String(s)) => parse_legacy_timestamp(s),
        Some(serde_json::Value::Number(n)) => n
            .as_i64()
            .and_then(|ep| parse_legacy_timestamp(&ep.to_string())),
        _ => None,
    }
}

fn j_json_obj(v: &serde_json::Value, key: &str) -> serde_json::Value {
    match v.get(key) {
        Some(serde_json::Value::Object(m)) => serde_json::Value::Object(m.clone()),
        Some(serde_json::Value::String(s)) if !s.trim().is_empty() => {
            serde_json::from_str(s).unwrap_or_else(|_| serde_json::json!({}))
        }
        _ => serde_json::json!({}),
    }
}

fn push_check(
    report: &mut MigrationReport,
    table: &str,
    src_rows: Vec<String>,
    skipped_rows: usize,
    dst_rows: Vec<String>,
) {
    let source_rows = src_rows.len();
    let target_rows_checked = dst_rows.len();
    let source_checksum = canonical_sha256(src_rows);
    let target_checksum = canonical_sha256(dst_rows);
    let checksum_match = source_rows == target_rows_checked && source_checksum == target_checksum;
    report.push_table(TableMigrationReport {
        source: "remote".to_string(),
        table: table.to_string(),
        source_rows,
        skipped_rows,
        target_rows_checked,
        source_checksum,
        target_checksum,
        checksum_match,
    });
}

async fn sync_bigserial(tx: &mut Transaction<'_, Postgres>, table: &str) -> Result<()> {
    let sql = format!(
        "SELECT setval(pg_get_serial_sequence('{table}', 'id'), COALESCE((SELECT MAX(id) FROM {table}), 1), (SELECT COUNT(*) > 0 FROM {table}))"
    );
    sqlx::query(sqlx::AssertSqlSafe(sql.as_str()))
        .execute(&mut **tx)
        .await?;
    Ok(())
}

/// Migrates `bvdkkh-remote` (SQLite or PostgreSQL) tables idempotently into target PG 17 inside `tx`.
pub async fn migrate_remote(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    opts: &RemoteMigrateOptions,
) -> Result<()> {
    let user_map = if src.table_exists("user").await? {
        migrate_legacy_users(src, tx, report).await?
    } else {
        HashMap::new()
    };

    if src.table_exists("device").await? {
        migrate_devices(src, tx, report, opts).await?;
    }
    if src.table_exists("device_group").await? {
        migrate_device_groups(src, tx, report, &user_map).await?;
    }
    if src.table_exists("device_group_device").await? {
        migrate_device_group_members(src, tx, report).await?;
    }
    if src.table_exists("device_admin_access").await? {
        migrate_device_admin_access(src, tx, report, &user_map).await?;
    }
    if src.table_exists("wallpaper_configs").await? {
        migrate_wallpaper(src, tx, report).await?;
    }
    if src.table_exists("support_ticket").await? {
        migrate_support_tickets(src, tx, report).await?;
    }
    if src.table_exists("support_tv_token").await? {
        migrate_support_tv_tokens(src, tx, report).await?;
    }
    if src.table_exists("it_duty_settings").await? {
        migrate_it_duty_settings(src, tx, report).await?;
    }
    if src.table_exists("it_duty_shift").await? {
        migrate_it_duty_shifts(src, tx, report, &user_map).await?;
    }
    if src.table_exists("packages").await? {
        migrate_packages(src, tx, report).await?;
    }
    if src.table_exists("manual_task").await? {
        migrate_manual_tasks(src, tx, report, &user_map).await?;
    }
    if src.table_exists("manual_task_attachment").await? {
        migrate_manual_task_attachments(src, tx, report).await?;
    }
    if src.table_exists("manual_task_daily_sequence").await? {
        migrate_manual_task_daily_sequences(src, tx, report).await?;
    }
    if src.table_exists("manual_task_assignee").await? {
        migrate_manual_task_assignees(src, tx, report, &user_map).await?;
    }
    if src.table_exists("system_settings").await? {
        migrate_system_settings(src, tx, report).await?;
    }
    Ok(())
}

async fn ensure_legacy_dept(tx: &mut Transaction<'_, Postgres>) -> Result<Uuid> {
    let dept_id = deterministic_legacy_uuid("dept:LEGACY_REMOTE_IT");
    sqlx::query(
        r#"INSERT INTO departments (id, parent_id, code, name, sort_order, unit_type, description, is_active)
           VALUES ($1, NULL, 'LEGACY_REMOTE_IT', 'CNTT (Di tru tu Remote cu)', 999, 'phong', 'Auto-created by workspace-migrator for unmatched legacy accounts', TRUE)
           ON CONFLICT (code) DO NOTHING"#,
    )
    .bind(dept_id)
    .execute(&mut **tx)
    .await?;
    let actual: Uuid =
        sqlx::query_scalar("SELECT id FROM departments WHERE code = 'LEGACY_REMOTE_IT'")
            .fetch_one(&mut **tx)
            .await?;
    Ok(actual)
}

async fn migrate_legacy_users(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<HashMap<i64, Uuid>> {
    let rows = src.fetch_rows_json("SELECT * FROM \"user\"").await?;
    let mut existing_by_code = HashMap::<String, Uuid>::new();
    let mut existing_by_name = HashMap::<String, Uuid>::new();
    let existing = sqlx::query("SELECT id, employee_code, full_name_normalized FROM users")
        .fetch_all(&mut **tx)
        .await?;
    for r in existing {
        let id: Uuid = r.get("id");
        let code: String = r.get("employee_code");
        let norm: String = r.get("full_name_normalized");
        existing_by_code.insert(code.to_ascii_lowercase(), id);
        existing_by_name.insert(norm, id);
    }

    let mut map = HashMap::new();
    let mut fallback_dept: Option<Uuid> = None;
    let mut src_hashes = Vec::new();
    let mut checked_ids = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let legacy_id = j_i64(&row, "id");
        let username = j_str(&row, "username").trim().to_string();
        if username.is_empty() {
            skipped += 1;
            continue;
        }
        let name = {
            let n = j_str(&row, "name").trim().to_string();
            if n.is_empty() { username.clone() } else { n }
        };
        let norm = normalize_vietnamese(&name);
        let key_code = username.to_ascii_lowercase();

        let target_id = if let Some(&id) = existing_by_code.get(&key_code) {
            id
        } else if let Some(&id) = existing_by_name.get(&norm) {
            id
        } else {
            let dept_id = match fallback_dept {
                Some(d) => d,
                None => {
                    let d = ensure_legacy_dept(tx).await?;
                    fallback_dept = Some(d);
                    d
                }
            };
            let new_id = deterministic_legacy_uuid(&format!("user:{key_code}"));
            let employee_code = username.trim().to_uppercase();
            let raw_username_lower = username.trim().to_ascii_lowercase();
            let is_super = j_bool(&row, "is_super_admin")
                || matches!(raw_username_lower.as_str(), "admin" | "root" | "admin001")
                || legacy_id == 1;
            let is_admin = is_super || j_bool(&row, "is_admin");
            let role = if is_admin { "admin" } else { "staff" };
            let custom_perms = if is_admin {
                Vec::new()
            } else {
                parse_legacy_permissions(&j_str(&row, "permissions"))
            };
            let pos_id = if is_super {
                POS_SUPER_ADMIN
            } else if is_admin {
                POS_ADMIN_IT
            } else if !custom_perms.is_empty() {
                ensure_legacy_custom_position(tx, &custom_perms).await?
            } else if j_bool(&row, "it_duty_eligible") {
                POS_IT_TECH
            } else {
                POS_STAFF
            };

            let raw_pw_hash = j_str(&row, "password").trim().to_string();
            let valid_pw_hash = if is_valid_migrated_password_hash(&raw_pw_hash) {
                Some(raw_pw_hash)
            } else {
                None
            };
            let legacy_status = row
                .get("status")
                .map(|v| match v {
                    serde_json::Value::Number(n) => n.as_i64().unwrap_or(1),
                    serde_json::Value::String(s) => s.trim().parse::<i64>().unwrap_or(1),
                    _ => 1,
                })
                .unwrap_or(1);
            let (target_status, must_change) = if legacy_status == 0 {
                ("suspended", valid_pw_hash.is_none())
            } else if valid_pw_hash.is_some() {
                ("active", false)
            } else {
                ("pending_activation", true)
            };

            sqlx::query(
                r#"INSERT INTO users (id, employee_code, password_hash, full_name, full_name_normalized, title, department_id, role, status, totp_enabled, must_change_password, position_id)
                   VALUES ($1, $2, $3, $4, $5, 'KTV CNTT', $6, $7, $8, FALSE, $9, $10)
                   ON CONFLICT (employee_code) DO NOTHING"#,
            )
            .bind(new_id)
            .bind(&employee_code)
            .bind(&valid_pw_hash)
            .bind(&name)
            .bind(&norm)
            .bind(dept_id)
            .bind(role)
            .bind(target_status)
            .bind(must_change)
            .bind(pos_id)
            .execute(&mut **tx)
            .await?;

            let actual_id: Uuid =
                sqlx::query_scalar("SELECT id FROM users WHERE LOWER(employee_code) = LOWER($1)")
                    .bind(&username)
                    .fetch_one(&mut **tx)
                    .await?;
            existing_by_code.insert(key_code, actual_id);
            actual_id
        };

        map.insert(legacy_id, target_id);
        checked_ids.push(target_id);
        src_hashes.push(format!("{target_id}"));
    }

    checked_ids.sort();
    checked_ids.dedup();
    src_hashes.sort();
    src_hashes.dedup();

    let dst_rows = sqlx::query("SELECT id FROM users WHERE id = ANY($1)")
        .bind(&checked_ids)
        .fetch_all(&mut **tx)
        .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| format!("{}", r.get::<Uuid, _>("id")))
        .collect();
    push_check(report, "user_mapping", src_hashes, skipped, dst_hashes);
    Ok(map)
}

async fn migrate_devices(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    opts: &RemoteMigrateOptions,
) -> Result<()> {
    let cipher = build_envelope_cipher(opts.envelope_master_key_hex.as_deref())?;
    let runtime_salt = opts
        .legacy_hospital_salt
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let mut peer_passwords = HashMap::<String, String>::new();
    if src.table_exists("peer").await? {
        let peer_rows = src.fetch_rows_json("SELECT * FROM peer").await?;
        for prow in peer_rows {
            let pcode = j_str(&prow, "device_code").trim().to_string();
            let ppw = j_str(&prow, "password").trim().to_string();
            if !pcode.is_empty() && !ppw.is_empty() && ppw != "Bvdkkh@2026" {
                peer_passwords.entry(pcode).or_insert(ppw);
            }
        }
    }

    let has_device_code = src.column_exists("device", "device_code").await?;
    let rows = src.fetch_rows_json("SELECT * FROM device").await?;
    let mut codes = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let code = if has_device_code {
            j_str(&row, "device_code")
        } else {
            j_str(&row, "rustdesk_id")
        }
        .trim()
        .to_string();
        if code.is_empty() || code.len() > 32 {
            skipped += 1;
            report.warn(format!("Skipped legacy device with invalid code: '{code}'"));
            continue;
        }
        let machine_guid = j_str(&row, "uuid");
        let hostname = j_str(&row, "hostname");
        let os = j_str(&row, "os");
        let cpu = j_str(&row, "cpu");
        let memory = j_str(&row, "memory");
        let username = j_str(&row, "username");
        let version = j_str(&row, "version");
        let ip_address = extract_ip_from_device_row(&row);
        let note = j_str(&row, "note");
        let disabled = j_bool(&row, "disabled");
        let is_online = j_bool(&row, "is_online");
        let conns = j_i64(&row, "conns") as i32;
        let is_vip = j_bool(&row, "is_vip");
        let hw = j_json_obj(&row, "hardware_info");
        let net = j_json_obj(&row, "network_info");
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        let updated_at = j_ts(&row, "updated_at").unwrap_or(created_at);

        let candidate_pw = peer_passwords
            .get(&code)
            .cloned()
            .or_else(|| runtime_salt.and_then(|s| derive_legacy_hostname_password(&hostname, s)));
        let (pw_ct, pw_nonce, pw_kv, pw_ts) = match (candidate_pw, cipher.as_ref()) {
            (Some(pw), Some(c)) => {
                let mut nonce_bytes = [0u8; 12];
                rand::thread_rng().fill_bytes(&mut nonce_bytes);
                let ct = c
                    .encrypt(Nonce::from_slice(&nonce_bytes), pw.as_bytes())
                    .map_err(|_| anyhow::anyhow!("envelope encrypt failed for device {code}"))?;
                (
                    Some(ct),
                    Some(nonce_bytes.to_vec()),
                    Some(opts.envelope_key_version.max(1) as i16),
                    Some(Utc::now()),
                )
            }
            _ => (None, None, None, None),
        };

        sqlx::query(
            r#"INSERT INTO devices (
                device_code, machine_guid, hostname, os, cpu, memory, username, agent_version, protocol_version,
                ip_address, note, hardware_info, network_info, disabled, is_online, conns, is_vip,
                managed_password_ciphertext, managed_password_nonce, managed_password_key_version, managed_password_updated_at,
                created_at, updated_at
            ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'v2-workspace',$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22)
               ON CONFLICT (device_code) DO UPDATE SET
                   ip_address = COALESCE(NULLIF(devices.ip_address, ''), EXCLUDED.ip_address),
                   managed_password_ciphertext = COALESCE(devices.managed_password_ciphertext, EXCLUDED.managed_password_ciphertext),
                   managed_password_nonce = COALESCE(devices.managed_password_nonce, EXCLUDED.managed_password_nonce),
                   managed_password_key_version = COALESCE(devices.managed_password_key_version, EXCLUDED.managed_password_key_version),
                   managed_password_updated_at = COALESCE(devices.managed_password_updated_at, EXCLUDED.managed_password_updated_at)"#,
        )
        .bind(&code)
        .bind(&machine_guid)
        .bind(&hostname)
        .bind(&os)
        .bind(&cpu)
        .bind(&memory)
        .bind(&username)
        .bind(&version)
        .bind(&ip_address)
        .bind(&note)
        .bind(&hw)
        .bind(&net)
        .bind(disabled)
        .bind(is_online)
        .bind(conns)
        .bind(is_vip)
        .bind(pw_ct)
        .bind(pw_nonce)
        .bind(pw_kv)
        .bind(pw_ts)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;

        codes.push(code.clone());
        src_hashes.push(format!("{code}|{hostname}|{is_vip}|{disabled}"));
    }

    let dst_rows = sqlx::query(
        "SELECT device_code, hostname, is_vip, disabled FROM devices WHERE device_code = ANY($1)",
    )
    .bind(&codes)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<String, _>("device_code"),
                r.get::<String, _>("hostname"),
                r.get::<bool, _>("is_vip"),
                r.get::<bool, _>("disabled")
            )
        })
        .collect();
    push_check(report, "devices", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_device_groups(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    user_map: &HashMap<i64, Uuid>,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM device_group").await?;
    let mut guids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let guid = j_str(&row, "guid").trim().to_string();
        let name = j_str(&row, "name").trim().to_string();
        if guid.is_empty() || name.is_empty() {
            skipped += 1;
            continue;
        }
        let owner = user_map.get(&j_i64(&row, "owner_id")).copied();
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        let updated_at = j_ts(&row, "updated_at").unwrap_or(created_at);

        sqlx::query(
            "INSERT INTO device_groups (guid, name, owner_user_id, created_at, updated_at) VALUES ($1,$2,$3,$4,$5) ON CONFLICT (guid) DO NOTHING",
        )
        .bind(&guid)
        .bind(&name)
        .bind(owner)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;
        guids.push(guid.clone());
        src_hashes.push(format!("{guid}|{name}"));
    }

    let dst_rows = sqlx::query("SELECT guid, name FROM device_groups WHERE guid = ANY($1)")
        .bind(&guids)
        .fetch_all(&mut **tx)
        .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}",
                r.get::<String, _>("guid"),
                r.get::<String, _>("name")
            )
        })
        .collect();
    push_check(report, "device_groups", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_device_group_members(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM device_group_device")
        .await?;
    let valid_groups: HashSet<String> = sqlx::query_scalar("SELECT guid FROM device_groups")
        .fetch_all(&mut **tx)
        .await?
        .into_iter()
        .collect();
    let valid_devices: HashSet<String> = sqlx::query_scalar("SELECT device_code FROM devices")
        .fetch_all(&mut **tx)
        .await?
        .into_iter()
        .collect();

    let mut pairs = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;
    for row in rows {
        let g = j_str(&row, "group_guid").trim().to_string();
        let d = j_str(&row, "device_code").trim().to_string();
        if !valid_groups.contains(&g) || !valid_devices.contains(&d) {
            skipped += 1;
            continue;
        }
        sqlx::query(
            "INSERT INTO device_group_members (group_guid, device_code) VALUES ($1,$2) ON CONFLICT DO NOTHING",
        )
        .bind(&g)
        .bind(&d)
        .execute(&mut **tx)
        .await?;
        pairs.push((g.clone(), d.clone()));
        src_hashes.push(format!("{g}|{d}"));
    }

    let mut dst_hashes = Vec::new();
    for (g, d) in pairs {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM device_group_members WHERE group_guid=$1 AND device_code=$2)",
        )
        .bind(&g)
        .bind(&d)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{g}|{d}"));
        }
    }
    push_check(
        report,
        "device_group_members",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_device_admin_access(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    user_map: &HashMap<i64, Uuid>,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM device_admin_access")
        .await?;
    let valid_devices: HashSet<String> = sqlx::query_scalar("SELECT device_code FROM devices")
        .fetch_all(&mut **tx)
        .await?
        .into_iter()
        .collect();
    let mut pairs = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let code = j_str(&row, "device_code").trim().to_string();
        let Some(&uid) = user_map.get(&j_i64(&row, "user_id")) else {
            skipped += 1;
            continue;
        };
        if !valid_devices.contains(&code) {
            skipped += 1;
            continue;
        }
        sqlx::query(
            "INSERT INTO device_admin_access (device_code, user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",
        )
        .bind(&code)
        .bind(uid)
        .execute(&mut **tx)
        .await?;
        pairs.push((code.clone(), uid));
        src_hashes.push(format!("{code}|{uid}"));
    }

    let mut dst_hashes = Vec::new();
    for (code, uid) in pairs {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM device_admin_access WHERE device_code=$1 AND user_id=$2)",
        )
        .bind(&code)
        .bind(uid)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{code}|{uid}"));
        }
    }
    push_check(
        report,
        "device_admin_access",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_wallpaper(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM wallpaper_configs")
        .await?;
    let Some(row) = rows.first() else {
        return Ok(());
    };
    let raw_url = j_str(row, "image_url");
    // Strip external/public Internet URLs; force relative LAN path.
    let safe_url = if raw_url.starts_with('/') && !raw_url.starts_with("//") {
        raw_url
    } else {
        if !raw_url.is_empty() {
            report.warn(format!(
                "Sanitized external wallpaper image_url '{raw_url}' -> '/api/wallpaper/image'"
            ));
        }
        "/api/wallpaper/image".to_string()
    };
    let file_path = j_str(row, "file_path");
    let file_hash = j_str(row, "file_hash");
    let width = j_i64(row, "image_width").max(1) as i32;
    let height = j_i64(row, "image_height").max(1) as i32;
    let pos_x = j_f64(row, "pos_x", 760.0);
    let pos_y = j_f64(row, "pos_y", 101.0);
    let max_width = j_f64(row, "max_width", 265.0);
    let font_size = j_f64(row, "font_size", 32.0);
    let text_color = {
        let c = j_str(row, "text_color");
        if c.is_empty() {
            "#296AC4".to_string()
        } else {
            c
        }
    };

    sqlx::query(
        r#"INSERT INTO wallpaper_configs (id, image_url, file_path, file_hash, image_width, image_height, pos_x, pos_y, max_width, font_size, text_color, updated_at)
           VALUES (1,$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,NOW())
           ON CONFLICT (id) DO UPDATE SET
               image_url=EXCLUDED.image_url, file_path=EXCLUDED.file_path, file_hash=EXCLUDED.file_hash,
               image_width=EXCLUDED.image_width, image_height=EXCLUDED.image_height,
               pos_x=EXCLUDED.pos_x, pos_y=EXCLUDED.pos_y, max_width=EXCLUDED.max_width,
               font_size=EXCLUDED.font_size, text_color=EXCLUDED.text_color, updated_at=NOW()"#,
    )
    .bind(&safe_url)
    .bind(&file_path)
    .bind(&file_hash)
    .bind(width)
    .bind(height)
    .bind(pos_x)
    .bind(pos_y)
    .bind(max_width)
    .bind(font_size)
    .bind(&text_color)
    .execute(&mut **tx)
    .await?;

    let dst =
        sqlx::query("SELECT image_url, file_hash, text_color FROM wallpaper_configs WHERE id = 1")
            .fetch_one(&mut **tx)
            .await?;
    push_check(
        report,
        "wallpaper_configs",
        vec![format!("1|{safe_url}|{file_hash}|{text_color}")],
        0,
        vec![format!(
            "1|{}|{}|{}",
            dst.get::<String, _>("image_url"),
            dst.get::<String, _>("file_hash"),
            dst.get::<String, _>("text_color")
        )],
    );
    Ok(())
}

async fn migrate_support_tickets(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM support_ticket").await?;
    let mut ids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let id = j_i64(&row, "id");
        let code = j_str(&row, "device_id").trim().to_string();
        let desc = j_str(&row, "description");
        if id <= 0 || code.is_empty() || code.len() > 32 || desc.is_empty() {
            skipped += 1;
            continue;
        }
        let priority = if j_str(&row, "priority").eq_ignore_ascii_case("urgent") {
            "urgent"
        } else {
            "normal"
        };
        let status = match j_str(&row, "status").to_ascii_lowercase().as_str() {
            "open" | "assigned" | "in_progress" | "resolved" | "closed" => {
                j_str(&row, "status").to_ascii_lowercase()
            }
            _ => "open".to_string(),
        };
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        let updated_at = j_ts(&row, "updated_at").unwrap_or(created_at);

        sqlx::query(
            r#"INSERT INTO support_tickets (id, device_code, hostname, username, ip_address, os, category, priority, description, contact_name, contact_phone, logs, status, assigned_admin, assigned_at, session_id, started_at, ended_at, duration_seconds, resolution_note, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&code)
        .bind(j_str(&row, "hostname"))
        .bind(j_str(&row, "username"))
        .bind(j_str(&row, "ip_address"))
        .bind(j_str(&row, "os"))
        .bind(j_str(&row, "category"))
        .bind(priority)
        .bind(&desc)
        .bind(j_str(&row, "contact_name"))
        .bind(j_str(&row, "contact_phone"))
        .bind(j_str(&row, "logs"))
        .bind(&status)
        .bind(j_str(&row, "assigned_admin"))
        .bind(j_ts(&row, "assigned_at"))
        .bind(j_str(&row, "session_id"))
        .bind(j_ts(&row, "started_at"))
        .bind(j_ts(&row, "ended_at"))
        .bind(j_i64(&row, "duration_seconds").max(0) as i32)
        .bind(j_str(&row, "resolution_note"))
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!("{id}|{code}|{priority}|{status}"));
    }
    sync_bigserial(tx, "support_tickets").await?;

    let dst_rows = sqlx::query(
        "SELECT id, device_code, priority, status FROM support_tickets WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<i64, _>("id"),
                r.get::<String, _>("device_code"),
                r.get::<String, _>("priority"),
                r.get::<String, _>("status")
            )
        })
        .collect();
    push_check(report, "support_tickets", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_support_tv_tokens(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM support_tv_token")
        .await?;
    let mut hashes = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let name = j_str(&row, "name");
        let tok_hash = j_str(&row, "token_hash").trim().to_ascii_lowercase();
        if !is_valid_sha256(&tok_hash) {
            skipped += 1;
            continue;
        }
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        sqlx::query(
            "INSERT INTO support_tv_tokens (name, token_hash, created_at, last_used_at) VALUES ($1,$2,$3,$4) ON CONFLICT (token_hash) DO NOTHING",
        )
        .bind(&name)
        .bind(&tok_hash)
        .bind(created_at)
        .bind(j_ts(&row, "last_used_at"))
        .execute(&mut **tx)
        .await?;
        hashes.push(tok_hash.clone());
        src_hashes.push(format!("{name}|{tok_hash}"));
    }

    let dst_rows =
        sqlx::query("SELECT name, token_hash FROM support_tv_tokens WHERE token_hash = ANY($1)")
            .bind(&hashes)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}",
                r.get::<String, _>("name"),
                r.get::<String, _>("token_hash").trim()
            )
        })
        .collect();
    push_check(report, "support_tv_tokens", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_it_duty_settings(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM it_duty_settings")
        .await?;
    let Some(row) = rows.first() else {
        return Ok(());
    };
    let shift_start = {
        let s = j_str(row, "shift_start");
        if s.len() == 5 { s } else { "07:30".to_string() }
    };
    let limit = j_i64(row, "completed_limit").max(1) as i32;
    let tv_hash = j_str(row, "tv_token_hash");
    sqlx::query(
        r#"INSERT INTO it_duty_settings (id, shift_start, completed_limit, tv_token_hash, updated_at)
           VALUES (1,$1,$2,$3,NOW())
           ON CONFLICT (id) DO UPDATE SET shift_start=EXCLUDED.shift_start, completed_limit=EXCLUDED.completed_limit, tv_token_hash=EXCLUDED.tv_token_hash, updated_at=NOW()"#,
    )
    .bind(&shift_start)
    .bind(limit)
    .bind(&tv_hash)
    .execute(&mut **tx)
    .await?;

    let dst = sqlx::query("SELECT shift_start, completed_limit FROM it_duty_settings WHERE id = 1")
        .fetch_one(&mut **tx)
        .await?;
    push_check(
        report,
        "it_duty_settings",
        vec![format!("1|{shift_start}|{limit}")],
        0,
        vec![format!(
            "1|{}|{}",
            dst.get::<String, _>("shift_start"),
            dst.get::<i32, _>("completed_limit")
        )],
    );
    Ok(())
}

async fn migrate_it_duty_shifts(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    user_map: &HashMap<i64, Uuid>,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM it_duty_shift").await?;
    let mut ids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let id = j_i64(&row, "id");
        let Some(&uid) = user_map.get(&j_i64(&row, "user_id")) else {
            skipped += 1;
            continue;
        };
        let (Some(starts_at), Some(ends_at)) = (j_ts(&row, "starts_at"), j_ts(&row, "ends_at"))
        else {
            skipped += 1;
            continue;
        };
        if ends_at <= starts_at || id <= 0 {
            skipped += 1;
            continue;
        }
        let comp = j_str(&row, "compensatory_date");
        sqlx::query(
            "INSERT INTO it_duty_shifts (id, user_id, starts_at, ends_at, compensatory_date) VALUES ($1,$2,$3,$4,$5) ON CONFLICT (id) DO NOTHING",
        )
        .bind(id)
        .bind(uid)
        .bind(starts_at)
        .bind(ends_at)
        .bind(&comp)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!(
            "{id}|{uid}|{}|{}",
            starts_at.timestamp(),
            ends_at.timestamp()
        ));
    }
    sync_bigserial(tx, "it_duty_shifts").await?;

    let dst_rows = sqlx::query(
        "SELECT id, user_id, starts_at, ends_at FROM it_duty_shifts WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<i64, _>("id"),
                r.get::<Uuid, _>("user_id"),
                r.get::<DateTime<Utc>, _>("starts_at").timestamp(),
                r.get::<DateTime<Utc>, _>("ends_at").timestamp()
            )
        })
        .collect();
    push_check(report, "it_duty_shifts", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_packages(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM packages").await?;
    let mut ids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let id = j_i64(&row, "id");
        let file_name = j_str(&row, "file_name");
        let sha256 = j_str(&row, "sha256").trim().to_ascii_lowercase();
        if id <= 0 || !is_safe_filename(&file_name) || !is_valid_sha256(&sha256) {
            skipped += 1;
            report.warn(format!(
                "Skipped legacy package id={id} file='{file_name}' (failed filename/sha256 guard)"
            ));
            continue;
        }
        let name = j_str(&row, "name");
        let version = j_str(&row, "version");
        let file_path = j_str(&row, "file_path");
        let file_size = j_i64(&row, "file_size").max(0);
        let os = {
            let s = j_str(&row, "os");
            if s.is_empty() {
                "windows".to_string()
            } else {
                s
            }
        };
        let arch = {
            let s = j_str(&row, "architecture");
            if s.is_empty() { "x64".to_string() } else { s }
        };
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        let updated_at = j_ts(&row, "updated_at").unwrap_or(created_at);

        sqlx::query(
            r#"INSERT INTO deployment_packages (id, name, version, file_name, file_path, file_size, sha256, os, architecture, install_command, uninstall_command, description, is_active, pre_check_reg_key, pre_check_reg_value, pre_check_reg_type, pre_check_reg_compare, pre_check_reg_expected, sample_path, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&name)
        .bind(&version)
        .bind(&file_name)
        .bind(&file_path)
        .bind(file_size)
        .bind(&sha256)
        .bind(&os)
        .bind(&arch)
        .bind(j_str(&row, "install_command"))
        .bind(j_str(&row, "uninstall_command"))
        .bind(j_str(&row, "description"))
        .bind(j_bool(&row, "is_active"))
        .bind(j_str(&row, "pre_check_reg_key"))
        .bind(j_str(&row, "pre_check_reg_value"))
        .bind(j_str(&row, "pre_check_reg_type"))
        .bind(j_str(&row, "pre_check_reg_compare"))
        .bind(j_str(&row, "pre_check_reg_expected"))
        .bind(j_str(&row, "sample_path"))
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!("{id}|{file_name}|{sha256}"));
    }
    sync_bigserial(tx, "deployment_packages").await?;

    let dst_rows =
        sqlx::query("SELECT id, file_name, sha256 FROM deployment_packages WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}",
                r.get::<i64, _>("id"),
                r.get::<String, _>("file_name"),
                r.get::<String, _>("sha256").trim()
            )
        })
        .collect();
    push_check(
        report,
        "deployment_packages",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_manual_tasks(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    user_map: &HashMap<i64, Uuid>,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM manual_task").await?;
    let mut ids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let id = j_i64(&row, "id");
        let title = j_str(&row, "title");
        if id <= 0 || title.trim().is_empty() {
            skipped += 1;
            continue;
        }
        let status = {
            let s = j_str(&row, "status");
            if s.is_empty() { "open".to_string() } else { s }
        };
        let priority = {
            let p = j_str(&row, "priority");
            if p.is_empty() {
                "normal".to_string()
            } else {
                p
            }
        };
        let assignee = user_map.get(&j_i64(&row, "assignee_id")).copied();
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);

        sqlx::query(
            r#"INSERT INTO manual_tasks (id, title, description, status, priority, assignee_user_id, due_at, daily_sequence, started_at, ended_at, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$11)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&title)
        .bind(j_str(&row, "description"))
        .bind(&status)
        .bind(&priority)
        .bind(assignee)
        .bind(j_ts(&row, "due_at"))
        .bind(j_i64(&row, "daily_sequence") as i32)
        .bind(j_ts(&row, "started_at"))
        .bind(j_ts(&row, "ended_at"))
        .bind(created_at)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!("{id}|{title}|{status}"));
    }
    sync_bigserial(tx, "manual_tasks").await?;

    let dst_rows = sqlx::query("SELECT id, title, status FROM manual_tasks WHERE id = ANY($1)")
        .bind(&ids)
        .fetch_all(&mut **tx)
        .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}",
                r.get::<i64, _>("id"),
                r.get::<String, _>("title"),
                r.get::<String, _>("status")
            )
        })
        .collect();
    push_check(report, "manual_tasks", src_hashes, skipped, dst_hashes);
    Ok(())
}

async fn migrate_manual_task_attachments(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM manual_task_attachment")
        .await?;
    let valid_tasks: HashSet<i64> = sqlx::query_scalar("SELECT id FROM manual_tasks")
        .fetch_all(&mut **tx)
        .await?
        .into_iter()
        .collect();
    let mut ids = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let id = j_i64(&row, "id");
        let task_id = j_i64(&row, "task_id");
        let file_name = j_str(&row, "file_name");
        let disk_name = j_str(&row, "disk_name");
        if id <= 0
            || !valid_tasks.contains(&task_id)
            || (!file_name.is_empty() && !is_safe_filename(&file_name))
            || (!disk_name.is_empty() && !is_safe_filename(&disk_name))
        {
            skipped += 1;
            continue;
        }
        let kind = j_str(&row, "kind");
        let value = j_str(&row, "value");
        let created_at = j_ts(&row, "created_at").unwrap_or_else(Utc::now);
        sqlx::query(
            "INSERT INTO manual_task_attachments (id, task_id, kind, value, file_name, disk_name, created_at) VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (id) DO NOTHING",
        )
        .bind(id)
        .bind(task_id)
        .bind(&kind)
        .bind(&value)
        .bind(&file_name)
        .bind(&disk_name)
        .bind(created_at)
        .execute(&mut **tx)
        .await?;
        ids.push(id);
        src_hashes.push(format!("{id}|{task_id}|{kind}|{file_name}"));
    }
    sync_bigserial(tx, "manual_task_attachments").await?;

    let dst_rows = sqlx::query(
        "SELECT id, task_id, kind, file_name FROM manual_task_attachments WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<i64, _>("id"),
                r.get::<i64, _>("task_id"),
                r.get::<String, _>("kind"),
                r.get::<String, _>("file_name")
            )
        })
        .collect();
    push_check(
        report,
        "manual_task_attachments",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_manual_task_daily_sequences(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM manual_task_daily_sequence")
        .await?;
    let mut days = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;
    for row in rows {
        let day = j_str(&row, "day").trim().to_string();
        if day.len() != 8 {
            skipped += 1;
            continue;
        }
        let seq = j_i64(&row, "sequence") as i32;
        sqlx::query(
            "INSERT INTO manual_task_daily_sequences (day, sequence) VALUES ($1,$2) ON CONFLICT (day) DO NOTHING",
        )
        .bind(&day)
        .bind(seq)
        .execute(&mut **tx)
        .await?;
        days.push(day.clone());
        src_hashes.push(format!("{day}|{seq}"));
    }
    let dst_rows =
        sqlx::query("SELECT day, sequence FROM manual_task_daily_sequences WHERE day = ANY($1)")
            .bind(&days)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}",
                r.get::<String, _>("day").trim(),
                r.get::<i32, _>("sequence")
            )
        })
        .collect();
    push_check(
        report,
        "manual_task_daily_sequences",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_manual_task_assignees(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
    user_map: &HashMap<i64, Uuid>,
) -> Result<()> {
    let rows = src
        .fetch_rows_json("SELECT * FROM manual_task_assignee")
        .await?;
    let valid_tasks: HashSet<i64> = sqlx::query_scalar("SELECT id FROM manual_tasks")
        .fetch_all(&mut **tx)
        .await?
        .into_iter()
        .collect();
    let mut pairs = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let task_id = j_i64(&row, "task_id");
        let Some(&uid) = user_map.get(&j_i64(&row, "user_id")) else {
            skipped += 1;
            continue;
        };
        if !valid_tasks.contains(&task_id) {
            skipped += 1;
            continue;
        }
        sqlx::query(
            "INSERT INTO manual_task_assignees (task_id, user_id, completed_at) VALUES ($1,$2,$3) ON CONFLICT (task_id, user_id) DO NOTHING",
        )
        .bind(task_id)
        .bind(uid)
        .bind(j_ts(&row, "completed_at"))
        .execute(&mut **tx)
        .await?;
        pairs.push((task_id, uid));
        src_hashes.push(format!("{task_id}|{uid}"));
    }

    let mut dst_hashes = Vec::new();
    for (task_id, uid) in pairs {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM manual_task_assignees WHERE task_id=$1 AND user_id=$2)",
        )
        .bind(task_id)
        .bind(uid)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{task_id}|{uid}"));
        }
    }
    push_check(
        report,
        "manual_task_assignees",
        src_hashes,
        skipped,
        dst_hashes,
    );
    Ok(())
}

async fn migrate_system_settings(
    src: &RemoteSourcePool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = src.fetch_rows_json("SELECT * FROM system_settings").await?;
    let mut keys = Vec::new();
    let mut src_hashes = Vec::new();
    let mut skipped = 0usize;

    for row in rows {
        let key = j_str(&row, "key").trim().to_string();
        if key.is_empty() || is_forbidden_setting_key(&key) {
            skipped += 1;
            if !key.is_empty() {
                report.warn(format!(
                    "Filtered forbidden legacy setting key '{key}' (air-gapped / no static secret policy)"
                ));
            }
            continue;
        }
        let name = j_str(&row, "name");
        let value = j_str(&row, "value");
        sqlx::query(
            "INSERT INTO system_settings (key, name, value) VALUES ($1,$2,$3) ON CONFLICT (key) DO NOTHING",
        )
        .bind(&key)
        .bind(&name)
        .bind(&value)
        .execute(&mut **tx)
        .await?;
        keys.push(key.clone());
        src_hashes.push(format!("{key}|{value}"));
    }

    let dst_rows = sqlx::query("SELECT key, value FROM system_settings WHERE key = ANY($1)")
        .bind(&keys)
        .fetch_all(&mut **tx)
        .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}",
                r.get::<String, _>("key"),
                r.get::<String, _>("value")
            )
        })
        .collect();
    push_check(report, "system_settings", src_hashes, skipped, dst_hashes);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn valid_migrated_password_hash_accepts_bcrypt_and_argon2_only() {
        assert!(is_valid_migrated_password_hash(
            "$2b$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"
        ));
        assert!(is_valid_migrated_password_hash(
            "$2a$12$abcdefghijklmnopqrstuvwxyz012345678901234567890123456"
        ));
        assert!(is_valid_migrated_password_hash(
            "$2y$10$abcdefghijklmnopqrstuvwxyz012345678901234567890123456"
        ));
        assert!(is_valid_migrated_password_hash(
            "$argon2id$v=19$m=19456,t=2,p=1$c2FsdA$aGFzaA"
        ));
        assert!(!is_valid_migrated_password_hash("plaintext"));
        assert!(!is_valid_migrated_password_hash("$2b$10$short"));
        assert!(!is_valid_migrated_password_hash(""));
    }

    #[test]
    fn parse_legacy_permissions_handles_json_csv_and_wildcards() {
        let json_perms = parse_legacy_permissions(r#"["devices:view","devices:control"]"#);
        assert!(json_perms.contains(&Permission::DevicesView));
        assert!(json_perms.contains(&Permission::DevicesControl));
        assert_eq!(json_perms.len(), 2);

        let csv_perms = parse_legacy_permissions("devices:view, audit:view");
        assert!(csv_perms.contains(&Permission::DevicesView));

        let wildcard_perms = parse_legacy_permissions(r#"["*"]"#);
        assert_eq!(wildcard_perms.len(), Permission::all().len());

        let prefix_perms = parse_legacy_permissions(r#"["devices:*"]"#);
        assert!(prefix_perms.contains(&Permission::DevicesView));
        assert!(prefix_perms.contains(&Permission::DevicesControl));
    }

    #[test]
    fn derive_legacy_hostname_password_uses_runtime_salt() {
        let p1 =
            derive_legacy_hostname_password("pc-cntt-01.hospital.local", "runtime-salt-a").unwrap();
        let p2 = derive_legacy_hostname_password("PC-CNTT-01", "runtime-salt-a").unwrap();
        let p3 = derive_legacy_hostname_password("PC-CNTT-01", "runtime-salt-b").unwrap();
        assert_eq!(p1, p2);
        assert_ne!(p1, p3);
        assert!(p1.starts_with("Bv@"));
        assert_eq!(p1.len(), 12);
        assert!(derive_legacy_hostname_password("PC-CNTT-01", "").is_none());
    }

    #[test]
    fn extract_ip_from_device_row_checks_direct_and_network_info() {
        let r1 = serde_json::json!({ "ip_address": "10.0.1.160" });
        assert_eq!(extract_ip_from_device_row(&r1), "10.0.1.160");

        let r2 = serde_json::json!({
            "ip_address": "",
            "network_info": r#"{"ipv4":"172.16.3.45"}"#
        });
        assert_eq!(extract_ip_from_device_row(&r2), "172.16.3.45");

        let r3 = serde_json::json!({ "ip_address": "not-an-ip" });
        assert_eq!(extract_ip_from_device_row(&r3), "");
    }
}
