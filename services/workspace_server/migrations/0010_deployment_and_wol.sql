-- BVDKKH Workspace — Software Deployment, Agent Heartbeats & Wake-on-LAN Logs

CREATE TABLE IF NOT EXISTS deployment_packages (
    id BIGSERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    version VARCHAR(64) NOT NULL,
    file_name VARCHAR(255) NOT NULL,
    file_path VARCHAR(500) NOT NULL,
    file_size BIGINT NOT NULL DEFAULT 0 CHECK (file_size >= 0),
    sha256 CHAR(64) NOT NULL,
    os VARCHAR(64) NOT NULL DEFAULT 'windows',
    architecture VARCHAR(64) NOT NULL DEFAULT 'x64',
    install_command VARCHAR(1000) NOT NULL,
    uninstall_command VARCHAR(1000) NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    pre_check_reg_key VARCHAR(500) NOT NULL DEFAULT '',
    pre_check_reg_value VARCHAR(255) NOT NULL DEFAULT '',
    pre_check_reg_type VARCHAR(64) NOT NULL DEFAULT '',
    pre_check_reg_compare VARCHAR(64) NOT NULL DEFAULT '',
    pre_check_reg_expected VARCHAR(255) NOT NULL DEFAULT '',
    sample_path VARCHAR(500) NOT NULL DEFAULT '',
    created_by UUID REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS deployment_jobs (
    id BIGSERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    package_id BIGINT NOT NULL REFERENCES deployment_packages(id),
    target_type VARCHAR(32) NOT NULL CHECK (target_type IN ('device', 'group', 'all')),
    status VARCHAR(32) NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'running', 'completed', 'cancelled')),
    scheduled_at TIMESTAMPTZ,
    timeout_seconds INTEGER NOT NULL DEFAULT 3600 CHECK (timeout_seconds > 0),
    retry_count INTEGER NOT NULL DEFAULT 3 CHECK (retry_count >= 0),
    reboot_policy VARCHAR(32) NOT NULL DEFAULT 'none'
        CHECK (reboot_policy IN ('none', 'need_reboot', 'reboot')),
    created_by UUID REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_deployment_jobs_package ON deployment_jobs(package_id);
CREATE INDEX IF NOT EXISTS idx_deployment_jobs_status ON deployment_jobs(status);

CREATE TABLE IF NOT EXISTS deployment_targets (
    id BIGSERIAL PRIMARY KEY,
    job_id BIGINT NOT NULL REFERENCES deployment_jobs(id) ON DELETE CASCADE,
    device_code VARCHAR(32) NOT NULL DEFAULT '',
    group_guid VARCHAR(64) NOT NULL DEFAULT '',
    status VARCHAR(32) NOT NULL DEFAULT 'pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_deployment_targets_job ON deployment_targets(job_id);
CREATE INDEX IF NOT EXISTS idx_deployment_targets_device ON deployment_targets(device_code);

CREATE TABLE IF NOT EXISTS deployment_results (
    id BIGSERIAL PRIMARY KEY,
    job_id BIGINT NOT NULL REFERENCES deployment_jobs(id) ON DELETE CASCADE,
    device_code VARCHAR(32) NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'pending',
    exit_code INTEGER NOT NULL DEFAULT 0,
    message TEXT NOT NULL DEFAULT '',
    need_reboot BOOLEAN NOT NULL DEFAULT FALSE,
    started_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    retry_count INTEGER NOT NULL DEFAULT 0,
    UNIQUE (job_id, device_code)
);

CREATE INDEX IF NOT EXISTS idx_deployment_results_device ON deployment_results(device_code);

CREATE TABLE IF NOT EXISTS deployment_logs (
    id BIGSERIAL PRIMARY KEY,
    job_id BIGINT NOT NULL REFERENCES deployment_jobs(id) ON DELETE CASCADE,
    device_code VARCHAR(32) NOT NULL,
    log_type VARCHAR(32) NOT NULL CHECK (log_type IN ('stdout', 'stderr', 'system')),
    content TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_deployment_logs_job_device
    ON deployment_logs(job_id, device_code, created_at ASC);

CREATE TABLE IF NOT EXISTS agent_heartbeats (
    device_code VARCHAR(32) PRIMARY KEY,
    agent_version VARCHAR(64) NOT NULL DEFAULT '',
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    os VARCHAR(255) NOT NULL DEFAULT '',
    hostname VARCHAR(255) NOT NULL DEFAULT '',
    ip_address VARCHAR(64) NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_agent_heartbeats_last_seen ON agent_heartbeats(last_seen_at DESC);

CREATE TABLE IF NOT EXISTS wol_logs (
    id BIGSERIAL PRIMARY KEY,
    sender_id VARCHAR(100) NOT NULL DEFAULT '',
    sender_ip VARCHAR(64) NOT NULL DEFAULT '',
    operator_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    operator_name VARCHAR(120) NOT NULL DEFAULT '',
    device_code VARCHAR(32) NOT NULL DEFAULT '',
    hostname VARCHAR(255) NOT NULL DEFAULT '',
    macs TEXT NOT NULL DEFAULT '',
    subnet VARCHAR(32) NOT NULL DEFAULT '',
    job_status VARCHAR(32) NOT NULL DEFAULT '',
    relay_device_code VARCHAR(32) NOT NULL DEFAULT '',
    relay_hostname VARCHAR(255) NOT NULL DEFAULT '',
    relay_ip VARCHAR(64) NOT NULL DEFAULT '',
    relay_status VARCHAR(32) NOT NULL DEFAULT '',
    method VARCHAR(16) NOT NULL DEFAULT '',
    sent_count INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(32) NOT NULL DEFAULT 'queued',
    boot_status VARCHAR(32) NOT NULL DEFAULT 'pending',
    boot_duration_sec INTEGER NOT NULL DEFAULT 0,
    woken_at TIMESTAMPTZ,
    detail TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wol_logs_device_time ON wol_logs(device_code, created_at DESC);
