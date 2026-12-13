-- V053：邀请接受入口在无租户上下文时只允许读取/更新目标账号自己的待处理邀请。
-- GUC 由受控 api_auth.accept_tenant_invitation 在验证会话后设置。

CREATE POLICY rls_invitations_accept_select ON tenant.invitations
    FOR SELECT TO tenant_executor
    USING (
        target_user_id = NULLIF(current_setting('app.invitation_target_user_id', true), '')::BIGINT
    );

CREATE POLICY rls_invitations_accept_update ON tenant.invitations
    FOR UPDATE TO tenant_executor
    USING (
        target_user_id = NULLIF(current_setting('app.invitation_target_user_id', true), '')::BIGINT
    )
    WITH CHECK (
        target_user_id = NULLIF(current_setting('app.invitation_target_user_id', true), '')::BIGINT
    );
