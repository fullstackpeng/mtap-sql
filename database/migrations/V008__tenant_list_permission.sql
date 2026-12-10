-- V008：平台端租户列表权限内置种子。系统内置权限走 Versioned。

INSERT INTO platform.permissions
    (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:tenant:list', '查看租户', 'tenant', 'normal', true,
     clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner' AND p.code = 'platform:tenant:list'
ON CONFLICT DO NOTHING;
