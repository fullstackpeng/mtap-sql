-- V046：租户成员状态管理权限。
-- 暂停不减配额，恢复不减配额；移除释放成员配额。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:member:suspend', '暂停成员', '暂停租户成员', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:member:resume', '恢复成员', '恢复已暂停成员', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:member:remove', '移除成员', '移除租户成员', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN ('tenant:member:suspend', 'tenant:member:resume', 'tenant:member:remove')
ON CONFLICT DO NOTHING;
