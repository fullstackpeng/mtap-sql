-- V068：db_owner 清理租户公告时需要的 RLS 策略。
CREATE POLICY rls_tenant_announcements_owner ON system.tenant_announcements
    FOR ALL TO db_owner USING (true) WITH CHECK (true);
CREATE POLICY rls_tenant_announcement_receipts_owner ON system.tenant_announcement_receipts
    FOR ALL TO db_owner USING (true) WITH CHECK (true);
