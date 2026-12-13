-- V067：公告导出与保留期清理权限。

INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:announcement:export', '导出公告阅读明细', '导出平台公告阅读明细', 'announcement', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:announcement:cleanup', '清理公告保留数据', '清理超过保留期的公告与阅读记录', 'announcement', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM platform.roles AS r CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner' AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code IN ('platform:announcement:export', 'platform:announcement:cleanup')
ON CONFLICT DO NOTHING;

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:announcement:export', '导出租户公告阅读明细', '导出本租户公告阅读明细', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code = 'tenant:announcement:export'
ON CONFLICT DO NOTHING;
