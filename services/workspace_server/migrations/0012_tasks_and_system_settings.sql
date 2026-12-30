-- BVDKKH Workspace — Manual Tasks, Document Analyses (SenOCR/Ollama) & System Settings

CREATE TABLE IF NOT EXISTS manual_tasks (
    id BIGSERIAL PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    status VARCHAR(32) NOT NULL DEFAULT 'open',
    priority VARCHAR(32) NOT NULL DEFAULT 'normal',
    assignee_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    created_by UUID REFERENCES users(id) ON DELETE SET NULL,
    due_at TIMESTAMPTZ,
    daily_sequence INTEGER NOT NULL DEFAULT 0,
    started_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_manual_tasks_status ON manual_tasks(status);
CREATE INDEX IF NOT EXISTS idx_manual_tasks_assignee ON manual_tasks(assignee_user_id);
CREATE INDEX IF NOT EXISTS idx_manual_tasks_created_desc ON manual_tasks(created_at DESC);

CREATE TABLE IF NOT EXISTS manual_task_attachments (
    id BIGSERIAL PRIMARY KEY,
    task_id BIGINT NOT NULL REFERENCES manual_tasks(id) ON DELETE CASCADE,
    kind VARCHAR(16) NOT NULL,
    value TEXT NOT NULL DEFAULT '',
    file_name VARCHAR(255) NOT NULL DEFAULT '',
    disk_name VARCHAR(128) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_manual_task_attachments_task ON manual_task_attachments(task_id);

CREATE TABLE IF NOT EXISTS manual_task_daily_sequences (
    day CHAR(8) PRIMARY KEY,
    sequence INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS manual_task_assignees (
    id BIGSERIAL PRIMARY KEY,
    task_id BIGINT NOT NULL REFERENCES manual_tasks(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    completed_at TIMESTAMPTZ,
    UNIQUE (task_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_manual_task_assignees_user ON manual_task_assignees(user_id);

CREATE TABLE IF NOT EXISTS task_assignment_events (
    id BIGSERIAL PRIMARY KEY,
    task_id BIGINT NOT NULL REFERENCES manual_tasks(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_task_assignment_events_user ON task_assignment_events(user_id);

CREATE TABLE IF NOT EXISTS task_document_analyses (
    id UUID PRIMARY KEY,
    requester_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    file_name VARCHAR(255) NOT NULL,
    status VARCHAR(24) NOT NULL DEFAULT 'queued'
        CHECK (status IN ('queued', 'running', 'completed', 'failed')),
    stage VARCHAR(64) NOT NULL DEFAULT '',
    result_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    error_message TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_task_doc_analyses_status ON task_document_analyses(status);

CREATE TABLE IF NOT EXISTS system_settings (
    key VARCHAR(128) PRIMARY KEY,
    name VARCHAR(255) NOT NULL DEFAULT '',
    value TEXT NOT NULL DEFAULT '',
    updated_by UUID REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
