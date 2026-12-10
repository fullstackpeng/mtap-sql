-- V009：平台治理端在通过业务权限校验后读取租户列表所需的显式 RLS 策略。
-- 仅授予平台执行角色 SELECT；不授予 API 登录角色直读权限。

CREATE POLICY rls_tenants_platform_read ON tenant.tenants
    FOR SELECT TO platform_executor
    USING (true);
