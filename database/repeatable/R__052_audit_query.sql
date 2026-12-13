-- R__052：平台端统一审计查询与安全事件查询。固定 UNION ALL 投影，keyset 分页，按受众/权限过滤。

CREATE OR REPLACE FUNCTION api_platform.list_audit_events(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_from              TIMESTAMPTZ DEFAULT NULL,
    p_to                TIMESTAMPTZ DEFAULT NULL,
    p_event_type        TEXT DEFAULT NULL,
    p_outcome           TEXT DEFAULT NULL,
    p_limit             INTEGER DEFAULT 50,
    p_cursor_created    TIMESTAMPTZ DEFAULT NULL,
    p_cursor_source     TEXT DEFAULT NULL,
    p_cursor_id         TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_events  JSONB;
    v_total   BIGINT;
    v_from    TIMESTAMPTZ;
    v_to      TIMESTAMPTZ;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:audit:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_to := COALESCE(p_to, clock_timestamp());
    v_from := COALESCE(p_from, v_to - interval '7 days');
    IF v_to <= v_from OR v_to - v_from > interval '31 days'
       OR p_limit IS NULL OR p_limit < 1 OR p_limit > 200
       OR (p_outcome IS NOT NULL AND p_outcome NOT IN ('success', 'failure', 'denied')) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    WITH all_events AS (
        SELECT o.created_at, 'platform_operations'::TEXT AS source_code, o.id::TEXT AS source_id,
               o.event_type, o.outcome, o.actor_user_id::TEXT AS actor_user_id,
               o.actor_member_id::TEXT AS actor_member_id, o.target_type, o.target_id,
               o.request_id, o.reason_code, o.details
        FROM audit.platform_operations AS o
        UNION ALL
        SELECT e.created_at, 'security_events'::TEXT, e.id::TEXT,
               e.event_type, e.outcome, e.user_id::TEXT, NULL::TEXT,
               NULL::TEXT, NULL::TEXT, e.request_id, NULL::TEXT, e.details
        FROM audit.security_events AS e
        UNION ALL
        SELECT r.created_at, 'platform.rbac_events'::TEXT, r.id::TEXT,
               r.action, r.outcome, r.actor_user_id::TEXT, r.actor_member_id::TEXT,
               r.target_type, r.target_id::TEXT, r.request_id, r.reason_code,
               COALESCE(r.after_data, r.before_data, '{}'::JSONB)
        FROM platform.rbac_events AS r
        UNION ALL
        SELECT o.created_at, 'tenant.organization_events'::TEXT, o.id::TEXT,
               o.event_code, 'success'::TEXT, o.actor_user_id::TEXT, o.actor_member_id::TEXT,
               o.target_type, o.target_id::TEXT, o.request_id, o.reason,
               COALESCE(o.after_data, o.before_data, '{}'::JSONB)
        FROM tenant.organization_events AS o
        UNION ALL
        SELECT tr.created_at, 'tenant.rbac_events'::TEXT, tr.id::TEXT,
               tr.event_type, 'success'::TEXT, tr.actor_user_id::TEXT, tr.actor_member_id::TEXT,
               tr.target_type, tr.target_id::TEXT, tr.request_id, tr.reason,
               COALESCE(tr.after_data, tr.before_data, '{}'::JSONB)
        FROM tenant.rbac_events AS tr
        UNION ALL
        SELECT e.created_at, 'billing.subscription_events'::TEXT, e.id::TEXT,
               e.event_type, 'success'::TEXT, e.actor_user_id::TEXT, NULL::TEXT,
               'subscription'::TEXT, e.subscription_id::TEXT, e.request_id, e.reason,
               COALESCE(e.after_data, e.before_data, '{}'::JSONB)
        FROM billing.subscription_events AS e
    ), filtered AS (
        SELECT a.* FROM all_events AS a
        WHERE a.created_at >= v_from AND a.created_at < v_to
          AND (p_event_type IS NULL OR a.event_type = p_event_type)
          AND (p_outcome IS NULL OR a.outcome = p_outcome)
          AND (
              p_cursor_created IS NULL OR p_cursor_source IS NULL OR p_cursor_id IS NULL
              OR (a.created_at, a.source_code, a.source_id) < (p_cursor_created, p_cursor_source, p_cursor_id)
          )
    ), page AS (
        SELECT f.*, count(*) OVER () AS total_count
        FROM filtered AS f
        ORDER BY f.created_at DESC, f.source_code DESC, f.source_id DESC
        LIMIT p_limit
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'source_code', p.source_code,
            'source_id', p.source_id,
            'created_at', to_char(p.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'event_type', p.event_type,
            'outcome', p.outcome,
            'actor_user_id', p.actor_user_id,
            'actor_member_id', p.actor_member_id,
            'target_type', p.target_type,
            'target_id', p.target_id,
            'request_id', p.request_id,
            'reason_code', p.reason_code,
            'details', p.details
        ) ORDER BY p.created_at DESC, p.source_code DESC, p.source_id DESC
    ), '[]'::JSONB), COALESCE(max(p.total_count), 0)
    INTO v_events, v_total
    FROM page AS p;
    RETURN jsonb_build_object(
        'ok', true, 'items', v_events, 'total', v_total::TEXT,
        'from', to_char(v_from AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'to', to_char(v_to AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'limit', p_limit
    );
END
$function$;
ALTER FUNCTION api_platform.list_audit_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_audit_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_audit_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_security_events(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_from              TIMESTAMPTZ DEFAULT NULL,
    p_to                TIMESTAMPTZ DEFAULT NULL,
    p_event_type        TEXT DEFAULT NULL,
    p_outcome           TEXT DEFAULT NULL,
    p_limit             INTEGER DEFAULT 50,
    p_cursor_created    TIMESTAMPTZ DEFAULT NULL,
    p_cursor_id         TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_items  JSONB;
    v_total  BIGINT;
    v_from   TIMESTAMPTZ;
    v_to     TIMESTAMPTZ;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:audit:security');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_to := COALESCE(p_to, clock_timestamp());
    v_from := COALESCE(p_from, v_to - interval '7 days');
    IF v_to <= v_from OR v_to - v_from > interval '31 days'
       OR p_limit IS NULL OR p_limit < 1 OR p_limit > 200
       OR (p_outcome IS NOT NULL AND p_outcome NOT IN ('success', 'failure', 'denied')) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM audit.security_events AS e
    WHERE e.created_at >= v_from AND e.created_at < v_to
      AND (p_event_type IS NULL OR e.event_type = p_event_type)
      AND (p_outcome IS NULL OR e.outcome = p_outcome);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id::TEXT,
            'created_at', to_char(e.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'event_type', e.event_type,
            'outcome', e.outcome,
            'audience', e.audience,
            'user_id', e.user_id::TEXT,
            'session_id', e.session_id::TEXT,
            'request_id', e.request_id,
            'ip_address', e.ip_address::TEXT,
            'details', e.details
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT e.* FROM audit.security_events AS e
        WHERE e.created_at >= v_from AND e.created_at < v_to
          AND (p_event_type IS NULL OR e.event_type = p_event_type)
          AND (p_outcome IS NULL OR e.outcome = p_outcome)
          AND (
              p_cursor_created IS NULL OR p_cursor_id IS NULL
              OR (e.created_at, e.id::TEXT) < (p_cursor_created, p_cursor_id)
          )
        ORDER BY e.created_at DESC, e.id DESC
        LIMIT p_limit
    ) AS e;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'from', to_char(v_from AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'to', to_char(v_to AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'limit', p_limit
    );
END
$function$;
ALTER FUNCTION api_platform.list_security_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_security_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_security_events(BYTEA, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, TIMESTAMPTZ, TEXT) TO platform_api;
