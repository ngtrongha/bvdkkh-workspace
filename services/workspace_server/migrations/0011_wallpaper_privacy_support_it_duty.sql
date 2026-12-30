-- BVDKKH Workspace — Wallpaper Policy, Privacy Screen, Support Tickets, TV Tokens & IT Duty

CREATE TABLE IF NOT EXISTS wallpaper_configs (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    image_url VARCHAR(500) NOT NULL DEFAULT '/api/wallpaper/image',
    file_path VARCHAR(500) NOT NULL DEFAULT '',
    file_hash VARCHAR(64) NOT NULL DEFAULT '',
    image_width INTEGER NOT NULL DEFAULT 1672,
    image_height INTEGER NOT NULL DEFAULT 941,
    pos_x DOUBLE PRECISION NOT NULL DEFAULT 760.0,
    pos_y DOUBLE PRECISION NOT NULL DEFAULT 101.0,
    max_width DOUBLE PRECISION NOT NULL DEFAULT 265.0,
    font_size DOUBLE PRECISION NOT NULL DEFAULT 32.0,
    text_color VARCHAR(32) NOT NULL DEFAULT '#296AC4',
    updated_by UUID REFERENCES users(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO wallpaper_configs (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS privacy_screen_configs (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    enabled BOOLEAN NOT NULL DEFAULT FALSE,
    default_reason TEXT NOT NULL DEFAULT '',
    updated_by UUID REFERENCES users(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO privacy_screen_configs (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS support_tickets (
    id BIGSERIAL PRIMARY KEY,
    device_code VARCHAR(32) NOT NULL,
    requester_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    department_id UUID REFERENCES departments(id) ON DELETE SET NULL,
    hostname VARCHAR(255) NOT NULL DEFAULT '',
    username VARCHAR(255) NOT NULL DEFAULT '',
    ip_address VARCHAR(64) NOT NULL DEFAULT '',
    os VARCHAR(255) NOT NULL DEFAULT '',
    category VARCHAR(100) NOT NULL DEFAULT 'general',
    priority VARCHAR(32) NOT NULL DEFAULT 'normal' CHECK (priority IN ('normal', 'urgent')),
    description TEXT NOT NULL,
    contact_name VARCHAR(120) NOT NULL DEFAULT '',
    contact_phone VARCHAR(50) NOT NULL DEFAULT '',
    logs TEXT NOT NULL DEFAULT '',
    status VARCHAR(32) NOT NULL DEFAULT 'open'
        CHECK (status IN ('open', 'assigned', 'in_progress', 'resolved', 'closed')),
    assigned_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    assigned_admin VARCHAR(120) NOT NULL DEFAULT '',
    assigned_at TIMESTAMPTZ,
    session_id VARCHAR(255) NOT NULL DEFAULT '',
    started_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    duration_seconds INTEGER NOT NULL DEFAULT 0,
    resolution_note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_device ON support_tickets(device_code);
CREATE INDEX IF NOT EXISTS idx_support_tickets_status ON support_tickets(status);
CREATE INDEX IF NOT EXISTS idx_support_tickets_created_desc ON support_tickets(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_tickets_requester ON support_tickets(requester_user_id);
CREATE INDEX IF NOT EXISTS idx_support_tickets_assigned ON support_tickets(assigned_user_id);

CREATE TABLE IF NOT EXISTS support_tv_tokens (
    id BIGSERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    token_hash CHAR(64) NOT NULL UNIQUE,
    created_by UUID REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_used_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS it_duty_settings (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    shift_start VARCHAR(5) NOT NULL DEFAULT '07:30',
    completed_limit INTEGER NOT NULL DEFAULT 20 CHECK (completed_limit > 0),
    tv_token_hash VARCHAR(64) NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO it_duty_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS it_duty_shifts (
    id BIGSERIAL PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    starts_at TIMESTAMPTZ NOT NULL,
    ends_at TIMESTAMPTZ NOT NULL,
    compensatory_date VARCHAR(10) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (ends_at > starts_at)
);

CREATE INDEX IF NOT EXISTS idx_it_duty_shifts_user ON it_duty_shifts(user_id);
CREATE INDEX IF NOT EXISTS idx_it_duty_shifts_starts ON it_duty_shifts(starts_at);
CREATE INDEX IF NOT EXISTS idx_it_duty_shifts_comp ON it_duty_shifts(compensatory_date);
