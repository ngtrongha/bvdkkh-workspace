use crate::checksum::canonical_sha256;
use crate::report::{MigrationReport, TableMigrationReport};
use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use sqlx::{PgPool, Postgres, Row, Transaction};
use uuid::Uuid;

async fn pg_table_exists(pool: &PgPool, table: &str) -> Result<bool> {
    let exists: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = $1)",
    )
    .bind(table)
    .fetch_one(pool)
    .await?;
    Ok(exists)
}

async fn pg_column_exists(pool: &PgPool, table: &str, column: &str) -> Result<bool> {
    let exists: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2)",
    )
    .bind(table)
    .bind(column)
    .fetch_one(pool)
    .await?;
    Ok(exists)
}

fn push_check(
    report: &mut MigrationReport,
    table: &str,
    src_rows: Vec<String>,
    dst_rows: Vec<String>,
) {
    let source_rows = src_rows.len();
    let target_rows_checked = dst_rows.len();
    let source_checksum = canonical_sha256(src_rows);
    let target_checksum = canonical_sha256(dst_rows);
    let checksum_match = source_rows == target_rows_checked && source_checksum == target_checksum;
    report.push_table(TableMigrationReport {
        source: "message_pg".to_string(),
        table: table.to_string(),
        source_rows,
        skipped_rows: 0,
        target_rows_checked,
        source_checksum,
        target_checksum,
        checksum_match,
    });
}

/// Migrates `bvdkkh-message` PostgreSQL data idempotently into target PG 17 inside `tx`.
pub async fn migrate_message_pg(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    migrate_departments(src, tx, report).await?;
    if pg_table_exists(src, "positions").await? {
        migrate_positions(src, tx, report).await?;
    }
    migrate_users(src, tx, report).await?;
    migrate_conversations(src, tx, report).await?;
    migrate_conversation_members(src, tx, report).await?;
    migrate_messages(src, tx, report).await?;
    migrate_message_reactions(src, tx, report).await?;
    migrate_attachments(src, tx, report).await?;
    migrate_call_sessions(src, tx, report).await?;
    migrate_call_participants(src, tx, report).await?;
    migrate_audit_logs(src, tx, report).await?;

    if pg_table_exists(src, "user_avatars").await? {
        migrate_user_avatars(src, tx, report).await?;
    }
    if pg_table_exists(src, "personal_folders").await? {
        migrate_personal_folders(src, tx, report).await?;
    }
    if pg_table_exists(src, "personal_documents").await? {
        migrate_personal_documents(src, tx, report).await?;
    }
    if pg_table_exists(src, "message_acks").await? {
        migrate_message_acks(src, tx, report).await?;
    }
    Ok(())
}

async fn migrate_departments(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let has_unit_type = pg_column_exists(src, "departments", "unit_type").await?;
    let query = if has_unit_type {
        "SELECT id, parent_id, code, name, sort_order, unit_type, description, is_active, created_at, updated_at FROM departments"
    } else {
        "SELECT id, parent_id, code, name, sort_order, 'khoa'::varchar AS unit_type, ''::text AS description, TRUE AS is_active, created_at, updated_at FROM departments"
    };
    let rows = sqlx::query(query).fetch_all(src).await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    let mut parent_links: Vec<(Uuid, Uuid)> = Vec::new();

    for r in &rows {
        let id: Uuid = r.get("id");
        let parent_id: Option<Uuid> = r.get("parent_id");
        let code: String = r.get("code");
        let name: String = r.get("name");
        let sort_order: i32 = r.get("sort_order");
        let unit_type: String = r.get("unit_type");
        let description: String = r.get("description");
        let is_active: bool = r.get("is_active");
        let created_at: DateTime<Utc> = r.get("created_at");
        let updated_at: DateTime<Utc> = r.get("updated_at");

        sqlx::query(
            r#"INSERT INTO departments (id, parent_id, code, name, sort_order, unit_type, description, is_active, created_at, updated_at)
               VALUES ($1, NULL, $2, $3, $4, $5, $6, $7, $8, $9)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&code)
        .bind(&name)
        .bind(sort_order)
        .bind(&unit_type)
        .bind(&description)
        .bind(is_active)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await
        .context("insert department")?;

        if let Some(pid) = parent_id {
            parent_links.push((id, pid));
        }
        ids.push(id);
        src_hashes.push(format!("{id}|{code}|{name}|{parent_id:?}"));
    }

    for (id, pid) in parent_links {
        sqlx::query("UPDATE departments SET parent_id = $2 WHERE id = $1 AND parent_id IS NULL")
            .bind(id)
            .bind(pid)
            .execute(&mut **tx)
            .await?;
    }

    let dst_rows =
        sqlx::query("SELECT id, parent_id, code, name FROM departments WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            let id: Uuid = r.get("id");
            let parent_id: Option<Uuid> = r.get("parent_id");
            let code: String = r.get("code");
            let name: String = r.get("name");
            format!("{id}|{code}|{name}|{parent_id:?}")
        })
        .collect();
    push_check(report, "departments", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_positions(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, code, name, description, level, is_system, permissions, default_visibility_scope, default_visible_department_ids, created_at, updated_at FROM positions",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());

    for r in &rows {
        let id: Uuid = r.get("id");
        let code: String = r.get("code");
        let name: String = r.get("name");
        let description: String = r.get("description");
        let level: i32 = r.get("level");
        let is_system: bool = r.get("is_system");
        let permissions: serde_json::Value = r.get("permissions");
        let canonical_permissions: Vec<&'static str> = permissions
            .as_array()
            .map(|arr| {
                let mut list: Vec<&'static str> = arr
                    .iter()
                    .filter_map(|v| v.as_str())
                    .filter_map(shared_protocol::auth::Permission::from_str_opt)
                    .map(|p| p.as_str())
                    .collect();
                list.sort_unstable();
                list.dedup();
                list
            })
            .unwrap_or_default();
        let canonical_permissions_json = serde_json::to_value(&canonical_permissions)?;
        let raw_scope: String = r.get("default_visibility_scope");
        let scope = if raw_scope == "department_subtree" {
            "department_tree".to_string()
        } else {
            raw_scope
        };
        let visible_depts: serde_json::Value = r.get("default_visible_department_ids");
        let created_at: DateTime<Utc> = r.get("created_at");
        let updated_at: DateTime<Utc> = r.get("updated_at");

        // ON CONFLICT DO NOTHING preserves canonical RBAC permissions seeded by migrations 0007/0017.
        sqlx::query(
            r#"INSERT INTO positions (id, code, name, description, level, is_system, permissions, default_visibility_scope, default_visible_department_ids, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&code)
        .bind(&name)
        .bind(&description)
        .bind(level)
        .bind(is_system)
        .bind(&canonical_permissions_json)
        .bind(&scope)
        .bind(&visible_depts)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!("{id}|{code}|{name}"));
    }

    let dst_rows = sqlx::query("SELECT id, code, name FROM positions WHERE id = ANY($1)")
        .bind(&ids)
        .fetch_all(&mut **tx)
        .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("code"),
                r.get::<String, _>("name")
            )
        })
        .collect();
    push_check(report, "positions", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_users(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let has_pos = pg_column_exists(src, "users", "position_id").await?;
    let has_avatar_key = pg_column_exists(src, "users", "avatar_object_key").await?;
    let has_quota = pg_column_exists(src, "users", "storage_quota_bytes").await?;
    let has_presence = pg_column_exists(src, "users", "presence_preference").await?;

    let pos_expr = if has_pos {
        "position_id"
    } else {
        "NULL::uuid AS position_id"
    };
    let vis_expr = if has_pos {
        "visibility_scope_override, visible_department_ids_override"
    } else {
        "NULL::varchar AS visibility_scope_override, NULL::jsonb AS visible_department_ids_override"
    };
    let avatar_expr = if has_avatar_key {
        "avatar_object_key, avatar_mime_type"
    } else {
        "NULL::text AS avatar_object_key, NULL::varchar AS avatar_mime_type"
    };
    let quota_expr = if has_quota {
        "storage_quota_bytes"
    } else {
        "104857600::bigint AS storage_quota_bytes"
    };
    let presence_expr = if has_presence {
        "presence_preference"
    } else {
        "'auto'::varchar AS presence_preference"
    };

    let sql = format!(
        "SELECT id, employee_code, password_hash, full_name, full_name_normalized, title, department_id, role, status, totp_secret_enc, totp_enabled, must_change_password, {pos_expr}, {vis_expr}, {avatar_expr}, {quota_expr}, {presence_expr}, created_at, updated_at FROM users"
    );
    let rows = sqlx::query(sqlx::AssertSqlSafe(sql.as_str()))
        .fetch_all(src)
        .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());

    for r in &rows {
        let id: Uuid = r.get("id");
        let emp: String = r.get("employee_code");
        let pw: Option<String> = r.get("password_hash");
        let full_name: String = r.get("full_name");
        let full_norm: String = r.get("full_name_normalized");
        let title: String = r.get("title");
        let dept_id: Uuid = r.get("department_id");
        let role: String = r.get("role");
        let status: String = r.get("status");
        let totp_secret: Option<Vec<u8>> = r.get("totp_secret_enc");
        let totp_enabled: bool = r.get("totp_enabled");
        let must_change: bool = r.get("must_change_password");
        let position_id: Uuid =
            r.get::<Option<Uuid>, _>("position_id")
                .unwrap_or(match role.as_str() {
                    "admin" => shared_protocol::auth::POS_ADMIN_IT,
                    "department_head" => shared_protocol::auth::POS_DEPT_HEAD,
                    "doctor" => shared_protocol::auth::POS_DOCTOR,
                    "nurse" => shared_protocol::auth::POS_NURSE,
                    _ => shared_protocol::auth::POS_STAFF,
                });
        let vis_override: Option<String> = r
            .get::<Option<String>, _>("visibility_scope_override")
            .map(|s| {
                if s == "department_subtree" {
                    "department_tree".to_string()
                } else {
                    s
                }
            });
        let vis_depts: Option<serde_json::Value> = r.get("visible_department_ids_override");
        let avatar_key: Option<String> = r.get("avatar_object_key");
        let avatar_mime: Option<String> = r.get("avatar_mime_type");
        let quota: i64 = r.get("storage_quota_bytes");
        let presence: String = r.get("presence_preference");
        let created_at: DateTime<Utc> = r.get("created_at");
        let updated_at: DateTime<Utc> = r.get("updated_at");

        sqlx::query(
            r#"INSERT INTO users (id, employee_code, password_hash, full_name, full_name_normalized, title, department_id, role, status, totp_secret_enc, totp_enabled, must_change_password, position_id, visibility_scope_override, visible_department_ids_override, avatar_object_key, avatar_mime_type, storage_quota_bytes, presence_preference, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&emp)
        .bind(&pw)
        .bind(&full_name)
        .bind(&full_norm)
        .bind(&title)
        .bind(dept_id)
        .bind(&role)
        .bind(&status)
        .bind(&totp_secret)
        .bind(totp_enabled)
        .bind(must_change)
        .bind(position_id)
        .bind(&vis_override)
        .bind(&vis_depts)
        .bind(&avatar_key)
        .bind(&avatar_mime)
        .bind(quota)
        .bind(&presence)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await
        .context("insert user")?;

        ids.push(id);
        src_hashes.push(format!("{id}|{emp}|{full_name}|{dept_id}|{role}|{status}"));
    }

    let dst_rows = sqlx::query(
        "SELECT id, employee_code, full_name, department_id, role, status FROM users WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("employee_code"),
                r.get::<String, _>("full_name"),
                r.get::<Uuid, _>("department_id"),
                r.get::<String, _>("role"),
                r.get::<String, _>("status")
            )
        })
        .collect();
    push_check(report, "users", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_conversations(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, type, title, department_id, is_e2ee, last_seq_id, created_by, created_at, updated_at FROM conversations",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let id: Uuid = r.get("id");
        let typ: String = r.get("type");
        let title: Option<String> = r.get("title");
        let dept_id: Option<Uuid> = r.get("department_id");
        let is_e2ee: bool = r.get("is_e2ee");
        let last_seq_id: i64 = r.get("last_seq_id");
        let created_by: Option<Uuid> = r.get("created_by");
        let created_at: DateTime<Utc> = r.get("created_at");
        let updated_at: DateTime<Utc> = r.get("updated_at");

        sqlx::query(
            r#"INSERT INTO conversations (id, type, title, department_id, is_e2ee, last_seq_id, created_by, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(&typ)
        .bind(&title)
        .bind(dept_id)
        .bind(is_e2ee)
        .bind(last_seq_id)
        .bind(created_by)
        .bind(created_at)
        .bind(updated_at)
        .execute(&mut **tx)
        .await?;
        ids.push(id);
        src_hashes.push(format!("{id}|{typ}|{title:?}|{last_seq_id}"));
    }

    let dst_rows =
        sqlx::query("SELECT id, type, title, last_seq_id FROM conversations WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{:?}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("type"),
                r.get::<Option<String>, _>("title"),
                r.get::<i64, _>("last_seq_id")
            )
        })
        .collect();
    push_check(report, "conversations", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_conversation_members(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT conversation_id, user_id, role, last_read_seq_id, muted_until, pinned, joined_at FROM conversation_members",
    )
    .fetch_all(src)
    .await?;
    let mut keys = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let cid: Uuid = r.get("conversation_id");
        let uid: Uuid = r.get("user_id");
        let role: String = r.get("role");
        let last_read: i64 = r.get("last_read_seq_id");
        let muted: Option<DateTime<Utc>> = r.get("muted_until");
        let pinned: bool = r.get("pinned");
        let joined: DateTime<Utc> = r.get("joined_at");

        sqlx::query(
            r#"INSERT INTO conversation_members (conversation_id, user_id, role, last_read_seq_id, muted_until, pinned, joined_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7)
               ON CONFLICT (conversation_id, user_id) DO NOTHING"#,
        )
        .bind(cid)
        .bind(uid)
        .bind(&role)
        .bind(last_read)
        .bind(muted)
        .bind(pinned)
        .bind(joined)
        .execute(&mut **tx)
        .await?;
        keys.push((cid, uid));
        src_hashes.push(format!("{cid}|{uid}|{role}|{last_read}"));
    }

    let mut dst_hashes = Vec::with_capacity(keys.len());
    for (cid, uid) in keys {
        if let Some(r) = sqlx::query(
            "SELECT conversation_id, user_id, role, last_read_seq_id FROM conversation_members WHERE conversation_id = $1 AND user_id = $2",
        )
        .bind(cid)
        .bind(uid)
        .fetch_optional(&mut **tx)
        .await?
        {
            dst_hashes.push(format!(
                "{}|{}|{}|{}",
                r.get::<Uuid, _>("conversation_id"),
                r.get::<Uuid, _>("user_id"),
                r.get::<String, _>("role"),
                r.get::<i64, _>("last_read_seq_id")
            ));
        }
    }
    push_check(report, "conversation_members", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_messages(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, conversation_id, seq_id, client_msg_id, sender_id, kind, body_ciphertext, body_nonce, key_version, search_normalized, reply_to_id, is_urgent, recalled_at, created_at FROM messages ORDER BY conversation_id ASC, seq_id ASC",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    let mut replies = Vec::new();

    for r in &rows {
        let id: Uuid = r.get("id");
        let cid: Uuid = r.get("conversation_id");
        let seq_id: i64 = r.get("seq_id");
        let client_msg_id: Uuid = r.get("client_msg_id");
        let sender_id: Uuid = r.get("sender_id");
        let kind: String = r.get("kind");
        let body_ct: Vec<u8> = r.get("body_ciphertext");
        let body_nonce: Vec<u8> = r.get("body_nonce");
        let key_ver: i16 = r.get("key_version");
        let search_norm: Option<String> = r.get("search_normalized");
        let reply_to: Option<Uuid> = r.get("reply_to_id");
        let is_urgent: bool = r.get("is_urgent");
        let recalled_at: Option<DateTime<Utc>> = r.get("recalled_at");
        let created_at: DateTime<Utc> = r.get("created_at");

        sqlx::query(
            r#"INSERT INTO messages (id, conversation_id, seq_id, client_msg_id, sender_id, kind, body_ciphertext, body_nonce, key_version, search_normalized, reply_to_id, is_urgent, recalled_at, created_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,NULL,$11,$12,$13)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(cid)
        .bind(seq_id)
        .bind(client_msg_id)
        .bind(sender_id)
        .bind(&kind)
        .bind(&body_ct)
        .bind(&body_nonce)
        .bind(key_ver)
        .bind(&search_norm)
        .bind(is_urgent)
        .bind(recalled_at)
        .bind(created_at)
        .execute(&mut **tx)
        .await?;

        if let Some(rid) = reply_to {
            replies.push((id, rid));
        }
        ids.push(id);
        src_hashes.push(format!(
            "{id}|{cid}|{seq_id}|{sender_id}|{kind}|{}|{}",
            hex::encode(&body_ct),
            hex::encode(&body_nonce)
        ));
    }

    for (id, rid) in replies {
        sqlx::query("UPDATE messages SET reply_to_id = $2 WHERE id = $1 AND reply_to_id IS NULL")
            .bind(id)
            .bind(rid)
            .execute(&mut **tx)
            .await?;
    }

    let dst_rows = sqlx::query(
        "SELECT id, conversation_id, seq_id, sender_id, kind, body_ciphertext, body_nonce FROM messages WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<Uuid, _>("conversation_id"),
                r.get::<i64, _>("seq_id"),
                r.get::<Uuid, _>("sender_id"),
                r.get::<String, _>("kind"),
                hex::encode(r.get::<Vec<u8>, _>("body_ciphertext")),
                hex::encode(r.get::<Vec<u8>, _>("body_nonce"))
            )
        })
        .collect();
    push_check(report, "messages", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_message_reactions(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows =
        sqlx::query("SELECT message_id, user_id, reaction, created_at FROM message_reactions")
            .fetch_all(src)
            .await?;
    let mut keys = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let mid: Uuid = r.get("message_id");
        let uid: Uuid = r.get("user_id");
        let reaction: String = r.get("reaction");
        let created_at: DateTime<Utc> = r.get("created_at");
        sqlx::query(
            "INSERT INTO message_reactions (message_id, user_id, reaction, created_at) VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING",
        )
        .bind(mid)
        .bind(uid)
        .bind(&reaction)
        .bind(created_at)
        .execute(&mut **tx)
        .await?;
        keys.push((mid, uid, reaction.clone()));
        src_hashes.push(format!("{mid}|{uid}|{reaction}"));
    }
    let mut dst_hashes = Vec::with_capacity(keys.len());
    for (mid, uid, reaction) in keys {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM message_reactions WHERE message_id=$1 AND user_id=$2 AND reaction=$3)",
        )
        .bind(mid)
        .bind(uid)
        .bind(&reaction)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{mid}|{uid}|{reaction}"));
        }
    }
    push_check(report, "message_reactions", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_attachments(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, message_id, uploader_id, original_filename, mime_type, size_bytes, sha256, object_key, scan_status, scanned_at, created_at FROM attachments",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let id: Uuid = r.get("id");
        let msg_id: Option<Uuid> = r.get("message_id");
        let uploader_id: Uuid = r.get("uploader_id");
        let orig: String = r.get("original_filename");
        let mime: String = r.get("mime_type");
        let size: i64 = r.get("size_bytes");
        let sha: String = r.get("sha256");
        let obj_key: String = r.get("object_key");
        let scan: String = r.get("scan_status");
        let scanned_at: Option<DateTime<Utc>> = r.get("scanned_at");
        let created_at: DateTime<Utc> = r.get("created_at");
        sqlx::query(
            r#"INSERT INTO attachments (id, message_id, uploader_id, original_filename, mime_type, size_bytes, sha256, object_key, scan_status, scanned_at, created_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(msg_id)
        .bind(uploader_id)
        .bind(&orig)
        .bind(&mime)
        .bind(size)
        .bind(&sha)
        .bind(&obj_key)
        .bind(&scan)
        .bind(scanned_at)
        .bind(created_at)
        .execute(&mut **tx)
        .await?;
        ids.push(id);
        src_hashes.push(format!("{id}|{sha}|{size}|{obj_key}"));
    }
    let dst_rows = sqlx::query(
        "SELECT id, sha256, size_bytes, object_key FROM attachments WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("sha256"),
                r.get::<i64, _>("size_bytes"),
                r.get::<String, _>("object_key")
            )
        })
        .collect();
    push_check(report, "attachments", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_call_sessions(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, conversation_id, livekit_room_name, initiator_id, media_type, status, started_at, ended_at FROM call_sessions",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let id: Uuid = r.get("id");
        let cid: Uuid = r.get("conversation_id");
        let room: String = r.get("livekit_room_name");
        let init: Uuid = r.get("initiator_id");
        let media: String = r.get("media_type");
        let status: String = r.get("status");
        let started: DateTime<Utc> = r.get("started_at");
        let ended: Option<DateTime<Utc>> = r.get("ended_at");
        sqlx::query(
            r#"INSERT INTO call_sessions (id, conversation_id, livekit_room_name, initiator_id, media_type, status, started_at, ended_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(cid)
        .bind(&room)
        .bind(init)
        .bind(&media)
        .bind(&status)
        .bind(started)
        .bind(ended)
        .execute(&mut **tx)
        .await?;
        ids.push(id);
        src_hashes.push(format!("{id}|{room}|{media}|{status}"));
    }
    let dst_rows = sqlx::query(
        "SELECT id, livekit_room_name, media_type, status FROM call_sessions WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("livekit_room_name"),
                r.get::<String, _>("media_type"),
                r.get::<String, _>("status")
            )
        })
        .collect();
    push_check(report, "call_sessions", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_call_participants(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows =
        sqlx::query("SELECT call_session_id, user_id, joined_at, left_at FROM call_participants")
            .fetch_all(src)
            .await?;
    let mut keys = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let sid: Uuid = r.get("call_session_id");
        let uid: Uuid = r.get("user_id");
        let joined: DateTime<Utc> = r.get("joined_at");
        let left: Option<DateTime<Utc>> = r.get("left_at");
        sqlx::query(
            "INSERT INTO call_participants (call_session_id, user_id, joined_at, left_at) VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING",
        )
        .bind(sid)
        .bind(uid)
        .bind(joined)
        .bind(left)
        .execute(&mut **tx)
        .await?;
        keys.push((sid, uid));
        src_hashes.push(format!("{sid}|{uid}"));
    }
    let mut dst_hashes = Vec::with_capacity(keys.len());
    for (sid, uid) in keys {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM call_participants WHERE call_session_id=$1 AND user_id=$2)",
        )
        .bind(sid)
        .bind(uid)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{sid}|{uid}"));
        }
    }
    push_check(report, "call_participants", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_audit_logs(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let has_chain = pg_column_exists(src, "audit_logs", "entry_hash").await?;
    let sql = if has_chain {
        "SELECT id, actor_user_id, actor_device_id, actor_ip::text AS actor_ip, action, target_type, target_id, metadata, created_at, seq_no, category, severity, outcome, user_agent, request_id, chain_version, prev_hash, entry_hash FROM audit_logs ORDER BY seq_no ASC"
    } else {
        "SELECT id, actor_user_id, actor_device_id, actor_ip::text AS actor_ip, action, target_type, target_id, metadata, created_at, ROW_NUMBER() OVER (ORDER BY created_at ASC, id ASC) AS seq_no, 'system'::varchar AS category, 'info'::varchar AS severity, 'success'::varchar AS outcome, NULL::varchar AS user_agent, NULL::varchar AS request_id, 1::smallint AS chain_version, repeat('0', 64) AS prev_hash, repeat('0', 64) AS entry_hash FROM audit_logs ORDER BY created_at ASC, id ASC"
    };
    let rows = sqlx::query(sql).fetch_all(src).await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());

    for r in &rows {
        let id: Uuid = r.get("id");
        let actor_uid: Option<Uuid> = r.get("actor_user_id");
        let actor_dev: Option<Uuid> = r.get("actor_device_id");
        let actor_ip: Option<String> = r.get("actor_ip");
        let action: String = r.get("action");
        let target_type: String = r.get("target_type");
        let target_id: Option<Uuid> = r.get("target_id");
        let metadata: serde_json::Value = r.get("metadata");
        let created_at: DateTime<Utc> = r.get("created_at");
        let seq_no: i64 = r.get("seq_no");
        let category: String = r.get("category");
        let severity: String = r.get("severity");
        let outcome: String = r.get("outcome");
        let user_agent: Option<String> = r.get("user_agent");
        let request_id: Option<String> = r.get("request_id");
        let chain_version: i16 = r.get("chain_version");
        let prev_hash: String = r.get("prev_hash");
        let entry_hash: String = r.get("entry_hash");

        // Trigger requires chain_version = 1 and 64-char prev/entry hashes.
        let _legacy_chain_ver = chain_version;
        let safe_chain_ver: i16 = 1;
        let safe_prev = if prev_hash.trim().len() == 64 {
            prev_hash.trim().to_string()
        } else {
            "0".repeat(64)
        };
        let safe_entry = if entry_hash.trim().len() == 64 {
            entry_hash.trim().to_string()
        } else {
            "0".repeat(64)
        };

        sqlx::query(
            r#"INSERT INTO audit_logs (id, actor_user_id, actor_device_id, actor_ip, action, target_type, target_id, metadata, created_at, seq_no, category, severity, outcome, user_agent, request_id, chain_version, prev_hash, entry_hash)
               VALUES ($1,$2,$3,$4::inet,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(actor_uid)
        .bind(actor_dev)
        .bind(&actor_ip)
        .bind(&action)
        .bind(&target_type)
        .bind(target_id)
        .bind(&metadata)
        .bind(created_at)
        .bind(seq_no)
        .bind(&category)
        .bind(&severity)
        .bind(&outcome)
        .bind(&user_agent)
        .bind(&request_id)
        .bind(safe_chain_ver)
        .bind(&safe_prev)
        .bind(&safe_entry)
        .execute(&mut **tx)
        .await?;

        ids.push(id);
        src_hashes.push(format!("{id}|{seq_no}|{action}|{target_type}"));
    }

    let dst_rows =
        sqlx::query("SELECT id, seq_no, action, target_type FROM audit_logs WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<i64, _>("seq_no"),
                r.get::<String, _>("action"),
                r.get::<String, _>("target_type")
            )
        })
        .collect();
    push_check(report, "audit_logs", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_user_avatars(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query("SELECT user_id, mime_type, data, updated_at FROM user_avatars")
        .fetch_all(src)
        .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let uid: Uuid = r.get("user_id");
        let mime: String = r.get("mime_type");
        let data: Vec<u8> = r.get("data");
        let updated: DateTime<Utc> = r.get("updated_at");
        sqlx::query(
            "INSERT INTO user_avatars (user_id, mime_type, data, updated_at) VALUES ($1,$2,$3,$4) ON CONFLICT (user_id) DO NOTHING",
        )
        .bind(uid)
        .bind(&mime)
        .bind(&data)
        .bind(updated)
        .execute(&mut **tx)
        .await?;
        ids.push(uid);
        src_hashes.push(format!("{uid}|{mime}|{}", data.len()));
    }
    let dst_rows =
        sqlx::query("SELECT user_id, mime_type, octet_length(data) AS len FROM user_avatars WHERE user_id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}",
                r.get::<Uuid, _>("user_id"),
                r.get::<String, _>("mime_type"),
                r.get::<i32, _>("len")
            )
        })
        .collect();
    push_check(report, "user_avatars", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_personal_folders(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, owner_id, parent_id, name, name_normalized, created_at, updated_at FROM personal_folders",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    let mut parents = Vec::new();
    for r in &rows {
        let id: Uuid = r.get("id");
        let owner: Uuid = r.get("owner_id");
        let parent: Option<Uuid> = r.get("parent_id");
        let name: String = r.get("name");
        let norm: String = r.get("name_normalized");
        let created: DateTime<Utc> = r.get("created_at");
        let updated: DateTime<Utc> = r.get("updated_at");
        sqlx::query(
            "INSERT INTO personal_folders (id, owner_id, parent_id, name, name_normalized, created_at, updated_at) VALUES ($1,$2,NULL,$3,$4,$5,$6) ON CONFLICT (id) DO NOTHING",
        )
        .bind(id)
        .bind(owner)
        .bind(&name)
        .bind(&norm)
        .bind(created)
        .bind(updated)
        .execute(&mut **tx)
        .await?;
        if let Some(pid) = parent {
            parents.push((id, pid));
        }
        ids.push(id);
        src_hashes.push(format!("{id}|{owner}|{name}"));
    }
    for (id, pid) in parents {
        sqlx::query("UPDATE personal_folders SET parent_id=$2 WHERE id=$1 AND parent_id IS NULL")
            .bind(id)
            .bind(pid)
            .execute(&mut **tx)
            .await?;
    }
    let dst_rows =
        sqlx::query("SELECT id, owner_id, name FROM personal_folders WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(&mut **tx)
            .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<Uuid, _>("owner_id"),
                r.get::<String, _>("name")
            )
        })
        .collect();
    push_check(report, "personal_folders", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_personal_documents(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query(
        "SELECT id, owner_id, folder_id, name, name_normalized, mime_type, size_bytes, sha256, object_key, scan_status, source_attachment_id, created_at, updated_at FROM personal_documents",
    )
    .fetch_all(src)
    .await?;
    let mut ids = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let id: Uuid = r.get("id");
        let owner: Uuid = r.get("owner_id");
        let folder: Option<Uuid> = r.get("folder_id");
        let name: String = r.get("name");
        let norm: String = r.get("name_normalized");
        let mime: String = r.get("mime_type");
        let size: i64 = r.get("size_bytes");
        let sha: String = r.get("sha256");
        let key: String = r.get("object_key");
        let scan: String = r.get("scan_status");
        let src_att: Option<Uuid> = r.get("source_attachment_id");
        let created: DateTime<Utc> = r.get("created_at");
        let updated: DateTime<Utc> = r.get("updated_at");
        sqlx::query(
            r#"INSERT INTO personal_documents (id, owner_id, folder_id, name, name_normalized, mime_type, size_bytes, sha256, object_key, scan_status, source_attachment_id, created_at, updated_at)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
               ON CONFLICT (id) DO NOTHING"#,
        )
        .bind(id)
        .bind(owner)
        .bind(folder)
        .bind(&name)
        .bind(&norm)
        .bind(&mime)
        .bind(size)
        .bind(&sha)
        .bind(&key)
        .bind(&scan)
        .bind(src_att)
        .bind(created)
        .bind(updated)
        .execute(&mut **tx)
        .await?;
        ids.push(id);
        src_hashes.push(format!("{id}|{sha}|{size}|{key}"));
    }
    let dst_rows = sqlx::query(
        "SELECT id, sha256, size_bytes, object_key FROM personal_documents WHERE id = ANY($1)",
    )
    .bind(&ids)
    .fetch_all(&mut **tx)
    .await?;
    let dst_hashes = dst_rows
        .into_iter()
        .map(|r| {
            format!(
                "{}|{}|{}|{}",
                r.get::<Uuid, _>("id"),
                r.get::<String, _>("sha256"),
                r.get::<i64, _>("size_bytes"),
                r.get::<String, _>("object_key")
            )
        })
        .collect();
    push_check(report, "personal_documents", src_hashes, dst_hashes);
    Ok(())
}

async fn migrate_message_acks(
    src: &PgPool,
    tx: &mut Transaction<'_, Postgres>,
    report: &mut MigrationReport,
) -> Result<()> {
    let rows = sqlx::query("SELECT message_id, user_id, acked_at FROM message_acks")
        .fetch_all(src)
        .await?;
    let mut keys = Vec::with_capacity(rows.len());
    let mut src_hashes = Vec::with_capacity(rows.len());
    for r in &rows {
        let mid: Uuid = r.get("message_id");
        let uid: Uuid = r.get("user_id");
        let acked: DateTime<Utc> = r.get("acked_at");
        sqlx::query(
            "INSERT INTO message_acks (message_id, user_id, acked_at) VALUES ($1,$2,$3) ON CONFLICT DO NOTHING",
        )
        .bind(mid)
        .bind(uid)
        .bind(acked)
        .execute(&mut **tx)
        .await?;
        keys.push((mid, uid));
        src_hashes.push(format!("{mid}|{uid}"));
    }
    let mut dst_hashes = Vec::with_capacity(keys.len());
    for (mid, uid) in keys {
        if sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM message_acks WHERE message_id=$1 AND user_id=$2)",
        )
        .bind(mid)
        .bind(uid)
        .fetch_one(&mut **tx)
        .await?
        {
            dst_hashes.push(format!("{mid}|{uid}"));
        }
    }
    push_check(report, "message_acks", src_hashes, dst_hashes);
    Ok(())
}
