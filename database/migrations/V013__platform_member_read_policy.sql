-- V013：平台治理函数读取租户所有者展示名所需的显式只读策略。
-- 仅授予 platform_executor SELECT；API 登录角色仍无直读权限，且函数内校验平台权限。

CREATE POLICY rls_members_platform_read ON tenant.members
    FOR SELECT TO platform_executor
    USING (true);
