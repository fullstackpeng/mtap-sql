-- V026：平台订阅函数所需的组织 guard 访问。
-- 订阅管理按文档 05 的锁顺序先取得 tenant.organization_guards，再锁订阅行。
-- 该权限仅授予 platform_executor，API 登录角色仍不能直接访问表。

GRANT SELECT, UPDATE ON tenant.organization_guards TO platform_executor;

CREATE POLICY rls_organization_guards_platform ON tenant.organization_guards
    FOR ALL TO platform_executor
    USING (true) WITH CHECK (true);
