-- Migration 0017: Standardize Unified RBAC (Role-Only / Positions = Single Source of Truth)
-- Safe and idempotent on both fresh and upgraded PostgreSQL 17 databases.

-- 1. Seed SUPER_ADMIN system position at level 0 with all 25 canonical domain:action permissions.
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
    '00000000-0000-4000-8000-000000000000',
    'SUPER_ADMIN',
    'Quản trị viên cấp cao',
    'Toàn quyền hệ thống, quản lý tài khoản quản trị, cấu hình máy VIP và bảo mật cấp cao.',
    0,
    TRUE,
    '["users:manage","users:manage_admin","departments:manage","positions:manage","audit:view","directory:view_all","chat:broadcast_all","chat:create_dept_room","chat:create_group","chat:send_urgent","dashboard:view","devices:view","devices:control","devices:vip_override","devices:vip_manage","device_groups:manage","jobs:manage","packages:manage","support:manage","it_duty:manage","tasks:manage","tasks:work","sessions:view","wallpaper:manage","settings:manage"]'::jsonb,
    'all_hospital',
    '[]'::jsonb
)
ON CONFLICT (id) DO UPDATE SET
    code = EXCLUDED.code,
    name = EXCLUDED.name,
    description = EXCLUDED.description,
    level = 0,
    is_system = TRUE,
    permissions = EXCLUDED.permissions,
    default_visibility_scope = 'all_hospital',
    updated_at = NOW();

-- 2. Update remaining seeded system positions with standardized levels & canonical domain:action keys.
-- ADMIN_IT explicitly EXCLUDES users:manage_admin, devices:vip_manage, and devices:vip_override.
UPDATE positions SET
    level = 10,
    is_system = TRUE,
    description = 'Quản trị vận hành CNTT, người dùng cấp thấp hơn, thiết bị, triển khai và cấu hình chung (không quản lý tài khoản Admin/Super Admin hoặc máy VIP).',
    permissions = '["users:manage","departments:manage","positions:manage","audit:view","directory:view_all","chat:broadcast_all","chat:create_dept_room","chat:create_group","chat:send_urgent","dashboard:view","devices:view","devices:control","device_groups:manage","jobs:manage","packages:manage","support:manage","it_duty:manage","tasks:manage","tasks:work","sessions:view","wallpaper:manage","settings:manage"]'::jsonb,
    default_visibility_scope = 'all_hospital',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000001';

UPDATE positions SET
    level = 20,
    is_system = TRUE,
    description = 'Hỗ trợ từ xa, xử lý sự cố và triển khai phần mềm nội bộ (chỉ vào máy VIP khi có trong allowlist).',
    permissions = '["dashboard:view","devices:view","devices:control","device_groups:manage","jobs:manage","packages:manage","support:manage","tasks:work","sessions:view","chat:create_group","directory:view_all"]'::jsonb,
    default_visibility_scope = 'all_hospital',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000009';

UPDATE positions SET
    level = 30,
    is_system = TRUE,
    permissions = '["audit:view","chat:broadcast_all","chat:create_dept_room","chat:create_group","chat:send_urgent","directory:view_all"]'::jsonb,
    default_visibility_scope = 'all_hospital',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000002';

UPDATE positions SET
    level = 40,
    is_system = TRUE,
    permissions = '["chat:create_dept_room","chat:create_group","chat:send_urgent"]'::jsonb,
    default_visibility_scope = 'department_tree',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000003';

UPDATE positions SET
    level = 50,
    is_system = TRUE,
    permissions = '["chat:create_dept_room","chat:create_group","chat:send_urgent"]'::jsonb,
    default_visibility_scope = 'department_tree',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000004';

UPDATE positions SET
    level = 60,
    is_system = TRUE,
    permissions = '["chat:create_group","chat:send_urgent"]'::jsonb,
    default_visibility_scope = 'same_department',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000005';

UPDATE positions SET
    level = 70,
    is_system = TRUE,
    permissions = '["chat:create_group","chat:send_urgent"]'::jsonb,
    default_visibility_scope = 'same_department',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000006';

UPDATE positions SET
    level = 80,
    is_system = TRUE,
    permissions = '["chat:create_group","chat:send_urgent"]'::jsonb,
    default_visibility_scope = 'same_department',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000007';

UPDATE positions SET
    level = 90,
    is_system = TRUE,
    permissions = '["chat:create_group"]'::jsonb,
    default_visibility_scope = 'same_department',
    updated_at = NOW()
WHERE id = '00000000-0000-4000-8000-000000000008';

-- 3. Rewrite legacy snake_case permission keys in all custom positions.
UPDATE positions
SET permissions = COALESCE((
    SELECT jsonb_agg(DISTINCT mapped)
    FROM (
        SELECT CASE elem
            WHEN 'manage_users' THEN 'users:manage'
            WHEN 'manage_departments' THEN 'departments:manage'
            WHEN 'manage_positions' THEN 'positions:manage'
            WHEN 'view_audit_logs' THEN 'audit:view'
            WHEN 'broadcast_all_hospital' THEN 'chat:broadcast_all'
            WHEN 'create_department_room' THEN 'chat:create_dept_room'
            WHEN 'create_group_chat' THEN 'chat:create_group'
            WHEN 'send_urgent_alert' THEN 'chat:send_urgent'
            WHEN 'view_all_users' THEN 'directory:view_all'
            ELSE elem
        END AS mapped
        FROM jsonb_array_elements_text(positions.permissions) AS elem
        WHERE elem <> '*'
    ) sub
), '[]'::jsonb),
    updated_at = NOW()
WHERE is_system = FALSE;

-- 4. Normalize legacy visibility scope value 'department_subtree' -> 'department_tree'.
UPDATE positions
SET default_visibility_scope = 'department_tree', updated_at = NOW()
WHERE default_visibility_scope = 'department_subtree';

UPDATE users
SET visibility_scope_override = 'department_tree', updated_at = NOW()
WHERE visibility_scope_override = 'department_subtree';

-- 5. Backfill users.position_id cleanly so every user maps to a real RBAC position.
UPDATE users
SET position_id = '00000000-0000-4000-8000-000000000000'::uuid,
    role = 'admin',
    is_super_admin = TRUE,
    updated_at = NOW()
WHERE COALESCE(is_super_admin, FALSE) = TRUE
   OR UPPER(employee_code) = 'ADMIN001'
   OR legacy_remote_user_id = 1;

UPDATE users
SET position_id = '00000000-0000-4000-8000-000000000001'::uuid,
    is_super_admin = FALSE,
    updated_at = NOW()
WHERE role = 'admin'
  AND position_id <> '00000000-0000-4000-8000-000000000000'::uuid;

-- Remap users pointing at auto-generated WA_PERM_* junk positions.
UPDATE users u
SET position_id = CASE
    WHEN p.permissions ? 'devices:control' THEN '00000000-0000-4000-8000-000000000009'::uuid
    ELSE '00000000-0000-4000-8000-000000000008'::uuid
END,
    updated_at = NOW()
FROM positions p
WHERE u.position_id = p.id
  AND p.code LIKE 'WA_PERM_%';

-- Backfill any remaining NULL position_id from legacy role.
UPDATE users
SET position_id = CASE role
    WHEN 'admin' THEN '00000000-0000-4000-8000-000000000001'::uuid
    WHEN 'department_head' THEN '00000000-0000-4000-8000-000000000003'::uuid
    WHEN 'doctor' THEN '00000000-0000-4000-8000-000000000006'::uuid
    WHEN 'nurse' THEN '00000000-0000-4000-8000-000000000007'::uuid
    ELSE '00000000-0000-4000-8000-000000000008'::uuid
END
WHERE position_id IS NULL;

-- Delete orphaned WA_PERM_* rows now that no user references them.
DELETE FROM positions
WHERE code LIKE 'WA_PERM_%'
  AND NOT EXISTS (SELECT 1 FROM users u WHERE u.position_id = positions.id);

-- 6. Enforce NOT NULL + ON DELETE RESTRICT foreign key on users.position_id.
ALTER TABLE users
    ALTER COLUMN position_id SET NOT NULL;

DO $$
DECLARE
    fk_name TEXT;
BEGIN
    SELECT c.conname INTO fk_name
    FROM pg_constraint c
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
    WHERE c.conrelid = 'users'::regclass
      AND c.contype = 'f'
      AND a.attname = 'position_id'
    LIMIT 1;

    IF fk_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE users DROP CONSTRAINT %I', fk_name);
    END IF;
END
$$;

ALTER TABLE users
    ADD CONSTRAINT fk_users_position_id
    FOREIGN KEY (position_id) REFERENCES positions(id) ON DELETE RESTRICT;
