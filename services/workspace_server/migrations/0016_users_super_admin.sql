-- Migration 0016: Persist explicit Super Admin flag on users.
-- Safe and idempotent on both fresh and migrated PostgreSQL 17 databases.

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS is_super_admin BOOLEAN NOT NULL DEFAULT FALSE;

UPDATE users
SET is_super_admin = TRUE
WHERE UPPER(employee_code) = 'ADMIN001' OR legacy_remote_user_id = 1;
