-- R__104：导出完成通知与导出任务/文件保留期清理。

CREATE OR REPLACE FUNCTION system.notify_export_ready(
    p_job_id          BIGINT,
    p_retention_days  INTEGER DEFAULT 7
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_job       system.export_jobs%ROWTYPE;
    v_title     TEXT;
    v_event_key TEXT;
    v_action    JSONB;
BEGIN
    SELECT * INTO v_job FROM system.export_jobs WHERE id = p_job_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'EXPORT_JOB_NOT_FOUND');
    END IF;
    IF v_job.status <> 'ready' OR v_job.file_id IS NULL THEN
        RETURN jsonb_build_object('ok', true, 'skipped', true);
    END IF;

    v_event_key := 'announcement.export:' || v_job.id::TEXT;
    v_action := jsonb_build_object(
        'context', v_job.context_type,
        'job_id', v_job.id::TEXT,
        'file_id', v_job.file_id::TEXT,
        'file_name', v_job.file_name,
        'tenant_id', v_job.tenant_id::TEXT,
        'announcement_id', v_job.resource_id::TEXT
    );

    IF v_job.context_type = 'platform' THEN
        IF v_job.requester_member_id IS NULL THEN
            RETURN jsonb_build_object('ok', true, 'skipped', true);
        END IF;
        SELECT title INTO v_title FROM system.announcements WHERE id = v_job.resource_id;
        RETURN system.create_platform_notification(
            v_job.requester_member_id,
            v_event_key,
            'announcement',
            '公告阅读导出已完成',
            '公告「' || coalesce(v_title, '') || '」的阅读明细已生成，点击查看并下载。',
            'announcement.export',
            v_action,
            clock_timestamp() + make_interval(days => least(greatest(p_retention_days, 1), 365))
        );
    END IF;

    IF v_job.requester_member_id IS NULL THEN
        RETURN jsonb_build_object('ok', true, 'skipped', true);
    END IF;
    SELECT title INTO v_title FROM system.tenant_announcements
    WHERE tenant_id = v_job.tenant_id AND id = v_job.resource_id;
    RETURN system.create_tenant_notification(
        v_job.tenant_id,
        v_job.requester_member_id,
        v_event_key,
        'announcement',
        '公告阅读导出已完成',
        '公告「' || coalesce(v_title, '') || '」的阅读明细已生成，点击查看并下载。',
        'announcement.export',
        v_action,
        clock_timestamp() + make_interval(days => least(greatest(p_retention_days, 1), 365))
    );
END
$function$;
ALTER FUNCTION system.notify_export_ready(BIGINT, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.notify_export_ready(BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.notify_export_ready(BIGINT, INTEGER) TO worker_api;

CREATE OR REPLACE FUNCTION system.list_expired_export_jobs(
    p_retention_days INTEGER DEFAULT 7,
    p_limit          INTEGER DEFAULT 100
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_cutoff TIMESTAMPTZ;
    v_items  JSONB;
BEGIN
    IF p_retention_days IS NULL OR p_retention_days NOT BETWEEN 1 AND 365
       OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 1000 THEN
        RETURN '[]'::JSONB;
    END IF;
    v_cutoff := clock_timestamp() - make_interval(days => p_retention_days);

    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'job_id', j.id::TEXT,
        'context_type', j.context_type,
        'tenant_id', j.tenant_id::TEXT,
        'status', j.status,
        'file_id', j.file_id::TEXT,
        'file_name', j.file_name,
        'storage_id', CASE
            WHEN j.file_id IS NULL THEN NULL
            WHEN j.context_type = 'platform' THEN (
                SELECT f.storage_id::TEXT FROM system.platform_files AS f WHERE f.id = j.file_id
            )
            ELSE (
                SELECT f.storage_id::TEXT FROM system.tenant_files AS f
                WHERE f.tenant_id = j.tenant_id AND f.id = j.file_id
            )
        END,
        'object_key', CASE
            WHEN j.file_id IS NULL THEN NULL
            WHEN j.context_type = 'platform' THEN (
                SELECT f.object_key FROM system.platform_files AS f WHERE f.id = j.file_id
            )
            ELSE (
                SELECT f.object_key FROM system.tenant_files AS f
                WHERE f.tenant_id = j.tenant_id AND f.id = j.file_id
            )
        END
    ) ORDER BY j.id), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT * FROM system.export_jobs
        WHERE created_at < v_cutoff
          AND status <> 'processing'
        ORDER BY id
        LIMIT p_limit
    ) AS j;

    RETURN v_items;
END
$function$;
ALTER FUNCTION system.list_expired_export_jobs(INTEGER, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.list_expired_export_jobs(INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.list_expired_export_jobs(INTEGER, INTEGER) TO worker_api;

CREATE OR REPLACE FUNCTION system.complete_export_cleanup(
    p_job_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_job system.export_jobs%ROWTYPE;
BEGIN
    SELECT * INTO v_job FROM system.export_jobs WHERE id = p_job_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', true, 'skipped', true);
    END IF;

    IF v_job.file_id IS NOT NULL THEN
        IF v_job.context_type = 'platform' THEN
            DELETE FROM system.platform_files WHERE id = v_job.file_id;
        ELSE
            DELETE FROM system.tenant_files
            WHERE tenant_id = v_job.tenant_id AND id = v_job.file_id;
        END IF;
    END IF;

    DELETE FROM system.export_jobs WHERE id = p_job_id;
    RETURN jsonb_build_object('ok', true, 'job_id', p_job_id::TEXT);
END
$function$;
ALTER FUNCTION system.complete_export_cleanup(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.complete_export_cleanup(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.complete_export_cleanup(BIGINT) TO worker_api;
