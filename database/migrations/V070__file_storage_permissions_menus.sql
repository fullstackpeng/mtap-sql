-- V070：文件存储配置权限与菜单。
-- 平台管理员可维护本地目录和多个 S3 兼容存储；租户上传公告附件统一使用默认存储。

INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:storage:list', '查看文件存储', '查看文件存储配置（不返回密钥）', 'storage', 'normal', false, clock_timestamp(), clock_timestamp()),
    ('platform:storage:update', '维护文件存储', '新增、修改和启用文件存储', 'storage', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:storage:test', '测试文件存储', '测试文件存储目录或 S3 连接', 'storage', 'normal', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM platform.roles AS r CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner' AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code IN ('platform:storage:list', 'platform:storage:update', 'platform:storage:test')
ON CONFLICT DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon, permission_id, sort_order, is_enabled)
SELECT
    (SELECT m.id FROM platform.menus AS m WHERE m.code = 'audit'),
    'platform.storage', '文件存储', 'page', 'storage', '/storage', 'platform.storage', 'db',
    (SELECT p.id FROM platform.permissions AS p WHERE p.code = 'platform:storage:list'),
    45, true
WHERE NOT EXISTS (
    SELECT 1 FROM platform.menus AS m WHERE m.code = 'platform.storage'
);
