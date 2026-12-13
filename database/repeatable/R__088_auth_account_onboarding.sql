-- R__088：租户邀请触发的受控开户（无邮件服务）。
-- 租户只创建待激活全局账号；被邀请人凭邀请令牌设置密码后才激活并加入租户。

CREATE OR REPLACE FUNCTION auth.create_pending_account(
    p_username     TEXT,
    p_display_name TEXT,
    p_email        TEXT,
    p_actor_user_id BIGINT,
    p_request_id   UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_norm  TEXT;
    v_email TEXT;
    v_name  TEXT;
    v_id    BIGINT;
BEGIN
    IF p_username IS NULL
       OR p_username !~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{2,63}$' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_norm := lower(btrim(p_username));
    v_name := coalesce(nullif(btrim(p_display_name), ''), p_username);
    IF char_length(v_name) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_email IS NOT NULL AND btrim(p_email) <> '' THEN
        v_email := lower(btrim(p_email));
        IF v_email !~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF EXISTS (
            SELECT 1 FROM auth.identities AS i
            WHERE i.kind = 'email' AND i.normalized_value = v_email
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'IDENTITY_CONFLICT');
        END IF;
    END IF;

    IF EXISTS (
        SELECT 1 FROM auth.identities AS i
        WHERE i.kind = 'username' AND i.normalized_value = v_norm
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'IDENTITY_CONFLICT');
    END IF;

    INSERT INTO auth.users (display_name, status)
    VALUES (v_name, 'pending')
    RETURNING id INTO v_id;

    INSERT INTO auth.identities (user_id, kind, value, normalized_value)
    VALUES (v_id, 'username', v_norm, v_norm);

    IF v_email IS NOT NULL THEN
        INSERT INTO auth.identities (user_id, kind, value, normalized_value)
        VALUES (v_id, 'email', v_email, v_email);
    END IF;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (p_actor_user_id, 'auth.account.create_pending', 'success', 'tenant', p_request_id,
         jsonb_build_object('user_id', v_id::TEXT, 'username', v_norm, 'email', v_email),
         clock_timestamp());

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', v_id::TEXT,
        'username', v_norm,
        'email', v_email,
        'display_name', v_name
    );
END
$function$;
ALTER FUNCTION auth.create_pending_account(TEXT, TEXT, TEXT, BIGINT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION auth.create_pending_account(TEXT, TEXT, TEXT, BIGINT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.create_pending_account(TEXT, TEXT, TEXT, BIGINT, UUID) TO tenant_executor;


CREATE OR REPLACE FUNCTION auth.register_account_onboarding(
    p_user_id       BIGINT,
    p_invitation_id BIGINT,
    p_token_hash    BYTEA,
    p_expires_at    TIMESTAMPTZ,
    p_request_id    UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_status TEXT;
BEGIN
    IF p_user_id IS NULL OR p_invitation_id IS NULL
       OR p_token_hash IS NULL OR octet_length(p_token_hash) <> 32
       OR p_expires_at IS NULL OR p_expires_at <= clock_timestamp() THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT u.status INTO v_status FROM auth.users AS u WHERE u.id = p_user_id;
    IF NOT FOUND OR v_status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_UNAVAILABLE');
    END IF;

    UPDATE auth.account_onboardings
    SET status = 'superseded'
    WHERE user_id = p_user_id AND status = 'pending';

    INSERT INTO auth.account_onboardings
        (user_id, invitation_id, token_hash, status, expires_at, created_at)
    VALUES
        (p_user_id, p_invitation_id, p_token_hash, 'pending', p_expires_at, clock_timestamp());

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION auth.register_account_onboarding(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION auth.register_account_onboarding(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.register_account_onboarding(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, UUID) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.set_onboarding_member_name(
    p_tenant_id    BIGINT,
    p_user_id      BIGINT,
    p_display_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_tenant_id IS NULL OR p_user_id IS NULL
       OR p_display_name IS NULL OR char_length(btrim(p_display_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    UPDATE tenant.members
    SET display_name = btrim(p_display_name)
    WHERE tenant_id = p_tenant_id AND user_id = p_user_id;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION tenant.set_onboarding_member_name(BIGINT, BIGINT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.set_onboarding_member_name(BIGINT, BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.set_onboarding_member_name(BIGINT, BIGINT, TEXT) TO auth_executor;


CREATE OR REPLACE FUNCTION api_auth.complete_account_onboarding(
    p_token_hash    BYTEA,
    p_password_hash TEXT,
    p_display_name  TEXT,
    p_request_id    UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_onboarding auth.account_onboardings%ROWTYPE;
    v_user       auth.users%ROWTYPE;
    v_result     JSONB;
    v_name       TEXT;
    v_now        TIMESTAMPTZ := clock_timestamp();
BEGIN
    IF p_token_hash IS NULL OR octet_length(p_token_hash) <> 32
       OR p_password_hash IS NULL OR p_password_hash NOT LIKE '$argon2id$%' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_onboarding FROM auth.account_onboardings
    WHERE token_hash = p_token_hash AND status = 'pending'
    FOR UPDATE;
    IF NOT FOUND OR v_onboarding.expires_at <= v_now THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_UNAVAILABLE');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_onboarding.user_id FOR UPDATE;
    IF NOT FOUND OR v_user.status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_UNAVAILABLE');
    END IF;

    IF EXISTS (SELECT 1 FROM auth.password_credentials AS pc WHERE pc.user_id = v_user.id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_UNAVAILABLE');
    END IF;

    v_name := coalesce(nullif(btrim(p_display_name), ''), v_user.display_name);
    IF char_length(v_name) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    -- 邀请消费依赖目标账号 GUC；完成开户前先校验邀请、配额与成员关系。
    PERFORM set_config('app.invitation_target_user_id', v_user.id::TEXT, true);

    v_result := tenant.consume_member_invitation(
        v_onboarding.invitation_id, v_user.id, p_request_id
    );
    IF NOT (v_result->>'ok')::BOOLEAN THEN
        RETURN v_result;
    END IF;

    UPDATE auth.users
    SET display_name = v_name, status = 'active', updated_at = v_now
    WHERE id = v_user.id;

    INSERT INTO auth.password_credentials (user_id, password_hash, changed_at)
    VALUES (v_user.id, p_password_hash, v_now);

    UPDATE auth.account_onboardings
    SET status = 'completed', completed_at = v_now
    WHERE id = v_onboarding.id;

    UPDATE auth.identities
    SET verified_at = v_now, updated_at = v_now
    WHERE user_id = v_user.id AND kind = 'email' AND verified_at IS NULL;

    PERFORM tenant.set_onboarding_member_name(
        (v_result->>'tenant_id')::BIGINT, v_user.id, v_name
    );

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (v_user.id, 'auth.account.onboarding', 'success', 'tenant', p_request_id,
         jsonb_build_object('user_id', v_user.id::TEXT,
                            'tenant_id', v_result->>'tenant_id',
                            'member_id', v_result->>'member_id'), v_now);

    RETURN v_result || jsonb_build_object(
        'username', (
            SELECT i.value FROM auth.identities AS i
            WHERE i.user_id = v_user.id AND i.kind = 'username'
        ),
        'email', (
            SELECT i.value FROM auth.identities AS i
            WHERE i.user_id = v_user.id AND i.kind = 'email'
        ),
        'display_name', v_name
    );
END
$function$;
ALTER FUNCTION api_auth.complete_account_onboarding(BYTEA, TEXT, TEXT, UUID) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.complete_account_onboarding(BYTEA, TEXT, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.complete_account_onboarding(BYTEA, TEXT, TEXT, UUID) TO auth_api;
