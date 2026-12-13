-- V040：成员部门调整权限。
-- 成员部门变更影响数据范围，要求组织管理权限。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:member:update', '调整成员部门', '调整租户成员所属部门', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code = 'tenant:member:update'
ON CONFLICT DO NOTHING;
