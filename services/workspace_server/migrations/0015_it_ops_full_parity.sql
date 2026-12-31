-- Migration 0015: Full WebAdmin IT Ops parity (Privacy Screen hospital fields & IT Duty defaults).
-- Safe and idempotent on both fresh and migrated PostgreSQL 17 databases.

ALTER TABLE privacy_screen_configs
    ADD COLUMN IF NOT EXISTS organization_title VARCHAR(255) NOT NULL DEFAULT 'BỆNH VIỆN ĐA KHOA KHÁNH HÒA',
    ADD COLUMN IF NOT EXISTS message_template TEXT NOT NULL DEFAULT 'Phòng Công nghệ thông tin đang hỗ trợ thiết bị này',
    ADD COLUMN IF NOT EXISTS subtitle VARCHAR(255) NOT NULL DEFAULT 'Vui lòng giữ kết nối để kỹ thuật viên hoàn tất xử lý',
    ADD COLUMN IF NOT EXISTS default_department VARCHAR(255) NOT NULL DEFAULT 'Phòng Công nghệ thông tin',
    ADD COLUMN IF NOT EXISTS auto_enable_mode VARCHAR(32) NOT NULL DEFAULT 'manual';

ALTER TABLE it_duty_settings
    ALTER COLUMN shift_start SET DEFAULT '07:00',
    ALTER COLUMN completed_limit SET DEFAULT 5;
