-- Encrypted per-machine managed password (AES-256-GCM envelope) and IP lookup index.
ALTER TABLE devices
    ADD COLUMN IF NOT EXISTS managed_password_ciphertext BYTEA,
    ADD COLUMN IF NOT EXISTS managed_password_nonce BYTEA,
    ADD COLUMN IF NOT EXISTS managed_password_key_version SMALLINT,
    ADD COLUMN IF NOT EXISTS managed_password_updated_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_devices_ip_address ON devices(ip_address);
