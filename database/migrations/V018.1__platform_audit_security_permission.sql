-- V018.1：为全新安装补齐版本迁移依赖。
-- V019 的内置菜单（平台审计 -> 安全事件）引用 platform:audit:security，
-- 但该权限在 V020 才创建，导致全新安装时 permission_id 为 NULL 并触发 ck_menus_page。
-- 这里提前注册权限与角色关联；V020 继续以 ON CONFLICT 幂等写入。

INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:audit:security', '查看安全事件', 'audit', 'normal', true, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code IN ('platform_owner', 'auditor')
  AND p.code = 'platform:audit:security'
ON CONFLICT DO NOTHING;
