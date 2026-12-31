-- Migration 0014: WebAdmin `/admin/users/*` compatibility fields and stable integer IDs.
-- Safe and idempotent on both fresh and migrated PostgreSQL 17 databases.

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS email VARCHAR(200) NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS note TEXT NOT NULL DEFAULT '';

CREATE SEQUENCE IF NOT EXISTS users_web_id_seq START WITH 1;

DO $$
DECLARE
    max_id INTEGER;
BEGIN
    -- Keep id=1 reserved for ADMIN001 when unassigned and available (matches WebAdmin root checks).
    IF NOT EXISTS (SELECT 1 FROM users WHERE legacy_remote_user_id = 1) THEN
        UPDATE users
        SET legacy_remote_user_id = 1
        WHERE employee_code = 'ADMIN001'
          AND legacy_remote_user_id IS NULL;
    END IF;

    SELECT COALESCE(MAX(legacy_remote_user_id), 0) INTO max_id FROM users;
    IF max_id >= 1 THEN
        PERFORM setval('users_web_id_seq', max_id, true);
    ELSE
        PERFORM setval('users_web_id_seq', 1, false);
    END IF;

    UPDATE users
    SET legacy_remote_user_id = nextval('users_web_id_seq')
    WHERE legacy_remote_user_id IS NULL;
END
$$;

ALTER TABLE users
    ALTER COLUMN legacy_remote_user_id SET DEFAULT nextval('users_web_id_seq');
