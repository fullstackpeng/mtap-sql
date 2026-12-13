-- V065：通知内部写入函数归 db_owner，需明确 RLS 策略。

CREATE POLICY rls_platform_notifications_owner ON system.platform_notifications
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

CREATE POLICY rls_tenant_notifications_owner ON system.tenant_notifications
    FOR ALL TO db_owner USING (true) WITH CHECK (true);
