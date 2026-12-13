-- R__090：租户邀请邮件重发。重发轮换邀请令牌，旧链接失效。

CREATE OR REPLACE FUNCTION auth.rotate_account_onboarding_token(
    p_user_id       BIGINT,
    p_invitation_id BIGINT,
    p_token_hash    BYTEA,
    p_expires_at    TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_user_id IS NULL OR p_invitation_id IS NULL
       OR p_token_hash IS NULL OR octet_length(p_token_hash) <> 32
       OR p_expires_at IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE auth.account_onboardings
    SET token_hash = p_token_hash, expires_at = p_expires_at
    WHERE user_id = p_user_id AND invitation_id = p_invitation_id AND status = 'pending';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_REQUIRED');
    END IF;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION auth.rotate_account_onboarding_token(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION auth.rotate_account_onboarding_token(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.rotate_account_onboarding_token(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ) TO tenant_executor;


CREATE OR REPLACE FUNCTION api_tenant.resend_invitation(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_invitation_id     BIGINT,
    p_token_hash        BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_invite     tenant.invitations%ROWTYPE;
    v_tenant     tenant.tenants%ROWTYPE;
    v_user       auth.users%ROWTYPE;
    v_email      TEXT;
    v_now        TIMESTAMPTZ := clock_timestamp();
    v_expires    TIMESTAMPTZ;
    v_onboard    JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:invitation:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_invitation_id IS NULL OR p_invitation_id <= 0
       OR p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_invite FROM tenant.invitations
    WHERE tenant_id = p_tenant_id AND id = p_invitation_id AND purpose = 'member'
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_NOT_FOUND');
    END IF;
    IF v_invite.status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;
    IF v_invite.expires_at <= v_now THEN
        UPDATE tenant.invitations SET status = 'expired' WHERE id = v_invite.id;
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    SELECT * INTO v_tenant FROM tenant.tenants WHERE id = p_tenant_id;
    IF NOT FOUND OR v_tenant.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_invite.target_user_id;
    IF NOT FOUND OR v_user.status NOT IN ('active', 'pending') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TARGET_INACTIVE');
    END IF;

    IF v_user.status = 'active' THEN
        SELECT i.value INTO v_email
        FROM auth.identities AS i
        WHERE i.user_id = v_user.id AND i.kind = 'email' AND i.verified_at IS NOT NULL;
    ELSE
        SELECT i.value INTO v_email
        FROM auth.identities AS i
        WHERE i.user_id = v_user.id AND i.kind = 'email'
        ORDER BY i.verified_at NULLS LAST, i.id
        LIMIT 1;
    END IF;

    v_expires := v_now + interval '24 hours';

    IF v_user.status = 'pending' THEN
        v_onboard := auth.rotate_account_onboarding_token(
            v_user.id, v_invite.id, p_token_hash, v_expires
        );
        IF NOT (v_onboard->>'ok')::BOOLEAN THEN
            RETURN v_onboard;
        END IF;
    END IF;

    UPDATE tenant.invitations
    SET token_hash = p_token_hash, expires_at = v_expires
    WHERE id = v_invite.id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'invitation.resend', 'invitation', v_invite.id, NULL,
        jsonb_build_object('expires_at', to_char(v_invite.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
        jsonb_build_object('expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
        p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true,
        'invitation_id', v_invite.id::TEXT,
        'tenant_id', v_tenant.id::TEXT,
        'tenant_name', v_tenant.name,
        'target_user_id', v_user.id::TEXT,
        'target_display_name', v_user.display_name,
        'target_email', v_email,
        'account_pending', v_user.status = 'pending',
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_tenant.resend_invitation(BYTEA, UUID, BIGINT, BIGINT, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.resend_invitation(BYTEA, UUID, BIGINT, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.resend_invitation(BYTEA, UUID, BIGINT, BIGINT, BYTEA) TO tenant_api;
