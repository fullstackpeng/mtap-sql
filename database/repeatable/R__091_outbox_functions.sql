-- R__091：Outbox 入队、领取、完成、回收与邀请令牌校验。

CREATE OR REPLACE FUNCTION system.enqueue_event(
    p_event_id     UUID,
    p_event_type   TEXT,
    p_dedupe_key   TEXT,
    p_payload      JSONB,
    p_available_at TIMESTAMPTZ DEFAULT NULL,
    p_max_attempts INTEGER DEFAULT 8
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_existing UUID;
BEGIN
    IF p_event_id IS NULL
       OR p_event_type IS NULL OR p_event_type !~ '^[a-z][a-z0-9_.-]{1,99}$'
       OR p_dedupe_key IS NULL OR btrim(p_dedupe_key) = ''
       OR p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object'
       OR octet_length(p_payload::TEXT) > 32768
       OR p_max_attempts IS NULL OR p_max_attempts < 1 OR p_max_attempts > 50 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO system.outbox_events
        (event_id, event_type, dedupe_key, payload, status, available_at, max_attempts)
    VALUES
        (p_event_id, p_event_type, p_dedupe_key, p_payload, 'pending',
         coalesce(p_available_at, clock_timestamp()), p_max_attempts)
    ON CONFLICT (event_type, dedupe_key) DO NOTHING;

    IF FOUND THEN
        RETURN jsonb_build_object('ok', true, 'event_id', p_event_id::TEXT, 'replayed', false);
    END IF;

    SELECT event_id INTO v_existing
    FROM system.outbox_events
    WHERE event_type = p_event_type AND dedupe_key = p_dedupe_key;

    RETURN jsonb_build_object('ok', true, 'event_id', v_existing::TEXT, 'replayed', true);
END
$function$;
ALTER FUNCTION system.enqueue_event(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.enqueue_event(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.enqueue_event(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION system.claim_outbox_events(
    p_limit         INTEGER DEFAULT 10,
    p_lease_seconds INTEGER DEFAULT 120
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_events JSONB;
BEGIN
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 30 AND 900 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    WITH picked AS (
        SELECT id FROM system.outbox_events
        WHERE status = 'pending'
          AND available_at <= clock_timestamp()
          AND attempt_count < max_attempts
        ORDER BY available_at, id
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    ), updated AS (
        UPDATE system.outbox_events AS e
        SET status = 'processing',
            attempt_count = e.attempt_count + 1,
            lease_token = gen_random_uuid(),
            lease_until = clock_timestamp() + make_interval(secs => p_lease_seconds),
            updated_at = clock_timestamp()
        FROM picked AS p
        WHERE e.id = p.id
        RETURNING e.event_id, e.event_type, e.payload, e.lease_token, e.attempt_count
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'event_id', event_id::TEXT,
        'event_type', event_type,
        'payload', payload,
        'lease_token', lease_token::TEXT,
        'attempt_no', attempt_count
    )), '[]'::JSONB)
    INTO v_events
    FROM updated;

    INSERT INTO system.outbox_attempts (event_id, attempt_no, lease_token)
    SELECT (e->>'event_id')::UUID, (e->>'attempt_no')::INTEGER, (e->>'lease_token')::UUID
    FROM jsonb_array_elements(v_events) AS e
    ON CONFLICT (event_id, attempt_no) DO NOTHING;

    RETURN jsonb_build_object('ok', true, 'events', v_events);
END
$function$;
ALTER FUNCTION system.claim_outbox_events(INTEGER, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.claim_outbox_events(INTEGER, INTEGER) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION system.claim_outbox_events(INTEGER, INTEGER) FROM platform_api;
GRANT EXECUTE ON FUNCTION system.claim_outbox_events(INTEGER, INTEGER) TO worker_api;




CREATE OR REPLACE FUNCTION system.claim_outbox_events_for_type(
    p_limit         INTEGER DEFAULT 10,
    p_lease_seconds INTEGER DEFAULT 120,
    p_event_type    TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_events JSONB;
BEGIN
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 30 AND 900
       OR (p_event_type IS NOT NULL AND char_length(btrim(p_event_type)) NOT BETWEEN 1 AND 100) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    WITH picked AS (
        SELECT id FROM system.outbox_events
        WHERE status = 'pending'
          AND available_at <= clock_timestamp()
          AND attempt_count < max_attempts
          AND (p_event_type IS NULL OR event_type = p_event_type)
        ORDER BY available_at, id
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    ), updated AS (
        UPDATE system.outbox_events AS e
        SET status = 'processing',
            attempt_count = e.attempt_count + 1,
            lease_token = gen_random_uuid(),
            lease_until = clock_timestamp() + make_interval(secs => p_lease_seconds),
            updated_at = clock_timestamp()
        FROM picked AS p
        WHERE e.id = p.id
        RETURNING e.event_id, e.event_type, e.payload, e.lease_token, e.attempt_count
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'event_id', event_id::TEXT,
        'event_type', event_type,
        'payload', payload,
        'lease_token', lease_token::TEXT,
        'attempt_no', attempt_count
    )), '[]'::JSONB)
    INTO v_events
    FROM updated;

    INSERT INTO system.outbox_attempts (event_id, attempt_no, lease_token)
    SELECT (e->>'event_id')::UUID, (e->>'attempt_no')::INTEGER, (e->>'lease_token')::UUID
    FROM jsonb_array_elements(v_events) AS e
    ON CONFLICT (event_id, attempt_no) DO NOTHING;

    RETURN jsonb_build_object('ok', true, 'events', v_events);
END
$function$;
ALTER FUNCTION system.claim_outbox_events_for_type(INTEGER, INTEGER, TEXT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.claim_outbox_events_for_type(INTEGER, INTEGER, TEXT) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION system.claim_outbox_events_for_type(INTEGER, INTEGER, TEXT) FROM platform_api;
GRANT EXECUTE ON FUNCTION system.claim_outbox_events_for_type(INTEGER, INTEGER, TEXT) TO worker_api;


CREATE OR REPLACE FUNCTION system.complete_outbox_event(
    p_event_id   UUID,
    p_lease_token UUID,
    p_outcome    TEXT,
    p_error_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_event   system.outbox_events%ROWTYPE;
    v_now     TIMESTAMPTZ := clock_timestamp();
    v_delay   INTEGER;
    v_status  TEXT;
BEGIN
    IF p_event_id IS NULL OR p_lease_token IS NULL
       OR p_outcome IS NULL OR p_outcome NOT IN ('succeeded', 'retry', 'dead') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_event FROM system.outbox_events
    WHERE event_id = p_event_id FOR UPDATE;
    IF NOT FOUND OR v_event.status <> 'processing'
       OR v_event.lease_token <> p_lease_token THEN
        RETURN jsonb_build_object('ok', false, 'error', 'LEASE_MISMATCH');
    END IF;

    UPDATE system.outbox_attempts
    SET outcome = p_outcome, finished_at = v_now, error_code = left(p_error_code, 200)
    WHERE event_id = p_event_id AND attempt_no = v_event.attempt_count
      AND lease_token = p_lease_token AND outcome = 'running';

    IF p_outcome = 'succeeded' THEN
        UPDATE system.outbox_events
        SET status = 'succeeded', lease_token = NULL, lease_until = NULL,
            last_error_code = NULL, finished_at = v_now, updated_at = v_now
        WHERE event_id = p_event_id;
        v_status := 'succeeded';
    ELSIF p_outcome = 'dead' OR v_event.attempt_count >= v_event.max_attempts THEN
        UPDATE system.outbox_events
        SET status = 'dead', lease_token = NULL, lease_until = NULL,
            last_error_code = left(p_error_code, 200), finished_at = v_now, updated_at = v_now
        WHERE event_id = p_event_id;

        INSERT INTO audit.platform_operations
            (request_id, event_type, outcome, actor_type, actor_service,
             target_type, target_id, reason_code, after_data, created_at)
        VALUES
            (v_event.event_id, 'platform.outbox.dead', 'failure', 'service', 'outbox_worker',
             'outbox_event', v_event.event_id::TEXT,
             left(coalesce(p_error_code, 'MAX_ATTEMPTS'), 200),
             jsonb_build_object('event_type', v_event.event_type,
                                'attempt_count', v_event.attempt_count,
                                'max_attempts', v_event.max_attempts),
             v_now);

        PERFORM system.notify_outbox_dead(
            v_event.event_id, v_event.event_type,
            coalesce(p_error_code, 'MAX_ATTEMPTS'), v_event.attempt_count
        );
        v_status := 'dead';
    ELSE
        v_delay := least(30 * power(2, greatest(v_event.attempt_count - 1, 0))::INTEGER, 3600)
                   + floor(random() * 30)::INTEGER;
        UPDATE system.outbox_events
        SET status = 'pending', lease_token = NULL, lease_until = NULL,
            last_error_code = left(p_error_code, 200),
            available_at = v_now + make_interval(secs => v_delay),
            updated_at = v_now
        WHERE event_id = p_event_id;
        v_status := 'pending';
    END IF;

    RETURN jsonb_build_object('ok', true, 'status', v_status);
END
$function$;
ALTER FUNCTION system.complete_outbox_event(UUID, UUID, TEXT, TEXT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.complete_outbox_event(UUID, UUID, TEXT, TEXT) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION system.complete_outbox_event(UUID, UUID, TEXT, TEXT) FROM platform_api;
GRANT EXECUTE ON FUNCTION system.complete_outbox_event(UUID, UUID, TEXT, TEXT) TO worker_api;


CREATE OR REPLACE FUNCTION system.recover_expired_outbox_events(
    p_limit INTEGER DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r RECORD;
    v_count INTEGER := 0;
    v_status TEXT;
    v_now TIMESTAMPTZ := clock_timestamp();
BEGIN
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 500 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR r IN
        SELECT * FROM system.outbox_events
        WHERE status = 'processing' AND lease_until < v_now
        ORDER BY lease_until, id
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    LOOP
        UPDATE system.outbox_attempts
        SET outcome = 'expired', finished_at = v_now, error_code = 'LEASE_EXPIRED'
        WHERE event_id = r.event_id AND attempt_no = r.attempt_count
          AND lease_token = r.lease_token AND outcome = 'running';

        v_status := CASE WHEN r.attempt_count >= r.max_attempts THEN 'dead' ELSE 'pending' END;
        UPDATE system.outbox_events
        SET status = v_status, lease_token = NULL, lease_until = NULL,
            last_error_code = 'LEASE_EXPIRED',
            available_at = CASE WHEN v_status = 'pending' THEN v_now ELSE available_at END,
            finished_at = CASE WHEN v_status = 'dead' THEN v_now ELSE NULL END,
            updated_at = v_now
        WHERE id = r.id;

        IF v_status = 'dead' THEN
            INSERT INTO audit.platform_operations
                (request_id, event_type, outcome, actor_type, actor_service,
                 target_type, target_id, reason_code, after_data, created_at)
            VALUES
                (r.event_id, 'platform.outbox.dead', 'failure', 'service', 'outbox_worker',
                 'outbox_event', r.event_id::TEXT, 'LEASE_EXPIRED',
                 jsonb_build_object('event_type', r.event_type,
                                    'attempt_count', r.attempt_count,
                                    'max_attempts', r.max_attempts),
                 v_now);

            PERFORM system.notify_outbox_dead(
                r.event_id, r.event_type, 'LEASE_EXPIRED', r.attempt_count
            );
        END IF;
        v_count := v_count + 1;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'recovered', v_count);
END
$function$;
ALTER FUNCTION system.recover_expired_outbox_events(INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.recover_expired_outbox_events(INTEGER) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION system.recover_expired_outbox_events(INTEGER) FROM platform_api;
GRANT EXECUTE ON FUNCTION system.recover_expired_outbox_events(INTEGER) TO worker_api;


CREATE OR REPLACE FUNCTION system.validate_invitation_token(
    p_invitation_id BIGINT,
    p_token_hash    BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r RECORD;
BEGIN
    IF p_invitation_id IS NULL OR p_token_hash IS NULL
       OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT i.status, i.token_hash, i.expires_at, i.target_user_id,
           t.status AS tenant_status, u.status AS user_status
    INTO r
    FROM tenant.invitations AS i
    JOIN tenant.tenants AS t ON t.id = i.tenant_id
    JOIN auth.users AS u ON u.id = i.target_user_id
    WHERE i.id = p_invitation_id AND i.purpose = 'member';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_NOT_FOUND');
    END IF;
    IF r.status <> 'pending' OR r.token_hash <> p_token_hash
       OR r.expires_at <= clock_timestamp()
       OR r.tenant_status <> 'active'
       OR r.user_status NOT IN ('active', 'pending') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_TOKEN_STALE');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'invitation_id', p_invitation_id::TEXT,
        'target_user_id', r.target_user_id::TEXT,
        'expires_at', to_char(r.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION system.validate_invitation_token(BIGINT, BYTEA) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.validate_invitation_token(BIGINT, BYTEA) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION system.validate_invitation_token(BIGINT, BYTEA) FROM platform_api;
GRANT EXECUTE ON FUNCTION system.validate_invitation_token(BIGINT, BYTEA) TO worker_api;
