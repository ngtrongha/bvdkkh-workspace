-- BVDKKH Workspace — Managed Devices, Machine Principal Keys, VIP Allowlist & Active User Bindings
-- Zero static device passwords or auto-password columns.

CREATE TABLE IF NOT EXISTS devices (
    id BIGSERIAL PRIMARY KEY,
    device_code VARCHAR(32) NOT NULL UNIQUE,
    machine_guid VARCHAR(128) NOT NULL DEFAULT '',
    hostname VARCHAR(255) NOT NULL DEFAULT '',
    os VARCHAR(255) NOT NULL DEFAULT '',
    cpu VARCHAR(255) NOT NULL DEFAULT '',
    memory VARCHAR(64) NOT NULL DEFAULT '',
    username VARCHAR(255) NOT NULL DEFAULT '',
    agent_version VARCHAR(64) NOT NULL DEFAULT '',
    protocol_version VARCHAR(32) NOT NULL DEFAULT 'v2-workspace',
    ip_address VARCHAR(64) NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    hardware_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    network_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    disabled BOOLEAN NOT NULL DEFAULT FALSE,
    is_online BOOLEAN NOT NULL DEFAULT FALSE,
    conns INTEGER NOT NULL DEFAULT 0,
    is_vip BOOLEAN NOT NULL DEFAULT FALSE,
    department_id UUID REFERENCES departments(id) ON DELETE SET NULL,
    machine_public_key_b64 TEXT,
    machine_key_rotated_at TIMESTAMPTZ,
    last_seen_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_devices_machine_guid ON devices(machine_guid);
CREATE INDEX IF NOT EXISTS idx_devices_is_online ON devices(is_online);
CREATE INDEX IF NOT EXISTS idx_devices_is_vip ON devices(is_vip);
CREATE INDEX IF NOT EXISTS idx_devices_department_id ON devices(department_id);

CREATE TABLE IF NOT EXISTS device_groups (
    id BIGSERIAL PRIMARY KEY,
    guid VARCHAR(64) NOT NULL UNIQUE,
    name VARCHAR(255) NOT NULL,
    owner_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    department_id UUID REFERENCES departments(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS device_group_members (
    group_guid VARCHAR(64) NOT NULL REFERENCES device_groups(guid) ON DELETE CASCADE,
    device_code VARCHAR(32) NOT NULL REFERENCES devices(device_code) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (group_guid, device_code)
);

CREATE INDEX IF NOT EXISTS idx_device_group_members_code ON device_group_members(device_code);

CREATE TABLE IF NOT EXISTS device_admin_access (
    device_code VARCHAR(32) NOT NULL REFERENCES devices(device_code) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    granted_by UUID REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (device_code, user_id)
);

CREATE INDEX IF NOT EXISTS idx_device_admin_access_user ON device_admin_access(user_id);

CREATE TABLE IF NOT EXISTS device_active_users (
    device_code VARCHAR(32) PRIMARY KEY REFERENCES devices(device_code) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_device_id UUID NOT NULL,
    bound_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_heartbeat_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_device_active_users_user
    ON device_active_users(user_id, expires_at DESC);

CREATE TABLE IF NOT EXISTS device_tags (
    id BIGSERIAL PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name VARCHAR(128) NOT NULL,
    color VARCHAR(32) NOT NULL DEFAULT '#0D9488',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, name)
);

CREATE TABLE IF NOT EXISTS user_device_bookmarks (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_code VARCHAR(32) NOT NULL REFERENCES devices(device_code) ON DELETE CASCADE,
    alias VARCHAR(255) NOT NULL DEFAULT '',
    tags JSONB NOT NULL DEFAULT '[]'::jsonb,
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, device_code)
);
