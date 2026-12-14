-- R__103：公告邮件发送统计（按 Outbox 事件聚合，不暴露完整收件人地址）。

CREATE OR REPLACE FUNCTION system.announcement_email_stats(
    p_announcement_id        BIGINT,
    p_tenant_announcement_id BIGINT,
    p_tenant_id              BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_stats  JSONB;
    v_recent JSONB;
BEGIN
    IF p_announcement_id IS NULL AND p_tenant_announcement_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT jsonb_build_object(
        'total', count(*),
        'pending', count(*) FILTER (WHERE status = 'pending'),
        'processing', count(*) FILTER (WHERE status = 'processing'),
        'succeeded', count(*) FILTER (WHERE status = 'succeeded'),
        'dead', count(*) FILTER (WHERE status = 'dead'),
        'total_attempts', coalesce(sum(attempt_count), 0),
        'last_created_at', CASE WHEN count(*) = 0 THEN NULL
            ELSE to_char(max(created_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
    )
    INTO v_stats
    FROM system.outbox_events
    WHERE event_type = 'email.announcement'
      AND (
          (p_announcement_id IS NOT NULL
           AND payload->>'announcement_id' = p_announcement_id::TEXT
           AND coalesce(payload->>'tenant_announcement_id', '') = '')
          OR
          (p_tenant_announcement_id IS NOT NULL
           AND payload->>'tenant_announcement_id' = p_tenant_announcement_id::TEXT
           AND payload->>'tenant_id' = p_tenant_id::TEXT)
      );

    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'status', status,
        'attempts', attempt_count,
        'error_code', last_error_code,
        'recipient', CASE
            WHEN coalesce(payload->>'recipient', '') LIKE '%@%' THEN
                left(payload->>'recipient', 1) || '***' ||
                substring(payload->>'recipient' FROM strpos(payload->>'recipient', '@'))
            ELSE NULL
        END,
        'created_at', to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'finished_at', CASE WHEN finished_at IS NULL THEN NULL
            ELSE to_char(finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
    ) ORDER BY created_at DESC, id DESC), '[]'::JSONB)
    INTO v_recent
    FROM (
        SELECT * FROM system.outbox_events
        WHERE event_type = 'email.announcement'
          AND (
              (p_announcement_id IS NOT NULL
               AND payload->>'announcement_id' = p_announcement_id::TEXT
               AND coalesce(payload->>'tenant_announcement_id', '') = '')
              OR
              (p_tenant_announcement_id IS NOT NULL
               AND payload->>'tenant_announcement_id' = p_tenant_announcement_id::TEXT
               AND payload->>'tenant_id' = p_tenant_id::TEXT)
          )
        ORDER BY created_at DESC, id DESC
        LIMIT 100
    ) AS recent;

    RETURN jsonb_build_object('ok', true, 'stats', v_stats, 'recent', v_recent);
END
$function$;
ALTER FUNCTION system.announcement_email_stats(BIGINT, BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.announcement_email_stats(BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.announcement_email_stats(BIGINT, BIGINT, BIGINT) TO platform_executor, tenant_executor;

CREATE OR REPLACE FUNCTION api_platform.get_announcement_email_stats(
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
    v_auth  JSONB;
    v_title TEXT;
    v_stats JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT title INTO v_title FROM system.announcements WHERE id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    v_stats := system.announcement_email_stats(p_announcement_id, NULL, NULL);
    IF NOT (v_stats->>'ok')::BOOLEAN THEN
        RETURN v_stats;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'announcement_id', p_announcement_id::TEXT,
        'title', v_title,
        'stats', v_stats->'stats',
        'recent', v_stats->'recent'
    );
END
$function$;
ALTER FUNCTION api_platform.get_announcement_email_stats(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_announcement_email_stats(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_announcement_email_stats(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.get_tenant_announcement_email_stats(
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
    v_auth  JSONB;
    v_title TEXT;
    v_stats JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT title INTO v_title FROM system.tenant_announcements
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    v_stats := system.announcement_email_stats(NULL, p_announcement_id, p_tenant_id);
    IF NOT (v_stats->>'ok')::BOOLEAN THEN
        RETURN v_stats;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'announcement_id', p_announcement_id::TEXT,
        'title', v_title,
        'stats', v_stats->'stats',
        'recent', v_stats->'recent'
    );
END
$function$;
ALTER FUNCTION api_tenant.get_tenant_announcement_email_stats(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_tenant_announcement_email_stats(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_tenant_announcement_email_stats(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
