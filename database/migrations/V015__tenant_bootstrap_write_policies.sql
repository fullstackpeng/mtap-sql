-- V015：平台开户初始化函数（SECURITY DEFINER 归 db_owner）在 FORCE RLS 下所需的显式写策略。
-- 仅 db_owner 拥有这些策略，API/executor 角色仍受原有策略约束。

CREATE POLICY rls_tenants_bootstrap_update ON tenant.tenants
    FOR UPDATE TO db_owner
    USING (true) WITH CHECK (true);

CREATE POLICY rls_departments_bootstrap_insert ON tenant.departments
    FOR INSERT TO db_owner WITH CHECK (true);

CREATE POLICY rls_invitations_bootstrap_insert ON tenant.invitations
    FOR INSERT TO db_owner WITH CHECK (true);

-- 激活校验函数归 platform_executor，需读取根部门与初始邀请；接受邀请函数还需写成员。
CREATE POLICY rls_departments_platform_read ON tenant.departments
    FOR SELECT TO platform_executor USING (true);

CREATE POLICY rls_members_platform_insert ON tenant.members
    FOR INSERT TO platform_executor WITH CHECK (true);

CREATE POLICY rls_members_platform_update ON tenant.members
    FOR UPDATE TO platform_executor
    USING (true) WITH CHECK (true);

CREATE POLICY rls_guards_bootstrap_select ON tenant.organization_guards
    FOR SELECT TO db_owner USING (true);

CREATE POLICY rls_guards_bootstrap_insert ON tenant.organization_guards
    FOR INSERT TO db_owner WITH CHECK (true);
