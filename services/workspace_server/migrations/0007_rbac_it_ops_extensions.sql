-- BVDKKH Workspace — Extended RBAC Permissions for Unified Chat + Remote + IT Ops
-- Adds IT duty eligibility, legacy migration mapping key, full ADMIN_IT permissions,
-- and the seeded IT_TECH system position (without devices:vip_override or manage_users).

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS it_duty_eligible BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS legacy_remote_user_id INTEGER;

CREATE UNIQUE INDEX IF NOT EXISTS uq_users_legacy_remote_user_id
    ON users(legacy_remote_user_id)
    WHERE legacy_remote_user_id IS NOT NULL;

UPDATE positions
SET
    permissions = '["manage_users","manage_departments","manage_positions","view_audit_logs","broadcast_all_hospital","create_department_room","create_group_chat","send_urgent_alert","view_all_users","dashboard:view","devices:view","devices:control","devices:vip_override","device_groups:manage","jobs:manage","packages:manage","support:manage","it_duty:manage","tasks:manage","tasks:work","sessions:view","wallpaper:manage","settings:manage"]'::jsonb,
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000001';

INSERT INTO positions (
    id,
    code,
    name,
    description,
    level,
    is_system,
    permissions,
    default_visibility_scope,
    default_visible_department_ids
)
VALUES (
    '00000000-0000-4000-8000-000000000009',
    'IT_TECH',
    'Kỹ thuật viên CNTT',
    'Hỗ trợ từ xa, xử lý sự cố và triển khai phần mềm nội bộ (không tự động vượt quyền máy VIP).',
    15,
    TRUE,
    '["dashboard:view","devices:view","devices:control","device_groups:manage","jobs:manage","packages:manage","support:manage","tasks:work","sessions:view","create_group_chat","view_all_users"]'::jsonb,
    'all_hospital',
    '[]'::jsonb
)
ON CONFLICT (id) DO NOTHING;
