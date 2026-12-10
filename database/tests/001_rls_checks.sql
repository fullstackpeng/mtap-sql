-- 真实运行时角色验证：默认拒绝、跨租户隔离、API 角色无直读权限。
-- 以可 SET ROLE 的本地管理员执行；SET ROLE 仅用于验证，不是应用行为。

\echo '--- 1. tenant_api 直读业务表应被拒绝 ---'
BEGIN;
SET ROLE tenant_api;
SELECT count(*) FROM tenant.tenants;
ROLLBACK;

\echo '--- 2. tenant_executor 无上下文时应看不到租户行 ---'
BEGIN;
SET ROLE tenant_executor;
SELECT count(*) AS visible_tenants_without_context FROM tenant.tenants;

\echo '--- 3. 设置事务局部上下文后只看到目标租户 ---'
SELECT set_config('app.tenant_id', '1', true);
SELECT count(*) AS visible_tenants_with_context FROM tenant.tenants;
SELECT count(*) AS other_tenant_departments FROM tenant.departments WHERE tenant_id = 2;
ROLLBACK;

\echo '--- 4. common.current_tenant_id 非法输入返回 NULL ---'
SELECT common.current_tenant_id() AS empty_context;
SELECT set_config('app.tenant_id', 'abc', true);
SELECT common.current_tenant_id() AS invalid_context;
