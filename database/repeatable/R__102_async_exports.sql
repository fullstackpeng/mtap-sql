-- R__102：公告阅读异步导出任务与 Worker 处理辅助函数。

GRANT EXECUTE ON FUNCTION system.enqueue_event(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, INTEGER) TO platform_executor, tenant_executor;
GRANT EXECUTE ON FUNCTION system.announcement_read_details(BIGINT, INTEGER) TO worker_api;

CREATE OR REPLACE FUNCTION system.tenant_announcement_read_details(
    p_tenant_id       BIGINT,
    p_announcement_id BIGINT,
    p_limit           INTEGER DEFAULT 100000
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_rows JSONB;
BEGIN
    IF p_tenant_id IS NULL OR p_announcement_id IS NULL
       OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100000 THEN
        RETURN '[]'::JSONB;
    END IF;

    SELECT coalesce(jsonb_agg(row_data ORDER BY read_at DESC), '[]'::JSONB)
    INTO v_rows
    FROM (
        SELECT r.read_at,
               jsonb_build_object(
                   'member_id', r.member_id::TEXT,
                   'username', (
                       SELECT i.value FROM auth.identities AS i
                       WHERE i.user_id = m.user_id AND i.kind = 'username' LIMIT 1
                   ),
                   'display_name', coalesce(m.display_name, u.display_name),
                   'read_at', to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
               ) AS row_data
        FROM system.tenant_announcement_receipts AS r
        JOIN tenant.members AS m ON m.tenant_id = r.tenant_id AND m.id = r.member_id
        JOIN auth.users AS u ON u.id = m.user_id
        WHERE r.tenant_id = p_tenant_id AND r.announcement_id = p_announcement_id
        ORDER BY r.read_at DESC
        LIMIT p_limit
    ) AS rows;

    RETURN v_rows;
END
$function$;
ALTER FUNCTION system.tenant_announcement_read_details(BIGINT, BIGINT, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.tenant_announcement_read_details(BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.tenant_announcement_read_details(BIGINT, BIGINT, INTEGER) TO tenant_executor, worker_api;

CREATE OR REPLACE FUNCTION api_platform.create_announcement_export(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_announcement_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_job_id BIGINT;
    v_event  JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM system.announcements WHERE id = p_announcement_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    INSERT INTO system.export_jobs
        (context_type, tenant_id, job_type, resource_id, requester_user_id, requester_member_id)
    VALUES
        ('platform', NULL, 'announcement_reads', p_announcement_id,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT)
    RETURNING id INTO v_job_id;

    v_event := system.enqueue_event(
        gen_random_uuid(),
        'announcement.export',
        'announcement-export:' || v_job_id::TEXT,
        jsonb_build_object('job_id', v_job_id::TEXT, 'context_type', 'platform'),
        NULL,
        5
    );
    IF NOT (v_event->>'ok')::BOOLEAN THEN
        RETURN v_event;
    END IF;

    RETURN jsonb_build_object('ok', true, 'job_id', v_job_id::TEXT, 'status', 'queued');
END
$function$;
ALTER FUNCTION api_platform.create_announcement_export(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_announcement_export(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_announcement_export(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.create_tenant_announcement_export(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_job_id BIGINT;
    v_event  JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF NOT EXISTS (
        SELECT 1 FROM system.tenant_announcements
        WHERE tenant_id = p_tenant_id AND id = p_announcement_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    INSERT INTO system.export_jobs
        (context_type, tenant_id, job_type, resource_id, requester_user_id, requester_member_id)
    VALUES
        ('tenant', p_tenant_id, 'announcement_reads', p_announcement_id,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT)
    RETURNING id INTO v_job_id;

    v_event := system.enqueue_event(
        gen_random_uuid(),
        'announcement.export',
        'announcement-export:' || v_job_id::TEXT,
        jsonb_build_object('job_id', v_job_id::TEXT, 'context_type', 'tenant', 'tenant_id', p_tenant_id::TEXT),
        NULL,
        5
    );
    IF NOT (v_event->>'ok')::BOOLEAN THEN
        RETURN v_event;
    END IF;

    RETURN jsonb_build_object('ok', true, 'job_id', v_job_id::TEXT, 'status', 'queued');
END
$function$;
ALTER FUNCTION api_tenant.create_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_platform.get_announcement_export(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_job_id            BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_job  system.export_jobs%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO v_job FROM system.export_jobs
    WHERE id = p_job_id
      AND context_type = 'platform'
      AND requester_user_id = (v_auth->>'user_id')::BIGINT;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'job_id', v_job.id::TEXT,
        'status', v_job.status,
        'resource_id', v_job.resource_id::TEXT,
        'file_id', v_job.file_id::TEXT,
        'file_name', v_job.file_name,
        'error', v_job.error_code,
        'created_at', to_char(v_job.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'finished_at', CASE WHEN v_job.finished_at IS NULL THEN NULL
                            ELSE to_char(v_job.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
    );
END
$function$;
ALTER FUNCTION api_platform.get_announcement_export(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_announcement_export(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_announcement_export(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.get_tenant_announcement_export(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_job_id            BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_job  system.export_jobs%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_job FROM system.export_jobs
    WHERE id = p_job_id
      AND context_type = 'tenant'
      AND tenant_id = p_tenant_id
      AND requester_user_id = (v_auth->>'user_id')::BIGINT;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'job_id', v_job.id::TEXT,
        'status', v_job.status,
        'resource_id', v_job.resource_id::TEXT,
        'file_id', v_job.file_id::TEXT,
        'file_name', v_job.file_name,
        'error', v_job.error_code,
        'created_at', to_char(v_job.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'finished_at', CASE WHEN v_job.finished_at IS NULL THEN NULL
                            ELSE to_char(v_job.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
    );
END
$function$;
ALTER FUNCTION api_tenant.get_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_tenant_announcement_export(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION system.get_export_job(
    p_job_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_job   system.export_jobs%ROWTYPE;
    v_title TEXT;
BEGIN
    SELECT * INTO v_job FROM system.export_jobs WHERE id = p_job_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;

    IF v_job.context_type = 'platform' THEN
        SELECT title INTO v_title FROM system.announcements WHERE id = v_job.resource_id;
    ELSE
        SELECT title INTO v_title FROM system.tenant_announcements
        WHERE tenant_id = v_job.tenant_id AND id = v_job.resource_id;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'job_id', v_job.id::TEXT,
        'context_type', v_job.context_type,
        'tenant_id', v_job.tenant_id::TEXT,
        'job_type', v_job.job_type,
        'resource_id', v_job.resource_id::TEXT,
        'requester_user_id', v_job.requester_user_id::TEXT,
        'status', v_job.status,
        'title', v_title,
        'file_id', v_job.file_id::TEXT,
        'file_name', v_job.file_name
    );
END
$function$;
ALTER FUNCTION system.get_export_job(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.get_export_job(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.get_export_job(BIGINT) TO worker_api;

CREATE OR REPLACE FUNCTION system.start_export_job(
    p_job_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    UPDATE system.export_jobs
    SET status = CASE WHEN status = 'ready' THEN 'ready' ELSE 'processing' END,
        started_at = coalesce(started_at, clock_timestamp()),
        error_code = NULL,
        version = version + 1
    WHERE id = p_job_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;
    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION system.start_export_job(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.start_export_job(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.start_export_job(BIGINT) TO worker_api;

CREATE OR REPLACE FUNCTION system.fail_export_job(
    p_job_id     BIGINT,
    p_error_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    UPDATE system.export_jobs
    SET status = 'failed', error_code = left(coalesce(p_error_code, 'EXPORT_FAILED'), 100),
        finished_at = clock_timestamp(), version = version + 1
    WHERE id = p_job_id AND status <> 'ready';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;
    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION system.fail_export_job(BIGINT, TEXT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.fail_export_job(BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.fail_export_job(BIGINT, TEXT) TO worker_api;

CREATE OR REPLACE FUNCTION system.finish_export_job(
    p_job_id       BIGINT,
    p_storage_id   BIGINT,
    p_object_key   TEXT,
    p_file_name    TEXT,
    p_content_type TEXT,
    p_size_bytes   BIGINT,
    p_sha256       BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_job    system.export_jobs%ROWTYPE;
    v_file_id BIGINT;
BEGIN
    SELECT * INTO v_job FROM system.export_jobs WHERE id = p_job_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;
    IF v_job.status = 'ready' THEN
        RETURN jsonb_build_object('ok', true, 'file_id', v_job.file_id::TEXT,
                                  'file_name', v_job.file_name);
    END IF;
    IF p_storage_id IS NULL OR p_object_key IS NULL OR btrim(p_object_key) = ''
       OR p_file_name IS NULL OR btrim(p_file_name) = ''
       OR p_content_type IS NULL OR p_size_bytes IS NULL OR p_size_bytes < 1
       OR p_sha256 IS NULL OR octet_length(p_sha256) <> 32
       OR NOT system.file_storage_enabled(p_storage_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF v_job.context_type = 'platform' THEN
        INSERT INTO system.platform_files
            (storage_id, object_key, original_name, content_type, size_bytes, sha256, uploaded_by)
        VALUES
            (p_storage_id, p_object_key, btrim(p_file_name), p_content_type,
             p_size_bytes, p_sha256, v_job.requester_user_id)
        RETURNING id INTO v_file_id;
    ELSE
        INSERT INTO system.tenant_files
            (tenant_id, storage_id, object_key, original_name, content_type, size_bytes, sha256, uploaded_by)
        VALUES
            (v_job.tenant_id, p_storage_id, p_object_key, btrim(p_file_name), p_content_type,
             p_size_bytes, p_sha256, v_job.requester_user_id)
        RETURNING id INTO v_file_id;
    END IF;

    UPDATE system.export_jobs
    SET status = 'ready', file_id = v_file_id, file_name = btrim(p_file_name),
        error_code = NULL, finished_at = clock_timestamp(), version = version + 1
    WHERE id = p_job_id;

    RETURN jsonb_build_object('ok', true, 'file_id', v_file_id::TEXT,
                              'file_name', btrim(p_file_name));
END
$function$;
ALTER FUNCTION system.finish_export_job(BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.finish_export_job(BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.finish_export_job(BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) TO worker_api;
