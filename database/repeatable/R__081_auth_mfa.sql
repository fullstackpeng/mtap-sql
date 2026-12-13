-- R__081：WebAuthn MFA 注册、登录验证、凭证管理与近期重新认证。
-- Node.js 负责 WebAuthn 协议校验；数据库负责挑战、凭证、会话与版本状态。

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
    v_mfa  BOOLEAN;
BEGIN
    IF p_access_token_hash IS NULL OR octet_length(p_access_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;

    SELECT s.user_id, s.id AS session_id, s.audience, s.security_version,
           s.access_expires_at, s.idle_expires_at, s.expires_at, s.revoked_at,
           s.authenticated_at, s.mfa_verified_at,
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

    -- 已注册 WebAuthn 凭证的账号，会话必须完成 MFA；否则拒绝业务访问。
    SELECT EXISTS (
        SELECT 1 FROM auth.webauthn_credentials AS c
        WHERE c.user_id = r.user_id AND c.revoked_at IS NULL
    ) INTO v_mfa;

    IF v_mfa AND r.mfa_verified_at IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MFA_REQUIRED');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', r.user_id::TEXT,
        'session_id', r.session_id::TEXT,
        'audience', r.audience,
        'security_version', r.security_version::TEXT,
        'mfa_verified', r.mfa_verified_at IS NOT NULL,
        'authenticated_at', to_char(r.authenticated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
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
    r          RECORD;
    v_now      TIMESTAMPTZ := clock_timestamp();
    v_ids      JSONB;
    v_count    INTEGER;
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

    SELECT count(*), coalesce(
               jsonb_agg(encode(c.credential_id, 'hex') ORDER BY c.id), '[]'::JSONB
           )
    INTO v_count, v_ids
    FROM auth.webauthn_credentials AS c
    WHERE c.user_id = r.id AND c.revoked_at IS NULL;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', r.id::TEXT,
        'password_hash', r.password_hash,
        'security_version', r.security_version::TEXT,
        'audience', p_audience,
        'mfa_enabled', v_count > 0,
        'credential_ids', v_ids
    );
END
$function$;
ALTER FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.begin_login(TEXT, TEXT, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.begin_mfa_challenge(
    p_user_id          BIGINT,
    p_security_version BIGINT,
    p_audience         TEXT,
    p_purpose          TEXT,
    p_ticket_hash      BYTEA,
    p_challenge        BYTEA,
    p_ttl_seconds      INTEGER,
    p_request_id       UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_now     TIMESTAMPTZ := clock_timestamp();
    v_expires TIMESTAMPTZ;
    r         RECORD;
BEGIN
    IF p_user_id IS NULL OR p_user_id <= 0
       OR p_security_version IS NULL OR p_security_version <= 0
       OR p_audience IS NULL OR p_audience NOT IN ('platform', 'tenant')
       OR p_purpose IS NULL OR p_purpose NOT IN ('login')
       OR p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128
       OR p_ttl_seconds IS NULL OR p_ttl_seconds NOT BETWEEN 60 AND 600 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT id, status, security_version INTO r
    FROM auth.users WHERE id = p_user_id FOR UPDATE;

    IF NOT FOUND OR r.status <> 'active' OR r.security_version <> p_security_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.webauthn_credentials AS c
        WHERE c.user_id = p_user_id AND c.revoked_at IS NULL
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MFA_NOT_ENROLLED');
    END IF;

    IF p_audience = 'platform' AND NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        WHERE m.user_id = p_user_id AND m.status = 'active'
    ) THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, details, created_at)
        VALUES (p_user_id, 'auth.session.login', 'failure', p_audience, p_request_id,
                jsonb_build_object('reason', 'not_platform_member'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'superseded'
    WHERE user_id = p_user_id AND purpose = p_purpose AND audience = p_audience
      AND consumed_at IS NULL;

    v_expires := v_now + make_interval(secs => p_ttl_seconds);

    INSERT INTO auth.mfa_challenges
        (user_id, purpose, audience, security_version, ticket_hash, challenge,
         expires_at, max_attempts, created_at)
    VALUES
        (p_user_id, p_purpose, p_audience, p_security_version, p_ticket_hash, p_challenge,
         v_expires, 5, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.begin_mfa_challenge(BIGINT, BIGINT, TEXT, TEXT, BYTEA, BYTEA, INTEGER, UUID)
    OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.begin_mfa_challenge(BIGINT, BIGINT, TEXT, TEXT, BYTEA, BYTEA, INTEGER, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.begin_mfa_challenge(BIGINT, BIGINT, TEXT, TEXT, BYTEA, BYTEA, INTEGER, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.begin_mfa_registration(
    p_access_token_hash BYTEA,
    p_ticket_hash       BYTEA,
    p_challenge         BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_session auth.sessions%ROWTYPE;
    v_now     TIMESTAMPTZ := clock_timestamp();
    v_expires TIMESTAMPTZ;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_session FROM auth.sessions
    WHERE id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND OR v_session.authenticated_at < v_now - interval '5 minutes' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'superseded'
    WHERE user_id = v_session.user_id AND purpose = 'register'
      AND audience = v_session.audience AND consumed_at IS NULL;

    v_expires := v_now + interval '5 minutes';

    INSERT INTO auth.mfa_challenges
        (user_id, purpose, audience, security_version, ticket_hash, challenge,
         expires_at, max_attempts, created_at)
    VALUES
        (v_session.user_id, 'register', v_session.audience, v_session.security_version,
         p_ticket_hash, p_challenge, v_expires, 5, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.begin_mfa_registration(BYTEA, BYTEA, BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.begin_mfa_registration(BYTEA, BYTEA, BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.begin_mfa_registration(BYTEA, BYTEA, BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.begin_reauth_mfa(
    p_access_token_hash BYTEA,
    p_ticket_hash       BYTEA,
    p_challenge         BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_session auth.sessions%ROWTYPE;
    v_now     TIMESTAMPTZ := clock_timestamp();
    v_expires TIMESTAMPTZ;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_session FROM auth.sessions
    WHERE id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.webauthn_credentials AS c
        WHERE c.user_id = v_session.user_id AND c.revoked_at IS NULL
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MFA_NOT_ENROLLED');
    END IF;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'superseded'
    WHERE user_id = v_session.user_id AND purpose = 'reauth'
      AND audience = v_session.audience AND consumed_at IS NULL;

    v_expires := v_now + interval '5 minutes';

    INSERT INTO auth.mfa_challenges
        (user_id, purpose, audience, security_version, ticket_hash, challenge,
         expires_at, max_attempts, created_at)
    VALUES
        (v_session.user_id, 'reauth', v_session.audience, v_session.security_version,
         p_ticket_hash, p_challenge, v_expires, 5, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.begin_reauth_mfa(BYTEA, BYTEA, BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.begin_reauth_mfa(BYTEA, BYTEA, BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.begin_reauth_mfa(BYTEA, BYTEA, BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.get_mfa_challenge(
    p_ticket_hash BYTEA,
    p_purpose     TEXT,
    p_request_id  UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r RECORD;
BEGIN
    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_purpose IS NULL OR p_purpose NOT IN ('login', 'register', 'reauth') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO r FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash AND purpose = p_purpose;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    IF r.consumed_at IS NOT NULL
       OR clock_timestamp() >= r.expires_at
       OR r.attempts >= r.max_attempts THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CHALLENGE_EXPIRED');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', r.user_id::TEXT,
        'audience', r.audience,
        'security_version', r.security_version::TEXT,
        'challenge', encode(r.challenge, 'hex'),
        'attempts', r.attempts,
        'max_attempts', r.max_attempts,
        'expires_at', to_char(r.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.get_mfa_challenge(BYTEA, TEXT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.get_mfa_challenge(BYTEA, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.get_mfa_challenge(BYTEA, TEXT, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.get_mfa_credential(
    p_ticket_hash   BYTEA,
    p_purpose       TEXT,
    p_credential_id BYTEA,
    p_request_id    UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_challenge auth.mfa_challenges%ROWTYPE;
    r           RECORD;
BEGIN
    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_purpose IS NULL OR p_purpose NOT IN ('login', 'register', 'reauth')
       OR p_credential_id IS NULL OR octet_length(p_credential_id) < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO v_challenge FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash AND purpose = p_purpose;
    IF NOT FOUND OR v_challenge.consumed_at IS NOT NULL
       OR clock_timestamp() >= v_challenge.expires_at
       OR v_challenge.attempts >= v_challenge.max_attempts THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT c.id, c.public_key, c.sign_count INTO r
    FROM auth.webauthn_credentials AS c
    WHERE c.credential_id = p_credential_id
      AND c.user_id = v_challenge.user_id
      AND c.revoked_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CREDENTIAL_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'credential_row_id', r.id::TEXT,
        'public_key', encode(r.public_key, 'hex'),
        'sign_count', r.sign_count::TEXT,
        'user_id', v_challenge.user_id::TEXT
    );
END
$function$;
ALTER FUNCTION api_auth.get_mfa_credential(BYTEA, TEXT, BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.get_mfa_credential(BYTEA, TEXT, BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.get_mfa_credential(BYTEA, TEXT, BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.fail_mfa_challenge(
    p_ticket_hash BYTEA,
    p_request_id  UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_challenge auth.mfa_challenges%ROWTYPE;
    v_now       TIMESTAMPTZ := clock_timestamp();
    v_attempts  INTEGER;
    v_locked    BOOLEAN;
BEGIN
    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO v_challenge FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash FOR UPDATE;
    IF NOT FOUND OR v_challenge.consumed_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    v_attempts := v_challenge.attempts + 1;
    v_locked := v_attempts >= v_challenge.max_attempts;

    UPDATE auth.mfa_challenges
    SET attempts = v_attempts,
        consumed_at = CASE WHEN v_locked THEN v_now ELSE consumed_at END,
        consumed_reason = CASE WHEN v_locked THEN 'attempts_exceeded' ELSE consumed_reason END
    WHERE id = v_challenge.id;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (v_challenge.user_id, 'auth.mfa.verify', 'failure', v_challenge.audience,
         p_request_id, jsonb_build_object('purpose', v_challenge.purpose,
                                          'attempts', v_attempts, 'locked', v_locked), v_now);

    RETURN jsonb_build_object('ok', true, 'attempts', v_attempts, 'locked', v_locked);
END
$function$;
ALTER FUNCTION api_auth.fail_mfa_challenge(BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.fail_mfa_challenge(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.fail_mfa_challenge(BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.finish_mfa_login(
    p_ticket_hash        BYTEA,
    p_challenge          BYTEA,
    p_credential_id      BYTEA,
    p_new_sign_count     BIGINT,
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
    v_challenge       auth.mfa_challenges%ROWTYPE;
    v_credential      auth.webauthn_credentials%ROWTYPE;
    v_user            auth.users%ROWTYPE;
    v_now             TIMESTAMPTZ := clock_timestamp();
    v_session_id      BIGINT;
    v_access_expires  TIMESTAMPTZ;
    v_refresh_expires TIMESTAMPTZ;
BEGIN
    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128
       OR p_credential_id IS NULL OR octet_length(p_credential_id) < 1
       OR p_new_sign_count IS NULL OR p_new_sign_count < 0
       OR p_access_token_hash IS NULL OR octet_length(p_access_token_hash) <> 32
       OR p_refresh_token_hash IS NULL OR octet_length(p_refresh_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_challenge FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash AND purpose = 'login' FOR UPDATE;
    IF NOT FOUND OR v_challenge.consumed_at IS NOT NULL
       OR v_now >= v_challenge.expires_at
       OR v_challenge.attempts >= v_challenge.max_attempts
       OR v_challenge.challenge <> p_challenge THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO v_user FROM auth.users
    WHERE id = v_challenge.user_id FOR UPDATE;
    IF NOT FOUND OR v_user.status <> 'active'
       OR v_user.security_version <> v_challenge.security_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF v_challenge.audience = 'platform' AND NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        WHERE m.user_id = v_user.id AND m.status = 'active'
    ) THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, ip_address, user_agent, details, created_at)
        VALUES (v_user.id, 'auth.session.login', 'failure', v_challenge.audience,
                p_request_id, p_ip_address, p_user_agent,
                jsonb_build_object('reason', 'not_platform_member'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT * INTO v_credential FROM auth.webauthn_credentials
    WHERE credential_id = p_credential_id AND user_id = v_challenge.user_id
    FOR UPDATE;
    IF NOT FOUND OR v_credential.revoked_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CREDENTIAL_NOT_FOUND');
    END IF;

    -- 计数器回退作为风险事件记录；同步 passkey 常返回 0，不做机械拒绝。
    IF p_new_sign_count > 0 AND p_new_sign_count < v_credential.sign_count THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, ip_address, user_agent, details, created_at)
        VALUES
            (v_challenge.user_id, 'auth.mfa.counter_anomaly', 'failure', v_challenge.audience,
             p_request_id, p_ip_address, p_user_agent,
             jsonb_build_object('stored', v_credential.sign_count, 'presented', p_new_sign_count), v_now);
    END IF;

    UPDATE auth.webauthn_credentials
    SET sign_count = greatest(sign_count, p_new_sign_count),
        last_used_at = v_now
    WHERE id = v_credential.id;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'verified'
    WHERE id = v_challenge.id;

    IF v_challenge.audience = 'platform' THEN
        v_access_expires := v_now + interval '10 minutes';
        v_refresh_expires := least(v_now + interval '12 hours', v_now + interval '30 days');
        INSERT INTO auth.sessions
            (user_id, audience, security_version, access_token_hash, access_expires_at,
             idle_expires_at, expires_at, authenticated_at, mfa_verified_at, ip_address, user_agent)
        VALUES
            (v_user.id, v_challenge.audience, v_user.security_version, p_access_token_hash,
             v_access_expires, v_now + interval '30 minutes', v_now + interval '12 hours',
             v_now, v_now, p_ip_address, p_user_agent)
        RETURNING id INTO v_session_id;
    ELSE
        v_access_expires := v_now + interval '15 minutes';
        v_refresh_expires := v_now + interval '30 days';
        INSERT INTO auth.sessions
            (user_id, audience, security_version, access_token_hash, access_expires_at,
             idle_expires_at, expires_at, authenticated_at, mfa_verified_at, ip_address, user_agent)
        VALUES
            (v_user.id, v_challenge.audience, v_user.security_version, p_access_token_hash,
             v_access_expires, v_now + interval '7 days', v_now + interval '30 days',
             v_now, v_now, p_ip_address, p_user_agent)
        RETURNING id INTO v_session_id;
    END IF;

    INSERT INTO auth.refresh_tokens (session_id, token_hash, expires_at)
    VALUES (v_session_id, p_refresh_token_hash, v_refresh_expires);

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, ip_address, user_agent, created_at)
    VALUES
        (v_user.id, v_session_id, 'auth.mfa.login', 'success', v_challenge.audience,
         p_request_id, p_ip_address, p_user_agent, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'session_id', v_session_id::TEXT,
        'access_expires_at', to_char(v_access_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'refresh_expires_at', to_char(v_refresh_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.finish_mfa_login(BYTEA, BYTEA, BYTEA, BIGINT, BYTEA, BYTEA, UUID, INET, TEXT)
    OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.finish_mfa_login(BYTEA, BYTEA, BYTEA, BIGINT, BYTEA, BYTEA, UUID, INET, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.finish_mfa_login(BYTEA, BYTEA, BYTEA, BIGINT, BYTEA, BYTEA, UUID, INET, TEXT) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.finish_mfa_registration(
    p_access_token_hash BYTEA,
    p_ticket_hash       BYTEA,
    p_challenge         BYTEA,
    p_credential_id     BYTEA,
    p_public_key        BYTEA,
    p_sign_count        BIGINT,
    p_transports        TEXT[],
    p_label             TEXT,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_challenge auth.mfa_challenges%ROWTYPE;
    v_session   auth.sessions%ROWTYPE;
    v_user      auth.users%ROWTYPE;
    v_now       TIMESTAMPTZ := clock_timestamp();
    v_new_ver   BIGINT;
    v_row_id    BIGINT;
    v_count     INTEGER;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128
       OR p_credential_id IS NULL OR octet_length(p_credential_id) < 1
       OR p_public_key IS NULL OR octet_length(p_public_key) < 1
       OR p_sign_count IS NULL OR p_sign_count < 0
       OR p_label IS NULL OR char_length(btrim(p_label)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_session FROM auth.sessions
    WHERE id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND OR v_session.authenticated_at < v_now - interval '5 minutes' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT * INTO v_challenge FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash AND purpose = 'register' AND audience = v_session.audience
    FOR UPDATE;
    IF NOT FOUND OR v_challenge.consumed_at IS NOT NULL
       OR v_now >= v_challenge.expires_at
       OR v_challenge.attempts >= v_challenge.max_attempts
       OR v_challenge.challenge <> p_challenge
       OR v_challenge.user_id <> v_session.user_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_session.user_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;
    IF v_user.status <> 'active' OR v_user.security_version <> v_session.security_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF EXISTS (
        SELECT 1 FROM auth.webauthn_credentials AS c WHERE c.credential_id = p_credential_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CREDENTIAL_CONFLICT');
    END IF;

    INSERT INTO auth.webauthn_credentials
        (user_id, credential_id, public_key, sign_count, transports, label, created_at)
    VALUES
        (v_session.user_id, p_credential_id, p_public_key, p_sign_count,
         p_transports, btrim(p_label), v_now)
    RETURNING id INTO v_row_id;

    -- MFA 变更递增安全版本并撤销其他会话；当前会话同步到新版本并视为已完成 MFA。
    v_new_ver := v_user.security_version + 1;
    UPDATE auth.users SET security_version = v_new_ver, updated_at = v_now
    WHERE id = v_user.id;

    UPDATE auth.sessions
    SET revoked_at = v_now, revoke_reason = 'mfa_change'
    WHERE user_id = v_user.id AND id <> v_session.id AND revoked_at IS NULL;

    UPDATE auth.sessions
    SET security_version = v_new_ver,
        mfa_verified_at = v_now,
        authenticated_at = v_now,
        last_seen_at = v_now
    WHERE id = v_session.id;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'verified'
    WHERE id = v_challenge.id;

    SELECT count(*) INTO v_count FROM auth.webauthn_credentials AS c
    WHERE c.user_id = v_user.id AND c.revoked_at IS NULL;

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (v_user.id, v_session.id, 'auth.mfa.register', 'success', v_session.audience,
         p_request_id, jsonb_build_object('credential_row_id', v_row_id::TEXT,
                                          'credentials', v_count), v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'mfa_credential_id', v_row_id::TEXT,
        'mfa_enabled', true,
        'credential_count', v_count,
        'security_version', v_new_ver::TEXT
    );
END
$function$;
ALTER FUNCTION api_auth.finish_mfa_registration(BYTEA, BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, TEXT[], TEXT, UUID)
    OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.finish_mfa_registration(BYTEA, BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, TEXT[], TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.finish_mfa_registration(BYTEA, BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, TEXT[], TEXT, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.list_mfa_credentials(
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
    v_rows JSONB;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT coalesce(jsonb_agg(
               jsonb_build_object(
                   'id', c.id::TEXT,
                   'credential_id', encode(c.credential_id, 'hex'),
                   'label', c.label,
                   'created_at', to_char(c.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                   'last_used_at', CASE WHEN c.last_used_at IS NULL THEN NULL
                                        ELSE to_char(c.last_used_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
               ) ORDER BY c.id
           ), '[]'::JSONB)
    INTO v_rows
    FROM auth.webauthn_credentials AS c
    WHERE c.user_id = (v_auth->>'user_id')::BIGINT AND c.revoked_at IS NULL;

    RETURN jsonb_build_object(
        'ok', true,
        'credentials', v_rows,
        'mfa_verified', (v_auth->>'mfa_verified')::BOOLEAN
    );
END
$function$;
ALTER FUNCTION api_auth.list_mfa_credentials(BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.list_mfa_credentials(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.list_mfa_credentials(BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.revoke_mfa_credential(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_credential_row_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_session    auth.sessions%ROWTYPE;
    v_user       auth.users%ROWTYPE;
    v_credential auth.webauthn_credentials%ROWTYPE;
    v_now        TIMESTAMPTZ := clock_timestamp();
    v_remaining  INTEGER;
    v_new_ver    BIGINT;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_credential_row_id IS NULL OR p_credential_row_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_session FROM auth.sessions
    WHERE id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND OR v_session.authenticated_at < v_now - interval '5 minutes' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_session.user_id FOR UPDATE;
    IF NOT FOUND OR v_user.status <> 'active'
       OR v_user.security_version <> v_session.security_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT * INTO v_credential FROM auth.webauthn_credentials
    WHERE id = p_credential_row_id AND user_id = v_session.user_id AND revoked_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CREDENTIAL_NOT_FOUND');
    END IF;

    SELECT count(*) INTO v_remaining FROM auth.webauthn_credentials AS c
    WHERE c.user_id = v_session.user_id AND c.revoked_at IS NULL AND c.id <> v_credential.id;

    IF v_session.audience = 'platform' AND v_remaining < 2 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MFA_MIN_CREDENTIALS');
    END IF;

    UPDATE auth.webauthn_credentials
    SET revoked_at = v_now
    WHERE id = v_credential.id;

    v_new_ver := v_user.security_version + 1;
    UPDATE auth.users SET security_version = v_new_ver, updated_at = v_now
    WHERE id = v_user.id;

    UPDATE auth.sessions
    SET revoked_at = v_now, revoke_reason = 'mfa_change'
    WHERE user_id = v_user.id AND id <> v_session.id AND revoked_at IS NULL;

    UPDATE auth.sessions
    SET security_version = v_new_ver,
        mfa_verified_at = CASE WHEN v_remaining > 0 THEN coalesce(mfa_verified_at, v_now) ELSE mfa_verified_at END,
        authenticated_at = v_now,
        last_seen_at = v_now
    WHERE id = v_session.id;

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (v_user.id, v_session.id, 'auth.mfa.revoke', 'success', v_session.audience,
         p_request_id, jsonb_build_object('credential_row_id', v_credential.id::TEXT,
                                          'remaining', v_remaining), v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'revoked', true,
        'remaining', v_remaining,
        'security_version', v_new_ver::TEXT
    );
END
$function$;
ALTER FUNCTION api_auth.revoke_mfa_credential(BYTEA, UUID, BIGINT) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.revoke_mfa_credential(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.revoke_mfa_credential(BYTEA, UUID, BIGINT) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.get_reauth_secret(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    r       RECORD;
    v_ids   JSONB;
    v_count INTEGER;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT u.id, u.security_version, pc.password_hash
    INTO r
    FROM auth.users AS u
    LEFT JOIN auth.password_credentials AS pc ON pc.user_id = u.id
    WHERE u.id = (v_auth->>'user_id')::BIGINT;

    IF NOT FOUND OR r.password_hash IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CREDENTIALS');
    END IF;

    SELECT count(*), coalesce(
               jsonb_agg(encode(c.credential_id, 'hex') ORDER BY c.id), '[]'::JSONB
           )
    INTO v_count, v_ids
    FROM auth.webauthn_credentials AS c
    WHERE c.user_id = r.id AND c.revoked_at IS NULL;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', r.id::TEXT,
        'security_version', r.security_version::TEXT,
        'password_hash', r.password_hash,
        'mfa_enabled', v_count > 0,
        'credential_ids', v_ids,
        'audience', v_auth->>'audience'
    );
END
$function$;
ALTER FUNCTION api_auth.get_reauth_secret(BYTEA, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.get_reauth_secret(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.get_reauth_secret(BYTEA, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.finish_reauth_password(
    p_access_token_hash BYTEA,
    p_password_ok       BOOLEAN,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_now  TIMESTAMPTZ := clock_timestamp();
    r      RECORD;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_password_ok IS DISTINCT FROM TRUE THEN
        INSERT INTO audit.security_events
            (user_id, session_id, event_type, outcome, audience, request_id, details, created_at)
        VALUES
            ((v_auth->>'user_id')::BIGINT, (v_auth->>'session_id')::BIGINT,
             'auth.session.reauth', 'failure', v_auth->>'audience', p_request_id,
             jsonb_build_object('reason', 'bad_password'), v_now);
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CREDENTIALS');
    END IF;

    IF EXISTS (
        SELECT 1 FROM auth.webauthn_credentials AS c
        WHERE c.user_id = (v_auth->>'user_id')::BIGINT AND c.revoked_at IS NULL
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MFA_REQUIRED');
    END IF;

    SELECT s.id INTO r FROM auth.sessions AS s
    WHERE s.id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    UPDATE auth.sessions
    SET authenticated_at = v_now, last_seen_at = v_now
    WHERE id = r.id;

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, (v_auth->>'session_id')::BIGINT,
         'auth.session.reauth', 'success', v_auth->>'audience', p_request_id, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'mfa_required', false,
        'authenticated_at', to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.finish_reauth_password(BYTEA, BOOLEAN, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.finish_reauth_password(BYTEA, BOOLEAN, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.finish_reauth_password(BYTEA, BOOLEAN, UUID) TO auth_api;


CREATE OR REPLACE FUNCTION api_auth.finish_reauth_mfa(
    p_access_token_hash BYTEA,
    p_ticket_hash       BYTEA,
    p_challenge         BYTEA,
    p_credential_id     BYTEA,
    p_new_sign_count    BIGINT,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_challenge  auth.mfa_challenges%ROWTYPE;
    v_credential auth.webauthn_credentials%ROWTYPE;
    v_session    auth.sessions%ROWTYPE;
    v_user       auth.users%ROWTYPE;
    v_now        TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, NULL, p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_ticket_hash IS NULL OR octet_length(p_ticket_hash) <> 32
       OR p_challenge IS NULL OR octet_length(p_challenge) NOT BETWEEN 32 AND 128
       OR p_credential_id IS NULL OR octet_length(p_credential_id) < 1
       OR p_new_sign_count IS NULL OR p_new_sign_count < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_session FROM auth.sessions
    WHERE id = (v_auth->>'session_id')::BIGINT FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    SELECT * INTO v_challenge FROM auth.mfa_challenges
    WHERE ticket_hash = p_ticket_hash AND purpose = 'reauth' AND audience = v_session.audience
    FOR UPDATE;
    IF NOT FOUND OR v_challenge.consumed_at IS NOT NULL
       OR v_now >= v_challenge.expires_at
       OR v_challenge.attempts >= v_challenge.max_attempts
       OR v_challenge.challenge <> p_challenge
       OR v_challenge.user_id <> v_session.user_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_CHALLENGE');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_session.user_id FOR UPDATE;
    IF NOT FOUND OR v_user.status <> 'active'
       OR v_user.security_version <> v_session.security_version
       OR v_user.security_version <> v_challenge.security_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT * INTO v_credential FROM auth.webauthn_credentials
    WHERE credential_id = p_credential_id AND user_id = v_session.user_id
    FOR UPDATE;
    IF NOT FOUND OR v_credential.revoked_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CREDENTIAL_NOT_FOUND');
    END IF;

    IF p_new_sign_count > 0 AND p_new_sign_count < v_credential.sign_count THEN
        INSERT INTO audit.security_events
            (user_id, event_type, outcome, audience, request_id, details, created_at)
        VALUES
            (v_session.user_id, 'auth.mfa.counter_anomaly', 'failure', v_session.audience,
             p_request_id, jsonb_build_object('stored', v_credential.sign_count,
                                              'presented', p_new_sign_count), v_now);
    END IF;

    UPDATE auth.webauthn_credentials
    SET sign_count = greatest(sign_count, p_new_sign_count),
        last_used_at = v_now
    WHERE id = v_credential.id;

    UPDATE auth.mfa_challenges
    SET consumed_at = v_now, consumed_reason = 'verified'
    WHERE id = v_challenge.id;

    UPDATE auth.sessions
    SET authenticated_at = v_now,
        mfa_verified_at = v_now,
        last_seen_at = v_now
    WHERE id = v_session.id;

    INSERT INTO audit.security_events
        (user_id, session_id, event_type, outcome, audience, request_id, created_at)
    VALUES
        (v_session.user_id, v_session.id, 'auth.session.reauth', 'success',
         v_session.audience, p_request_id, v_now);

    RETURN jsonb_build_object(
        'ok', true,
        'mfa_required', false,
        'authenticated_at', to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_auth.finish_reauth_mfa(BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.finish_reauth_mfa(BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.finish_reauth_mfa(BYTEA, BYTEA, BYTEA, BYTEA, BIGINT, UUID) TO auth_api;
