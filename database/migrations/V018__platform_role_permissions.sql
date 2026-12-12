-- V018：角色管理权限种子（文档 03 第 3.5 节）。仅注册已实现功能。

INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:role:get', '查看角色详情', 'role', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:create', '创建角色', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:update', '更新角色', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:delete', '删除角色', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:assign', '分配角色', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:revoke', '撤销角色', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:grant_permission', '配置角色权限', 'role', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:owner:manage', '管理所有者', 'owner', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND p.code IN (
      'platform:role:get', 'platform:role:create', 'platform:role:update',
      'platform:role:delete', 'platform:role:assign', 'platform:role:revoke',
      'platform:role:grant_permission', 'platform:owner:manage'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'security_admin'
  AND p.code IN (
      'platform:role:get', 'platform:role:create', 'platform:role:update',
      'platform:role:delete', 'platform:role:assign', 'platform:role:revoke',
      'platform:role:grant_permission'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'auditor' AND p.code = 'platform:role:get'
ON CONFLICT DO NOTHING;
