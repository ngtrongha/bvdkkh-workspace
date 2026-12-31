use sqlx::postgres::PgPoolOptions;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePoolOptions};
use std::path::PathBuf;
use uuid::Uuid;
use workspace_migrator::{MigrationConfig, run_migration};

fn replace_db_name(admin_url: &str, db_name: &str) -> String {
    let base = admin_url
        .rsplit_once('/')
        .map(|(b, _)| b)
        .unwrap_or(admin_url);
    format!("{base}/{db_name}")
}

#[tokio::test]
async fn migrator_dry_run_apply_security_filters_and_idempotency_e2e() {
    let Ok(admin_url) = std::env::var("BVDKKH_TEST_PG_ADMIN_URL") else {
        println!("Skipping migrator E2E: BVDKKH_TEST_PG_ADMIN_URL not set");
        return;
    };

    let suffix = Uuid::now_v7().simple().to_string();
    let suffix = &suffix[..10];
    let src_db = format!("bvdkkh_mig_src_{suffix}");
    let dst_db = format!("bvdkkh_mig_dst_{suffix}");
    let sqlite_path: PathBuf =
        std::env::temp_dir().join(format!("bvdkkh_remote_legacy_{suffix}.db"));

    let admin_pool = PgPoolOptions::new()
        .max_connections(2)
        .connect(&admin_url)
        .await
        .expect("connect to test PG admin");

    // Ensure scratch databases are freshly created.
    sqlx::query(sqlx::AssertSqlSafe(format!("CREATE DATABASE \"{src_db}\"")))
        .execute(&admin_pool)
        .await
        .expect("create src scratch db");
    sqlx::query(sqlx::AssertSqlSafe(format!("CREATE DATABASE \"{dst_db}\"")))
        .execute(&admin_pool)
        .await
        .expect("create dst scratch db");

    let src_url = replace_db_name(&admin_url, &src_db);
    let dst_url = replace_db_name(&admin_url, &dst_db);

    let test_result = run_e2e_inner(&src_url, &dst_url, &sqlite_path).await;

    // Always clean up scratch DBs and SQLite file (never touch bvdkkh_chat).
    let _ = sqlx::query(sqlx::AssertSqlSafe(format!(
        "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('{src_db}','{dst_db}') AND pid <> pg_backend_pid()"
    )))
    .execute(&admin_pool)
    .await;
    let _ = sqlx::query(sqlx::AssertSqlSafe(format!(
        "DROP DATABASE IF EXISTS \"{src_db}\""
    )))
    .execute(&admin_pool)
    .await;
    let _ = sqlx::query(sqlx::AssertSqlSafe(format!(
        "DROP DATABASE IF EXISTS \"{dst_db}\""
    )))
    .execute(&admin_pool)
    .await;
    let _ = std::fs::remove_file(&sqlite_path);

    test_result.unwrap();
}

async fn run_e2e_inner(src_url: &str, dst_url: &str, sqlite_path: &PathBuf) -> anyhow::Result<()> {
    // 1. Seed legacy bvdkkh-message PG DB (0001..0006 schema + sample rows)
    let src_pg = PgPoolOptions::new()
        .max_connections(2)
        .connect(src_url)
        .await?;
    for mig_file in [
        "0001_init_hospital_schema.sql",
        "0002_rbac_org_avatar_visibility.sql",
        "0003_storage_and_calls.sql",
        "0004_audit_log_upgrade.sql",
        "0005_my_documents.sql",
        "0006_urgent_acks.sql",
    ] {
        let path = format!("../workspace_server/migrations/{mig_file}");
        let sql = std::fs::read_to_string(&path)?;
        sqlx::raw_sql(sqlx::AssertSqlSafe(sql.as_str()))
            .execute(&src_pg)
            .await?;
    }

    let dept_id = Uuid::now_v7();
    let admin_id = Uuid::now_v7();
    let it001_id = Uuid::now_v7();
    let conv_id = Uuid::now_v7();
    let msg_id = Uuid::now_v7();
    let audit_id = Uuid::now_v7();

    sqlx::query(
        "INSERT INTO departments (id, code, name, sort_order, unit_type) VALUES ($1,'CNTT','Phong CNTT',1,'phong')",
    )
    .bind(dept_id)
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO users (id, employee_code, password_hash, full_name, full_name_normalized, title, department_id, role, status, must_change_password) VALUES ($1,'ADMIN001','hash1','Quan tri vien','quan tri vien','Admin',$2,'admin','active',FALSE)",
    )
    .bind(admin_id)
    .bind(dept_id)
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO users (id, employee_code, password_hash, full_name, full_name_normalized, title, department_id, role, status, must_change_password) VALUES ($1,'IT001','hash2','KTV Nguyen Van A','ktv nguyen van a','KTV',$2,'staff','active',FALSE)",
    )
    .bind(it001_id)
    .bind(dept_id)
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO conversations (id, type, title, created_by, last_seq_id) VALUES ($1,'group','CNTT Truc',$2,1)",
    )
    .bind(conv_id)
    .bind(admin_id)
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO conversation_members (conversation_id, user_id, role, last_read_seq_id) VALUES ($1,$2,'owner',1),($1,$3,'member',1)",
    )
    .bind(conv_id)
    .bind(admin_id)
    .bind(it001_id)
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO messages (id, conversation_id, seq_id, client_msg_id, sender_id, kind, body_ciphertext, body_nonce, key_version) VALUES ($1,$2,1,$3,$4,'text',$5,$6,1)",
    )
    .bind(msg_id)
    .bind(conv_id)
    .bind(Uuid::now_v7())
    .bind(admin_id)
    .bind(vec![1u8, 2, 3, 4])
    .bind(vec![0u8; 12])
    .execute(&src_pg)
    .await?;
    sqlx::query(
        "INSERT INTO audit_logs (id, actor_user_id, action, target_type, seq_no, category, severity, outcome, chain_version, prev_hash, entry_hash) VALUES ($1,$2,'auth.login','user',1,'auth','info','success',1,$3,$4)",
    )
    .bind(audit_id)
    .bind(admin_id)
    .bind("0".repeat(64))
    .bind("a".repeat(64))
    .execute(&src_pg)
    .await?;

    // 2. Seed legacy bvdkkh-remote SQLite DB
    let opts = SqliteConnectOptions::new()
        .filename(sqlite_path)
        .create_if_missing(true);
    let sqlite = SqlitePoolOptions::new()
        .max_connections(1)
        .connect_with(opts)
        .await?;

    let valid_pkg_sha = "b".repeat(64);
    let valid_tv_hash = "c".repeat(64);
    let seed_sql = format!(
        r#"
        CREATE TABLE "user" (id INTEGER PRIMARY KEY, username TEXT, name TEXT, is_admin INTEGER, is_super_admin INTEGER);
        INSERT INTO "user" VALUES (1, 'IT001', 'KTV Nguyen Van A', 0, 0);
        INSERT INTO "user" VALUES (2, 'legacy_ops', 'Nhan vien cu', 1, 0);

        CREATE TABLE device (id INTEGER PRIMARY KEY, device_code TEXT, uuid TEXT, hostname TEXT, os TEXT, cpu TEXT, memory TEXT, username TEXT, version TEXT, note TEXT, disabled INTEGER, is_online INTEGER, conns INTEGER, hardware_info TEXT, network_info TEXT, allow_auto_password INTEGER, is_vip INTEGER, created_at TEXT, updated_at TEXT);
        INSERT INTO device VALUES (1, '100200300', 'GUID-1', 'PC-KHOA-NOI', 'Windows 11', 'i5', '16GB', 'bs_a', '2.0.0', 'Phong 101', 0, 1, 0, '{{}}', '{{}}', 1, 0, '2026-12-01 08:00:00', '2026-12-01 08:00:00');
        INSERT INTO device VALUES (2, '100200399', 'GUID-VIP', 'PC-GIAM-DOC', 'Windows 11', 'i7', '32GB', 'bgd', '2.0.0', 'VIP', 0, 1, 0, '{{}}', '{{}}', 1, 1, '2026-12-01 09:00:00', '2026-12-01 09:00:00');

        CREATE TABLE device_group (id INTEGER PRIMARY KEY, guid TEXT, name TEXT, owner_id INTEGER, created_at TEXT, updated_at TEXT);
        INSERT INTO device_group VALUES (1, 'grp-noi', 'Khoa Noi', 1, '2026-12-01 08:00:00', '2026-12-01 08:00:00');

        CREATE TABLE device_group_device (id INTEGER PRIMARY KEY, group_guid TEXT, device_code TEXT);
        INSERT INTO device_group_device VALUES (1, 'grp-noi', '100200300');

        CREATE TABLE device_admin_access (id INTEGER PRIMARY KEY, device_code TEXT, user_id INTEGER);
        INSERT INTO device_admin_access VALUES (1, '100200399', 1);

        CREATE TABLE wallpaper_configs (id INTEGER PRIMARY KEY, image_url TEXT, file_path TEXT, file_hash TEXT, image_width INTEGER, image_height INTEGER, pos_x REAL, pos_y REAL, max_width REAL, font_size REAL, text_color TEXT);
        INSERT INTO wallpaper_configs VALUES (1, 'https://danhba.bvkhanhhoa.cloud/wp.jpg', 'wp.jpg', 'deadbeef', 1920, 1080, 100.0, 50.0, 300.0, 28.0, '#FFFFFF');

        CREATE TABLE support_ticket (id INTEGER PRIMARY KEY, device_id TEXT, hostname TEXT, username TEXT, ip_address TEXT, os TEXT, category TEXT, priority TEXT, description TEXT, contact_name TEXT, contact_phone TEXT, logs TEXT, status TEXT, assigned_admin TEXT, duration_seconds INTEGER, resolution_note TEXT, created_at TEXT, updated_at TEXT);
        INSERT INTO support_ticket VALUES (1, '100200300', 'PC-KHOA-NOI', 'bs_a', '172.16.3.50', 'Win11', 'printer', 'urgent', 'Loi may in', 'BS A', '1234', '', 'open', '', 0, '', '2026-12-20 10:00:00', '2026-12-20 10:00:00');

        CREATE TABLE support_tv_token (id INTEGER PRIMARY KEY, name TEXT, token_hash TEXT, created_at TEXT);
        INSERT INTO support_tv_token VALUES (1, 'TV Truc', '{valid_tv_hash}', '2026-12-20 10:00:00');

        CREATE TABLE it_duty_settings (id INTEGER PRIMARY KEY, shift_start TEXT, completed_limit INTEGER, tv_token_hash TEXT);
        INSERT INTO it_duty_settings VALUES (1, '07:00', 25, '');

        CREATE TABLE it_duty_shift (id INTEGER PRIMARY KEY, user_id INTEGER, starts_at INTEGER, ends_at INTEGER, compensatory_date TEXT);
        INSERT INTO it_duty_shift VALUES (1, 1, 1767000000, 1767028800, '');

        CREATE TABLE packages (id INTEGER PRIMARY KEY, name TEXT, version TEXT, file_name TEXT, file_path TEXT, file_size INTEGER, sha256 TEXT, os TEXT, architecture TEXT, install_command TEXT, uninstall_command TEXT, description TEXT, is_active INTEGER, pre_check_reg_key TEXT, pre_check_reg_value TEXT, pre_check_reg_type TEXT, pre_check_reg_compare TEXT, pre_check_reg_expected TEXT, sample_path TEXT, created_at TEXT, updated_at TEXT);
        INSERT INTO packages VALUES (1, 'HIS Patch', '1.0.2', 'his-patch.msi', 'his-patch.msi', 2048, '{valid_pkg_sha}', 'windows', 'x64', 'msiexec /i his-patch.msi /qn', '', 'Patch', 1, '', '', '', '', '', '', '2026-12-20 10:00:00', '2026-12-20 10:00:00');
        INSERT INTO packages VALUES (2, 'Evil', '0.0.1', '../evil.exe', '../evil.exe', 100, '{valid_pkg_sha}', 'windows', 'x64', 'evil.exe', '', 'Bad', 1, '', '', '', '', '', '', '2026-12-20 10:00:00', '2026-12-20 10:00:00');

        CREATE TABLE manual_task (id INTEGER PRIMARY KEY, title TEXT, description TEXT, status TEXT, priority TEXT, assignee_id INTEGER, daily_sequence INTEGER, created_at TEXT);
        INSERT INTO manual_task VALUES (1, 'Kiem tra NAS', 'Backup kiem tra', 'open', 'high', 1, 1, '2026-12-21 09:00:00');

        CREATE TABLE manual_task_attachment (id INTEGER PRIMARY KEY, task_id INTEGER, kind TEXT, value TEXT, file_name TEXT, disk_name TEXT, created_at TEXT);
        INSERT INTO manual_task_attachment VALUES (1, 1, 'file', '', 'note.pdf', 'abc123.pdf', '2026-12-21 09:05:00');

        CREATE TABLE manual_task_daily_sequence (day TEXT PRIMARY KEY, sequence INTEGER);
        INSERT INTO manual_task_daily_sequence VALUES ('20261221', 1);

        CREATE TABLE manual_task_assignee (id INTEGER PRIMARY KEY, task_id INTEGER, user_id INTEGER);
        INSERT INTO manual_task_assignee VALUES (1, 1, 1);

        CREATE TABLE system_settings (id INTEGER PRIMARY KEY, name TEXT, key TEXT, value TEXT);
        INSERT INTO system_settings VALUES (1, 'Ten BV', 'hospital_name', 'BVĐK Khánh Hòa');
        INSERT INTO system_settings VALUES (2, 'TG', 'telegram_bot_token', 'SECRET_TG');
        INSERT INTO system_settings VALUES (3, 'TS', 'turnstile_secret_key', 'SECRET_TS');
        "#
    );
    sqlx::raw_sql(sqlx::AssertSqlSafe(seed_sql.as_str()))
        .execute(&sqlite)
        .await?;
    sqlite.close().await;

    // 3. Dry-run MUST rollback all rows while reporting matching checksums
    let dry_report = run_migration(&MigrationConfig {
        target_pg_url: dst_url.to_string(),
        message_pg_url: Some(src_url.to_string()),
        remote_sqlite_path: Some(sqlite_path.clone()),
        remote_pg_url: None,
        dry_run: true,
        apply_migrations: true,
        envelope_master_key_hex: None,
        envelope_key_version: 1,
        legacy_hospital_salt: None,
    })
    .await?;
    assert!(dry_report.all_checksums_match);

    let dst_pg = PgPoolOptions::new()
        .max_connections(2)
        .connect(dst_url)
        .await?;
    for tbl in ["devices", "support_tickets", "manual_tasks", "messages"] {
        let cnt: i64 =
            sqlx::query_scalar(sqlx::AssertSqlSafe(format!("SELECT COUNT(*) FROM {tbl}")))
                .fetch_one(&dst_pg)
                .await?;
        assert_eq!(cnt, 0, "dry-run must leave {tbl} empty");
    }

    // 4. Real run #1
    let r1 = run_migration(&MigrationConfig {
        target_pg_url: dst_url.to_string(),
        message_pg_url: Some(src_url.to_string()),
        remote_sqlite_path: Some(sqlite_path.clone()),
        remote_pg_url: None,
        dry_run: false,
        apply_migrations: true,
        envelope_master_key_hex: None,
        envelope_key_version: 1,
        legacy_hospital_salt: None,
    })
    .await?;
    r1.print_summary();
    assert!(r1.all_checksums_match);

    // Security & mapping assertions
    let it_count: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM users WHERE employee_code = 'IT001'")
            .fetch_one(&dst_pg)
            .await?;
    assert_eq!(
        it_count, 1,
        "IT001 must reuse Message user without duplicating"
    );
    let mapped_it_id: Uuid =
        sqlx::query_scalar("SELECT id FROM users WHERE employee_code = 'IT001'")
            .fetch_one(&dst_pg)
            .await?;
    assert_eq!(mapped_it_id, it001_id);

    let (leg_status, leg_pw): (String, Option<String>) = sqlx::query_as(
        "SELECT status, password_hash FROM users WHERE LOWER(employee_code) = 'legacy_ops'",
    )
    .fetch_one(&dst_pg)
    .await?;
    assert_eq!(leg_status, "pending_activation");
    assert!(
        leg_pw.is_none(),
        "invalid legacy password hash must never be migrated"
    );

    let wp_url: String = sqlx::query_scalar("SELECT image_url FROM wallpaper_configs WHERE id = 1")
        .fetch_one(&dst_pg)
        .await?;
    assert_eq!(wp_url, "/api/wallpaper/image");

    let pkg_tbl = r1
        .tables
        .iter()
        .find(|t| t.table == "deployment_packages")
        .unwrap();
    assert_eq!(pkg_tbl.source_rows, 1);
    assert_eq!(pkg_tbl.skipped_rows, 1);

    let set_tbl = r1
        .tables
        .iter()
        .find(|t| t.table == "system_settings")
        .unwrap();
    assert_eq!(set_tbl.source_rows, 1);
    assert_eq!(set_tbl.skipped_rows, 2);

    let forbidden_cnt: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM system_settings WHERE key IN ('telegram_bot_token','turnstile_secret_key')",
    )
    .fetch_one(&dst_pg)
    .await?;
    assert_eq!(forbidden_cnt, 0);

    let shift_ts: chrono::DateTime<chrono::Utc> =
        sqlx::query_scalar("SELECT starts_at FROM it_duty_shifts WHERE id = 1")
            .fetch_one(&dst_pg)
            .await?;
    assert_eq!(shift_ts.timestamp(), 1_767_000_000);

    // 5. Real run #2 (Idempotency)
    let r2 = run_migration(&MigrationConfig {
        target_pg_url: dst_url.to_string(),
        message_pg_url: Some(src_url.to_string()),
        remote_sqlite_path: Some(sqlite_path.clone()),
        remote_pg_url: None,
        dry_run: false,
        apply_migrations: true,
        envelope_master_key_hex: None,
        envelope_key_version: 1,
        legacy_hospital_salt: None,
    })
    .await?;
    assert!(r2.all_checksums_match);

    for (tbl, expected) in [
        ("users", 3i64),
        ("devices", 2),
        ("device_groups", 1),
        ("device_group_members", 1),
        ("device_admin_access", 1),
        ("support_tickets", 1),
        ("support_tv_tokens", 1),
        ("it_duty_shifts", 1),
        ("deployment_packages", 1),
        ("manual_tasks", 1),
        ("manual_task_attachments", 1),
        ("system_settings", 1),
        ("messages", 1),
        ("audit_logs", 1),
    ] {
        let cnt: i64 =
            sqlx::query_scalar(sqlx::AssertSqlSafe(format!("SELECT COUNT(*) FROM {tbl}")))
                .fetch_one(&dst_pg)
                .await?;
        assert_eq!(cnt, expected, "idempotency mismatch on {tbl}");
    }

    Ok(())
}
