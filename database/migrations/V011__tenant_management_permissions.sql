-- V011：平台端租户生命周期权限种子（内置权限走 Versioned）。
-- 仅注册设计文档 04 第 4.10 节列出的平台租户管理权限；关闭为高风险权限。
-- platform_owner 获得全部；operations_admin 获得除关闭外的普通运营权限。

INSERT INTO platform.permissions
    (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:tenant:get', '查看租户详情', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:create', '新建租户', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:update', '编辑租户', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:activate', '激活租户', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:suspend', '暂停租户', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:resume', '恢复租户', 'tenant', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:tenant:close', '关闭租户', 'tenant', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND p.code IN (
      'platform:tenant:get', 'platform:tenant:create', 'platform:tenant:update',
      'platform:tenant:activate', 'platform:tenant:suspend', 'platform:tenant:resume',
      'platform:tenant:close'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'operations_admin'
  AND p.code IN (
      'platform:tenant:get', 'platform:tenant:create', 'platform:tenant:update',
      'platform:tenant:activate', 'platform:tenant:suspend', 'platform:tenant:resume'
  )
ON CONFLICT DO NOTHING;

-- 平台执行角色需要 UPDATE 才能做状态流转与资料更新；INSERT 用于开户。
-- RLS：仅平台治理函数所属角色可见，且仍受权限函数显式校验，不做通用放行。
GRANT USAGE ON SCHEMA api_platform TO platform_executor;
GRANT INSERT, UPDATE ON tenant.tenants TO platform_executor;

CREATE POLICY rls_tenants_platform_write ON tenant.tenants
    FOR UPDATE TO platform_executor
    USING (true) WITH CHECK (true);

CREATE POLICY rls_tenants_platform_insert ON tenant.tenants
    FOR INSERT TO platform_executor
    WITH CHECK (true);
