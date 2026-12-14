-- V074：Worker 受控导出所需的 db_owner RLS 策略。
-- FORCE RLS 同样约束表所有者；Worker 通过 db_owner 所有函数读写任务与租户文件。

CREATE POLICY rls_export_jobs_owner ON system.export_jobs
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

CREATE POLICY rls_tenant_files_owner ON system.tenant_files
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

CREATE POLICY rls_tenant_announcement_files_owner ON system.tenant_announcement_files
    FOR ALL TO db_owner USING (true) WITH CHECK (true);
