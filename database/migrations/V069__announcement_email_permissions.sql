-- V069：公告邮件外发权限。
INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:announcement:send_email', '发送公告邮件', '将平台公告以邮件发送给受众成员', 'announcement', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;
INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM platform.roles AS r CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner' AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code = 'platform:announcement:send_email'
ON CONFLICT DO NOTHING;

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:announcement:send_email', '发送租户公告邮件', '将本租户公告以邮件发送给本租户成员', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;
INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code = 'tenant:announcement:send_email'
ON CONFLICT DO NOTHING;
