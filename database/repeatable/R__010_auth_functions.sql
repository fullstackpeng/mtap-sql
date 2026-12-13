-- R__010：认证内部函数与 api_auth 对外函数。
-- 所有 SECURITY DEFINER 函数固定 search_path，业务对象全限定，撤销 PUBLIC EXECUTE。

CREATE OR REPLACE FUNCTION auth.verify_access_token(
    p_access_token_hash BYTEA,
    p_audience          TEXT DEFAULT NULL,
    p_request_id        UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r      RECORD;
    v_auth JSONB;
BEGIN
    IF p_access_token_hash IS NULL OR octet_length(p_access_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;

    SELECT s.user_id, s.id AS session_id, s.audience, s.security_version,
           s.access_expires_at, s.idle_expires_at, s.expires_at, s.revoked_at,
           u.status AS user_status, u.security_version AS user_version
    INTO r
    FROM auth.sessions AS s
    JOIN auth.users AS u ON u.id = s.user_id
    WHERE s.access_token_hash = p_access_token_hash;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;

    IF r.revoked_at IS NOT NULL
       OR r.user_status <> 'active'
       OR r.security_version <> r.user_version
       OR clock_timestamp() >= r.access_expires_at
       OR clock_timestamp() >= r.idle_expires_at
       OR clock_timestamp() >= r.expires_at THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    IF p_audience IS NOT NULL AND r.audience <> p_audience THEN
        RETURN jsonb_build_object('ok', false, 'error', 'AUDIENCE_MISMATCH');
    END IF;

    v_auth := jsonb_build_object(
        'ok', true,
        'user_id', r.user_id::TEXT,
        'session_id', r.session_id::TEXT,
        'audience', r.audience,
        'security_version', r.security_version::TEXT
    );
    RETURN v_auth;
END
$function$;
ALTER FUNCTION auth.verify_access_token(BYTEA, TEXT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION auth.verify_access_token(BYTEA, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.verify_access_token(BYTEA, TEXT, UUID)
    TO db_owner, auth_executor, platform_executor, tenant_executor;


CREATE OR REPLACE FUNCTION api_auth.begin_login(
    p_username   TEXT,
    p_audience   TEXT,
    p_request_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r         RECORD;
    v_now     TIMESTAMPTZ := clock_timestamp();
BEGIN
    IF p_audience IS NULL OR p_audience NOT IN ('platform', 'tenant') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_AUDIENCE');
    END IF;

    SELECT u.id, u.status, u.security_version, pc.password_hash
    INTO r
    FROM auth.users AS u
    JOIN auth.identities AS i
        ON i.user_id = u.id AND i.kind = 'username'
       AND i.normalized_value = lower(btrim(p_username))
    LEFT JOIN auth.password_credentials AS pc ON pc.user_id = u.id
    FOR SHARE OF u;

    IF NOT FOUND OR r.status <> 'active' OR r.password_hash IS NULL THEN
        INSERT INTO audit.security_events
            (event_type, outcome, audience, request_id, details, created_at)
        VALUES ('auth.session.login', 'failure', p_audience, p_request_id,
                jsonb_build_object('reason', 'identity_not_found_or_inactive'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CREDENTIALS');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', r.id::TEXT,
        'password_hash', r.password_hash,
        'security_version', r.security_version::TEXT,
        'audience', p_audience
    );
END
$function$;
ALTER FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.finish_login(
    p_user_id            BIGINT,
    p_expected_version   BIGINT,
    p_password_ok        BOOLEAN,
    p_audience           TEXT,
    p_access_token_hash  BYTEA,
    p_refresh_token_hash BYTEA,
    p_request_id         UUID,
    p_ip_address         INET DEFAULT NULL,
    p_user_agent         TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r                 RECORD;
    v_now             TIMESTAMPTZ := clock_timestamp();
    v_session_id      BIGINT;
    v_access_expires  TIMESTAMPTZ;
    v_refresh_expires TIMESTAMPTZ;
BEGIN
    IF p_audience IS NULL OR p_audience NOT IN ('platform', 'tenant')
       OR p_access_token_hash IS NULL OR octet_length(p_access_token_hash) <> 32
       OR p_refresh_token_hash IS NULL OR octet_length(p_refresh_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT id, status, security_version INTO r
    FROM auth.users WHERE id = p_user_id FOR SHARE;

    IF NOT FOUND OR r.status <> 'active' OR r.security_version <> p_expected_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF NOT p_password_ok THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, ip_address, user_agent, details, created_at)
        VALUES (p_user_id, 'auth.session.login', 'failure', p_audience, p_request_id,
                p_ip_address, p_user_agent, jsonb_build_object('reason', 'bad_password'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CREDENTIALS');
    END IF;

    -- 平台受众必须拥有 active 平台成员身份，避免租户-only 账号建立平台会话。
    IF p_audience = 'platform' AND NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        WHERE m.user_id = p_user_id AND m.status = 'active'
    ) THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, ip_address, user_agent, details, created_at)
        VALUES (p_user_id, 'auth.session.login', 'failure', p_audience, p_request_id,
                p_ip_address, p_user_agent, jsonb_build_object('reason', 'not_platform_member'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    IF p_audience = 'platform' THEN
        v_access_expires := v_now + interval '10 minutes';
        v_refresh_expires := least(v_now + interval '12 hours', v_now + interval '30 days');
        INSERT INTO auth.sessions
            (user_id, audience, security_version, access_token_hash, access_expires_at,
             idle_expires_at, expires_at, authenticated_at, ip_address, user_agent)
        VALUES
            (p_user_id, p_audience, r.security_version, p_access_token_hash, v_access_expires,
             v_now + interval '30 minutes', v_now + interval '12 hours', v_now,
             p_ip_address, p_user_agent)
        RETURNING id, access_expires_at INTO v_session_id, v_access_expires;
    ELSE
        v_access_expires := v_now + interval '15 minutes';
        v_refresh_expires := v_now + interval '30 days';
        INSERT INTO auth.sessions
            (user_id, audience, security_version, access_token_hash, access_expires_at,
             idle_expires_at, expires_at, authenticated_at, ip_address, user_agent)
        VALUES
            (p_user_id, p_audience, r.security_version, p_access_token_hash, v_access_expires,
             v_now + interval '7 days', v_now + interval '30 days', v_now,
             p_ip_address, p_user_agent)
        RETURNING id, access_expires_at INTO v_session_id, v_access_expires;
    END IF;

    INSERT INTO auth.refresh_tokens (session_id, token_hash, expires_at)
    VALUES (v_session_id, p_refresh_token_hash, v_refresh_expires);

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, ip_address, user_agent, created_at)
    VALUES (p_user_id, v_session_id, 'auth.session.login', 'success', p_audience,
            p_request_id, p_ip_address, p_user_agent, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'session_id', v_session_id::TEXT,
        'access_expires_at', to_char(v_access_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'refresh_expires_at', to_char(v_refresh_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.finish_login(BIGINT, BIGINT, BOOLEAN, TEXT, BYTEA, BYTEA, UUID, INET, TEXT)
    OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.finish_login(BIGINT, BIGINT, BOOLEAN, TEXT, BYTEA, BYTEA, UUID, INET, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.finish_login(BIGINT, BIGINT, BOOLEAN, TEXT, BYTEA, BYTEA, UUID, INET, TEXT) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.get_current_user(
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
    r      RECORD;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT id, display_name, status INTO r
    FROM auth.users WHERE id = (v_auth->>'user_id')::BIGINT;

    RETURN jsonb_build_object(
        'ok', true,
        'user', jsonb_build_object(
            'id', r.id::TEXT,
            'display_name', r.display_name,
            'status', r.status,
            'audience', v_auth->>'audience'
        )
    );
END
$function$;
ALTER FUNCTION api_auth.get_current_user(BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.get_current_user(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.get_current_user(BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.refresh_session(
    p_refresh_token_hash BYTEA,
    p_new_access_hash    BYTEA,
    p_new_refresh_hash   BYTEA,
    p_request_id         UUID,
    p_ip_address         INET DEFAULT NULL,
    p_user_agent         TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_token          RECORD;
    v_state          RECORD;
    v_now            TIMESTAMPTZ := clock_timestamp();
    v_access_expires TIMESTAMPTZ;
BEGIN
    IF p_refresh_token_hash IS NULL OR octet_length(p_refresh_token_hash) <> 32
       OR p_new_access_hash IS NULL OR octet_length(p_new_access_hash) <> 32
       OR p_new_refresh_hash IS NULL OR octet_length(p_new_refresh_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_token
    FROM auth.refresh_tokens WHERE token_hash = p_refresh_token_hash FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_REFRESH_TOKEN');
    END IF;

    IF v_token.consumed_at IS NOT NULL THEN
        UPDATE auth.sessions
        SET revoked_at = v_now, revoke_reason = 'refresh_reuse'
        WHERE id = v_token.session_id AND revoked_at IS NULL;
        INSERT INTO audit.security_events
            (session_id, event_type, outcome, request_id, ip_address, user_agent, details, created_at)
        VALUES (v_token.session_id, 'auth.session.refresh_reuse', 'failure', p_request_id,
                p_ip_address, p_user_agent, jsonb_build_object('reason', 'token_reuse'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'REFRESH_REUSE');
    END IF;

    IF v_now >= v_token.expires_at THEN
        RETURN jsonb_build_object('ok', false, 'error', 'REFRESH_EXPIRED');
    END IF;

    SELECT s.id, s.user_id, s.audience, s.security_version, s.expires_at, s.idle_expires_at,
           u.status AS user_status, u.security_version AS user_version
    INTO v_state
    FROM auth.sessions AS s
    JOIN auth.users AS u ON u.id = s.user_id
    WHERE s.id = v_token.session_id
    FOR UPDATE OF s, u;

    IF NOT FOUND OR v_state.user_status <> 'active'
       OR v_state.security_version <> v_state.user_version
       OR v_now >= v_state.expires_at OR v_now >= v_state.idle_expires_at THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    -- 刷新代表会话处于活动状态，按受众续期空闲截止时间，但不得超过会话绝对期限。
    UPDATE auth.sessions
    SET access_token_hash = p_new_access_hash,
        last_seen_at = v_now,
        idle_expires_at = least(
            expires_at,
            v_now + CASE WHEN audience = 'platform' THEN interval '30 minutes' ELSE interval '7 days' END
        )
    WHERE id = v_state.id;

    UPDATE auth.refresh_tokens
    SET consumed_at = v_now
    WHERE id = v_token.id;

    INSERT INTO auth.refresh_tokens (session_id, token_hash, expires_at)
    VALUES (v_state.id, p_new_refresh_hash, least(v_state.expires_at, v_now + interval '30 days'));

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, ip_address, user_agent, created_at)
    VALUES (v_state.user_id, v_state.id, 'auth.session.refresh', 'success', v_state.audience,
            p_request_id, p_ip_address, p_user_agent, v_now);

    IF v_state.audience = 'platform' THEN
        v_access_expires := v_now + interval '10 minutes';
    ELSE
        v_access_expires := v_now + interval '15 minutes';
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'access_expires_at', to_char(v_access_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'refresh_expires_at', to_char(least(v_state.expires_at, v_now + interval '30 days') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.refresh_session(BYTEA, BYTEA, BYTEA, UUID, INET, TEXT) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.refresh_session(BYTEA, BYTEA, BYTEA, UUID, INET, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.refresh_session(BYTEA, BYTEA, BYTEA, UUID, INET, TEXT) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.logout(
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
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN jsonb_build_object('ok', true);
    END IF;

    UPDATE auth.sessions
    SET revoked_at = clock_timestamp(), revoke_reason = 'logout'
    WHERE id = (v_auth->>'session_id')::BIGINT AND revoked_at IS NULL;

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, created_at)
    VALUES ((v_auth->>'user_id')::BIGINT, (v_auth->>'session_id')::BIGINT,
            'auth.session.logout', 'success', v_auth->>'audience', p_request_id, clock_timestamp());

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION api_auth.logout(BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.logout(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.logout(BYTEA, UUID) TO auth_api;
