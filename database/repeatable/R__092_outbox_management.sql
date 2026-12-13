-- R__092：平台 Outbox 查看与人工重放。

CREATE OR REPLACE FUNCTION api_platform.list_outbox_events(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL,
    p_event_type        TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_items JSONB;
    v_total BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:outbox:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_offset IS NULL OR p_offset < 0
       OR (p_status IS NOT NULL AND p_status NOT IN ('pending', 'processing', 'succeeded', 'dead'))
       OR (p_event_type IS NOT NULL AND char_length(btrim(p_event_type)) NOT BETWEEN 1 AND 100) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM system.outbox_events AS e
    WHERE (p_status IS NULL OR e.status = p_status)
      AND (p_event_type IS NULL OR e.event_type = p_event_type);

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'event_id', e.event_id::TEXT,
            'event_type', e.event_type,
            'dedupe_key', e.dedupe_key,
            'status', e.status,
            'attempt_count', e.attempt_count,
            'max_attempts', e.max_attempts,
            'available_at', to_char(e.available_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'lease_until', CASE WHEN e.lease_until IS NULL THEN NULL
                                ELSE to_char(e.lease_until AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'last_error_code', e.last_error_code,
            'created_at', to_char(e.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'finished_at', CASE WHEN e.finished_at IS NULL THEN NULL
                                ELSE to_char(e.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT e0.* FROM system.outbox_events AS e0
        WHERE (p_status IS NULL OR e0.status = p_status)
          AND (p_event_type IS NULL OR e0.event_type = p_event_type)
        ORDER BY e0.created_at DESC, e0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS e;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_outbox_events(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_outbox_events(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_outbox_events(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.get_outbox_event(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_event_id          UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    r        system.outbox_events%ROWTYPE;
    v_attempts JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:outbox:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO r FROM system.outbox_events WHERE event_id = p_event_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'OUTBOX_EVENT_NOT_FOUND');
    END IF;

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'attempt_no', a.attempt_no,
            'outcome', a.outcome,
            'error_code', a.error_code,
            'started_at', to_char(a.started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'finished_at', CASE WHEN a.finished_at IS NULL THEN NULL
                                ELSE to_char(a.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
        ) ORDER BY a.attempt_no DESC
    ), '[]'::JSONB)
    INTO v_attempts
    FROM system.outbox_attempts AS a
    WHERE a.event_id = r.event_id;

    RETURN jsonb_build_object(
        'ok', true,
        'event', jsonb_build_object(
            'event_id', r.event_id::TEXT,
            'event_type', r.event_type,
            'dedupe_key', r.dedupe_key,
            'payload', r.payload,
            'status', r.status,
            'attempt_count', r.attempt_count,
            'max_attempts', r.max_attempts,
            'available_at', to_char(r.available_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'last_error_code', r.last_error_code,
            'created_at', to_char(r.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'finished_at', CASE WHEN r.finished_at IS NULL THEN NULL
                                ELSE to_char(r.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
        ),
        'attempts', v_attempts
    );
END
$function$;
ALTER FUNCTION api_platform.get_outbox_event(BYTEA, UUID, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_outbox_event(BYTEA, UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_outbox_event(BYTEA, UUID, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.replay_outbox_event(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_event_id          UUID,
    p_reason            TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    r       system.outbox_events%ROWTYPE;
    v_now   TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:outbox:replay');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;
    IF p_event_id IS NULL OR p_reason IS NULL
       OR char_length(btrim(p_reason)) NOT BETWEEN 3 AND 300 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO r FROM system.outbox_events WHERE event_id = p_event_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'OUTBOX_EVENT_NOT_FOUND');
    END IF;
    IF r.status <> 'dead' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE system.outbox_events
    SET status = 'pending',
        available_at = v_now,
        attempt_count = 0,
        lease_token = NULL,
        lease_until = NULL,
        last_error_code = NULL,
        finished_at = NULL,
        updated_at = v_now
    WHERE event_id = p_event_id;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, reason_code, before_data, after_data, created_at)
    VALUES
        (p_request_id, 'platform.outbox.replay', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'outbox_event', p_event_id::TEXT, left(btrim(p_reason), 200),
         jsonb_build_object('status', 'dead', 'attempt_count', r.attempt_count,
                            'last_error_code', r.last_error_code),
         jsonb_build_object('status', 'pending'),
         v_now);

    RETURN jsonb_build_object('ok', true, 'event_id', p_event_id::TEXT, 'status', 'pending');
END
$function$;
ALTER FUNCTION api_platform.replay_outbox_event(BYTEA, UUID, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.replay_outbox_event(BYTEA, UUID, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.replay_outbox_event(BYTEA, UUID, UUID, TEXT) TO platform_api;
