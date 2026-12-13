-- V039：租户部门管理权限与组织菜单。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:department:create', '创建部门', '创建租户部门', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:department:update', '编辑部门', '编辑部门名称与排序', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:department:move', '移动部门', '调整部门父级', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:department:delete', '删除部门', '软删除空部门', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:department:restore', '恢复部门', '恢复已删除部门', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN (
      'tenant:department:create', 'tenant:department:update',
      'tenant:department:move', 'tenant:department:delete',
      'tenant:department:restore'
  )
ON CONFLICT DO NOTHING;

INSERT INTO tenant.menus
    (code, name, route_path, component_key, icon, menu_type, sort_order, is_visible, is_enabled)
VALUES
    ('tenant.organization', '组织管理', NULL, NULL, 'user', 'group', 10, TRUE, TRUE)
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.organization'),
    'tenant.organization.departments', '部门管理', '/departments',
    'tenant.organization.departments', 'wms', 'page', p.id, 10, TRUE, TRUE
FROM tenant.permissions AS p
WHERE p.code = 'tenant:department:list'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.organization.departments');
