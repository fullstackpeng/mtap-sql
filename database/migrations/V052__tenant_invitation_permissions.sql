-- V052：租户邀请权限。普通成员邀请只授予 owner/admin。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:invitation:list', '查看邀请', '查看租户成员邀请', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:invitation:create', '签发邀请', '向已有全局账号签发成员邀请', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:invitation:revoke', '撤销邀请', '撤销待处理成员邀请', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN ('tenant:invitation:list', 'tenant:invitation:create', 'tenant:invitation:revoke')
ON CONFLICT DO NOTHING;
