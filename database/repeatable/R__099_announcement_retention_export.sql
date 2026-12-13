-- R__099：公告保留期清理与阅读明细导出。

CREATE OR REPLACE FUNCTION system.cleanup_announcements(
    p_limit         INTEGER DEFAULT 500,
    p_retention_days INTEGER DEFAULT 365
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_cutoff TIMESTAMPTZ;
    v_platform_count INTEGER := 0;
    v_tenant_count INTEGER := 0;
BEGIN
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 5000
       OR p_retention_days IS NULL OR p_retention_days NOT BETWEEN 1 AND 3650 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_cutoff := clock_timestamp() - make_interval(days => p_retention_days);

    WITH doomed AS (
        SELECT id FROM system.announcements
        WHERE (status = 'withdrawn' AND updated_at < v_cutoff)
           OR (status = 'published' AND expires_at IS NOT NULL AND expires_at < v_cutoff)
        ORDER BY id
        LIMIT p_limit
    )
    DELETE FROM system.announcements AS a USING doomed AS d WHERE a.id = d.id;
    GET DIAGNOSTICS v_platform_count = ROW_COUNT;

    WITH doomed AS (
        SELECT id FROM system.tenant_announcements
        WHERE (status = 'withdrawn' AND updated_at < v_cutoff)
           OR (status = 'published' AND expires_at IS NOT NULL AND expires_at < v_cutoff)
        ORDER BY id
        LIMIT p_limit
    )
    DELETE FROM system.tenant_announcements AS a USING doomed AS d WHERE a.id = d.id;
    GET DIAGNOSTICS v_tenant_count = ROW_COUNT;

    RETURN jsonb_build_object(
        'ok', true,
        'platform_deleted', v_platform_count,
        'tenant_deleted', v_tenant_count,
        'cutoff', to_char(v_cutoff AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION system.cleanup_announcements(INTEGER, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.cleanup_announcements(INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.cleanup_announcements(INTEGER, INTEGER) TO platform_executor, worker_api;

CREATE OR REPLACE FUNCTION system.announcement_read_details(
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
    IF p_announcement_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100000 THEN
        RETURN '[]'::JSONB;
    END IF;

    SELECT coalesce(jsonb_agg(row_data ORDER BY read_at DESC), '[]'::JSONB)
    INTO v_rows
    FROM (
        SELECT r.read_at,
               jsonb_build_object(
                   'context_type', r.context_type,
                   'tenant_id', r.tenant_id::TEXT,
                   'tenant_code', t.code,
                   'tenant_name', t.name,
                   'user_id', r.user_id::TEXT,
                   'username', (
                       SELECT i.value FROM auth.identities AS i
                       WHERE i.user_id = r.user_id AND i.kind = 'username' LIMIT 1
                   ),
                   'display_name', u.display_name,
                   'read_at', to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
               ) AS row_data
        FROM system.announcement_receipts AS r
        JOIN auth.users AS u ON u.id = r.user_id
        LEFT JOIN tenant.tenants AS t ON t.id = r.tenant_id
        WHERE r.announcement_id = p_announcement_id
        ORDER BY r.read_at DESC
        LIMIT p_limit
    ) AS rows;

    RETURN v_rows;
END
$function$;
ALTER FUNCTION system.announcement_read_details(BIGINT, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.announcement_read_details(BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.announcement_read_details(BIGINT, INTEGER) TO platform_executor;

CREATE OR REPLACE FUNCTION api_platform.export_announcement_reads(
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
    v_auth JSONB;
    v_row  system.announcements%ROWTYPE;
    v_total BIGINT;
    v_rows JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT * INTO v_row FROM system.announcements WHERE id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    SELECT count(*) INTO v_total FROM system.announcement_receipts
    WHERE announcement_id = p_announcement_id;
    v_rows := system.announcement_read_details(p_announcement_id, 100000);

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.announcement.export', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', p_announcement_id::TEXT,
         jsonb_build_object('read_count', v_total));

    RETURN jsonb_build_object(
        'ok', true, 'announcement_id', v_row.id::TEXT, 'title', v_row.title,
        'total', v_total::TEXT, 'rows', v_rows
    );
END
$function$;
ALTER FUNCTION api_platform.export_announcement_reads(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.export_announcement_reads(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.export_announcement_reads(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.cleanup_announcements(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_result JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:cleanup');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    v_result := system.cleanup_announcements(500, 365);
    IF NOT (v_result->>'ok')::BOOLEAN THEN
        RETURN v_result;
    END IF;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.announcement.cleanup', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', NULL, v_result);

    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.cleanup_announcements(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.cleanup_announcements(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.cleanup_announcements(BYTEA, UUID) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.export_tenant_announcement_reads(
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
    v_auth JSONB;
    v_row  system.tenant_announcements%ROWTYPE;
    v_rows JSONB;
    v_total BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:export');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_row FROM system.tenant_announcements
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    SELECT count(*) INTO v_total
    FROM system.tenant_announcement_receipts
    WHERE tenant_id = p_tenant_id AND announcement_id = p_announcement_id;

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'member_id', r.member_id::TEXT,
            'username', (
                SELECT i.value FROM auth.identities AS i
                WHERE i.user_id = m.user_id AND i.kind = 'username' LIMIT 1
            ),
            'display_name', coalesce(m.display_name, u.display_name),
            'read_at', to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ) ORDER BY r.read_at DESC
    ), '[]'::JSONB)
    INTO v_rows
    FROM system.tenant_announcement_receipts AS r
    JOIN tenant.members AS m ON m.tenant_id = r.tenant_id AND m.id = r.member_id
    JOIN auth.users AS u ON u.id = m.user_id
    WHERE r.tenant_id = p_tenant_id AND r.announcement_id = p_announcement_id
    LIMIT 100000;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'tenant.announcement.export', 'tenant', p_announcement_id, NULL,
        NULL, jsonb_build_object('read_count', v_total), p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true, 'announcement_id', v_row.id::TEXT, 'title', v_row.title,
        'total', v_total::TEXT, 'rows', v_rows
    );
END
$function$;
ALTER FUNCTION api_tenant.export_tenant_announcement_reads(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.export_tenant_announcement_reads(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.export_tenant_announcement_reads(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
