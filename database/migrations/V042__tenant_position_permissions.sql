-- V042：租户岗位权限与组织菜单。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:position:list', '查看岗位', '查看租户岗位', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:position:create', '创建岗位', '创建租户岗位', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:position:update', '编辑岗位', '编辑租户岗位', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:position:delete', '删除岗位', '软删除空岗位', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:position:assign', '分配岗位', '为成员分配岗位', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN (
      'tenant:position:list', 'tenant:position:create', 'tenant:position:update',
      'tenant:position:delete', 'tenant:position:assign'
  )
ON CONFLICT DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.organization'),
    'tenant.organization.positions', '岗位管理', '/positions',
    'tenant.organization.positions', 'setting', 'page', p.id, 20, TRUE, TRUE
FROM tenant.permissions AS p
WHERE p.code = 'tenant:position:list'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.organization.positions');
