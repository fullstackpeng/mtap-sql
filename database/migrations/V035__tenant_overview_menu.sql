-- V035：租户端工作台菜单与动态菜单权限。
-- 工作台对所有内置角色可见；菜单树由受控函数按成员权限过滤。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:overview:view', '查看租户工作台', '访问租户工作台概览', 'none', true, 'normal', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND p.code = 'tenant:overview:view'
ON CONFLICT DO NOTHING;

INSERT INTO tenant.menus
    (code, name, route_path, component_key, icon, menu_type, permission_id,
     sort_order, is_visible, is_enabled)
SELECT
    'tenant.overview', '工作台概览', '/', 'tenant.overview', 'overview', 'page',
    p.id, 0, TRUE, TRUE
FROM tenant.permissions AS p
WHERE p.code = 'tenant:overview:view'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.overview');
