-- V073：公告阅读异步导出任务。
-- 任务只保存元数据，CSV 由 Worker 生成并写入默认文件存储。

CREATE TABLE system.export_jobs (
    id                  BIGINT GENERATED ALWAYS AS IDENTITY,
    context_type        TEXT        NOT NULL,
    tenant_id           BIGINT      REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    job_type            TEXT        NOT NULL,
    resource_id         BIGINT      NOT NULL,
    requester_user_id   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    requester_member_id BIGINT,
    status              TEXT        NOT NULL DEFAULT 'queued',
    file_id             BIGINT,
    file_name           TEXT,
    error_code          TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    started_at          TIMESTAMPTZ,
    finished_at         TIMESTAMPTZ,
    version             INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_export_jobs PRIMARY KEY (id),
    CONSTRAINT ck_export_jobs_context CHECK (context_type IN ('platform', 'tenant')),
    CONSTRAINT ck_export_jobs_owner CHECK (
        (context_type = 'platform' AND tenant_id IS NULL)
        OR (context_type = 'tenant' AND tenant_id IS NOT NULL)
    ),
    CONSTRAINT ck_export_jobs_type CHECK (job_type IN ('announcement_reads')),
    CONSTRAINT ck_export_jobs_status CHECK (status IN ('queued', 'processing', 'ready', 'failed')),
    CONSTRAINT ck_export_jobs_ready CHECK ((status = 'ready') = (file_id IS NOT NULL)),
    CONSTRAINT ck_export_jobs_version CHECK (version > 0)
);
CREATE INDEX idx_export_jobs_owner
    ON system.export_jobs (context_type, tenant_id, requester_user_id, created_at DESC, id DESC);
CREATE INDEX idx_export_jobs_status ON system.export_jobs (status, created_at, id);

ALTER TABLE system.export_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.export_jobs FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_export_jobs_platform ON system.export_jobs
    FOR ALL TO platform_executor
    USING (context_type = 'platform')
    WITH CHECK (context_type = 'platform');
CREATE POLICY rls_export_jobs_tenant ON system.export_jobs
    FOR ALL TO tenant_executor
    USING (context_type = 'tenant' AND tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT)
    WITH CHECK (context_type = 'tenant' AND tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT);

ALTER TABLE system.export_jobs OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE ON system.export_jobs TO platform_executor, tenant_executor;
GRANT USAGE ON SEQUENCE system.export_jobs_id_seq TO platform_executor, tenant_executor;
REVOKE ALL ON system.export_jobs FROM PUBLIC;
