-- V038：租户组织部门只读权限，用于数据范围选择与后续组织页面。
-- 只注册本批已实现的部门列表读取。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:department:list', '查看租户部门', '查看本租户部门树', 'none', true, 'normal', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code = 'tenant:department:list'
ON CONFLICT DO NOTHING;
