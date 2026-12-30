-- BVDKKH Workspace — Remote Support Sessions & File Transfer Logs

CREATE TABLE IF NOT EXISTS remote_sessions (
    id UUID PRIMARY KEY,
    session_code VARCHAR(64) NOT NULL UNIQUE,
    actor_user_id UUID NOT NULL REFERENCES users(id),
    target_device_code VARCHAR(32) NOT NULL REFERENCES devices(device_code),
    active_target_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    mode VARCHAR(24) NOT NULL CHECK (mode IN ('desktop', 'file', 'view_only')),
    is_vip_target BOOLEAN NOT NULL DEFAULT FALSE,
    support_ticket_id BIGINT,
    source_ip INET,
    status VARCHAR(24) NOT NULL CHECK (status IN ('issued', 'active', 'ended', 'rejected', 'expired')),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at TIMESTAMPTZ,
    duration_seconds INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_remote_sessions_actor_time
    ON remote_sessions(actor_user_id, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_remote_sessions_target_time
    ON remote_sessions(target_device_code, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_remote_sessions_status
    ON remote_sessions(status);

CREATE TABLE IF NOT EXISTS file_transfer_logs (
    id BIGSERIAL PRIMARY KEY,
    remote_session_id UUID REFERENCES remote_sessions(id) ON DELETE SET NULL,
    actor_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    device_code VARCHAR(32) NOT NULL,
    direction VARCHAR(16) NOT NULL CHECK (direction IN ('upload', 'download')),
    is_file BOOLEAN NOT NULL DEFAULT TRUE,
    path TEXT NOT NULL,
    size_bytes BIGINT NOT NULL DEFAULT 0 CHECK (size_bytes >= 0),
    info TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_file_transfer_logs_device_time
    ON file_transfer_logs(device_code, created_at DESC);
