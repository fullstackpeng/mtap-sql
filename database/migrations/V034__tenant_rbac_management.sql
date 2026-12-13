-- V034：租户 RBAC 管理权限与菜单种子。
-- 只注册本批实现的角色、成员授权与权限目录读取能力。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:member:list', '查看租户成员', '查看本租户成员列表', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:permission:list', '查看权限目录', '查看租户可分配权限', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:role:list', '查看租户角色', '查看租户角色与授权', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:role:create', '创建租户角色', '创建自定义租户角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:update', '编辑租户角色', '编辑自定义租户角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:delete', '删除租户角色', '软删除自定义租户角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:restore', '恢复租户角色', '恢复已删除的自定义角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:assign', '分配租户角色', '为租户成员分配角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:revoke', '撤销租户角色', '撤销租户成员角色', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:grant_permission', '配置角色权限', '替换自定义角色的权限集合', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:role:revoke_permission', '撤销角色权限', '撤销自定义角色的权限', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN (
      'tenant:member:list', 'tenant:permission:list',
      'tenant:role:list', 'tenant:role:create', 'tenant:role:update',
      'tenant:role:delete', 'tenant:role:restore',
      'tenant:role:assign', 'tenant:role:revoke',
      'tenant:role:grant_permission', 'tenant:role:revoke_permission'
  )
ON CONFLICT DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code = 'tenant_auditor'
  AND p.code IN ('tenant:member:list', 'tenant:permission:list', 'tenant:role:list')
ON CONFLICT DO NOTHING;

-- 角色/成员授权写入需要锁组织 guard。
GRANT SELECT, UPDATE ON tenant.organization_guards TO tenant_executor;

-- 租户端 RBAC 菜单。
INSERT INTO tenant.menus
    (code, name, route_path, component_key, icon, menu_type, sort_order, is_visible, is_enabled)
VALUES
    ('tenant.rbac', '租户权限', NULL, NULL, 'setting', 'group', 30, TRUE, TRUE)
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.rbac'),
    v.code, v.name, v.route_path, v.component_key, v.icon, 'page',
    p.id, v.sort_order, TRUE, TRUE
FROM (VALUES
    ('tenant.rbac.roles', '角色管理', '/roles', 'tenant.rbac.roles', 'setting', 'tenant:role:list', 10),
    ('tenant.rbac.grants', '成员授权', '/grants', 'tenant.rbac.grants', 'user', 'tenant:role:assign', 20),
    ('tenant.rbac.events', '授权事件', '/rbac-events', 'tenant.rbac.events', 'rfid', 'tenant:role:list', 30)
) AS v(code, name, route_path, component_key, icon, permission_code, sort_order)
JOIN tenant.permissions AS p ON p.code = v.permission_code
WHERE NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = v.code);
