-- V055：租户审计查询权限与菜单，并允许平台统一审计读取租户事件。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:audit:list', '查看租户审计', '查看本租户组织、RBAC 与订阅事件', 'none', true, 'normal', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin', 'tenant_auditor')
  AND p.code = 'tenant:audit:list'
ON CONFLICT DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.rbac'),
    'tenant.audit.events', '审计事件', '/audit', 'tenant.audit.events', 'rfid', 'page',
    p.id, 40, TRUE, TRUE
FROM tenant.permissions AS p
WHERE p.code = 'tenant:audit:list'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.audit.events');

-- 平台统一审计需要读取租户 RBAC 事件；平台权限平台审计操作本身单独校验。
CREATE POLICY rls_tenant_rbac_events_platform_read ON tenant.rbac_events
    FOR SELECT TO platform_executor USING (true);
GRANT SELECT ON tenant.rbac_events TO platform_executor;
