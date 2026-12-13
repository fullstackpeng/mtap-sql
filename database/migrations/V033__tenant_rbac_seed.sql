-- V033：租户 RBAC 初始权限、内置角色、现有租户回填与租户端订阅读菜单。
-- 只注册本批已实现的订阅读权限；未实现权限不注册。

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:subscription:list', '查看当前订阅', '查看本租户订阅与周期', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:subscription:usage', '查看权益与用量', '查看本租户权益、配额与用量', 'none', true, 'normal', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

-- 现有租户回填四种内置角色。
INSERT INTO tenant.roles (tenant_id, code, name, description, is_builtin, is_enabled)
SELECT t.id, v.code, v.name, v.description, TRUE, TRUE
FROM tenant.tenants AS t
CROSS JOIN (VALUES
    ('tenant_owner', '租户所有者', '租户治理、所有权与授权管理'),
    ('tenant_admin', '租户管理员', '组织、成员与普通授权管理'),
    ('tenant_member', '租户成员', '成员本人最小工作台'),
    ('tenant_auditor', '租户审计员', '授权范围内的审计查询')
) AS v(code, name, description)
ON CONFLICT (tenant_id, code) DO NOTHING;

-- owner/admin 获得订阅读权限。
INSERT INTO tenant.role_permissions
    (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN ('tenant:subscription:list', 'tenant:subscription:usage')
ON CONFLICT DO NOTHING;

-- 现有租户所有者绑定 owner 角色；其他 active 成员绑定 member 角色。
INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
SELECT t.id, t.owner_member_id, r.id
FROM tenant.tenants AS t
JOIN tenant.roles AS r ON r.tenant_id = t.id AND r.code = 'tenant_owner'
WHERE t.owner_member_id IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
SELECT m.tenant_id, m.id, r.id
FROM tenant.members AS m
JOIN tenant.tenants AS t ON t.id = m.tenant_id
JOIN tenant.roles AS r ON r.tenant_id = m.tenant_id AND r.code = 'tenant_member'
WHERE m.status = 'active'
  AND (t.owner_member_id IS NULL OR m.id <> t.owner_member_id)
ON CONFLICT DO NOTHING;

-- 租户端「我的订阅」菜单。
INSERT INTO tenant.menus
    (code, name, route_path, component_key, icon, menu_type, sort_order, is_visible, is_enabled)
VALUES
    ('tenant.subscription', '我的订阅', NULL, NULL, 'dashboard', 'group', 20, TRUE, TRUE)
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.subscription'),
    v.code, v.name, v.route_path, v.component_key, v.icon, 'page',
    p.id, v.sort_order, TRUE, TRUE
FROM (VALUES
    ('tenant.subscription.current', '当前订阅', '/subscription', 'tenant.subscription.current', 'dashboard', 'tenant:subscription:list', 10),
    ('tenant.subscription.entitlements', '权益与用量', '/entitlements', 'tenant.subscription.entitlements', 'db', 'tenant:subscription:usage', 20)
) AS v(code, name, route_path, component_key, icon, permission_code, sort_order)
JOIN tenant.permissions AS p ON p.code = v.permission_code
WHERE NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = v.code);
