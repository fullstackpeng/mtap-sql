-- R__082：租户成员邀请签发、列表与撤销。
-- 邀请绑定已有全局账号；令牌原文由 Node 生成并送达，数据库只保存 SHA-256 摘要。

CREATE OR REPLACE FUNCTION tenant.record_organization_event(
    p_tenant_id                BIGINT,
    p_actor_user_id            BIGINT,
    p_actor_member_id          BIGINT,
    p_actor_platform_member_id BIGINT,
    p_event_code               TEXT,
    p_target_type              TEXT,
    p_target_id                BIGINT,
    p_reason                   TEXT,
    p_before                   JSONB,
    p_after                    JSONB,
    p_request_id               UUID
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    INSERT INTO tenant.organization_events
        (tenant_id, actor_user_id, actor_member_id, actor_platform_member_id,
         event_code, target_type, target_id, reason, before_data, after_data, request_id)
    VALUES
        (p_tenant_id, p_actor_user_id, p_actor_member_id, p_actor_platform_member_id,
         p_event_code, p_target_type, p_target_id, p_reason, p_before, p_after, p_request_id);
$function$;
ALTER FUNCTION tenant.record_organization_event(BIGINT, BIGINT, BIGINT, BIGINT, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, UUID)
    OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.record_organization_event(BIGINT, BIGINT, BIGINT, BIGINT, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.record_organization_event(BIGINT, BIGINT, BIGINT, BIGINT, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, UUID)
    TO tenant_executor;


CREATE OR REPLACE FUNCTION api_tenant.create_invitation(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_target_username   TEXT,
    p_department_id     BIGINT,
    p_token_hash        BYTEA,
    p_allow_onboarding  BOOLEAN DEFAULT FALSE,
    p_target_email      TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_tenant     tenant.tenants%ROWTYPE;
    v_user       auth.users%ROWTYPE;
    v_identity   auth.identities%ROWTYPE;
    v_member     tenant.members%ROWTYPE;
    v_dept       tenant.departments%ROWTYPE;
    v_invite_id  BIGINT;
    v_expires    TIMESTAMPTZ;
    v_now        TIMESTAMPTZ := clock_timestamp();
    v_onboard_auth JSONB;
    v_onboard    JSONB;
    v_created    BOOLEAN := FALSE;
    v_target_identity TEXT;
    v_target_email TEXT;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:invitation:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_allow_onboarding IS TRUE THEN
        v_onboard_auth := tenant.require_permission(
            p_access_token_hash, p_tenant_id, 'tenant:invitation:onboard');
        IF NOT (v_onboard_auth->>'ok')::BOOLEAN THEN
            RETURN v_onboard_auth;
        END IF;
    END IF;

    IF p_target_username IS NULL OR btrim(p_target_username) = ''
       OR p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT * INTO v_tenant FROM tenant.tenants
    WHERE id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT i.* INTO v_identity
    FROM auth.identities AS i
    JOIN auth.users AS u ON u.id = i.user_id
    WHERE (
            (i.kind = 'username' AND i.normalized_value = lower(btrim(p_target_username)))
            OR (i.kind = 'email' AND i.verified_at IS NOT NULL
                AND i.normalized_value = lower(btrim(p_target_username)))
          )
    ORDER BY CASE WHEN i.kind = 'username' THEN 0 ELSE 1 END
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_user FROM auth.users WHERE id = v_identity.user_id;
        IF NOT FOUND OR v_user.status NOT IN ('active', 'pending') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'TARGET_INACTIVE');
        END IF;
        IF v_user.status = 'pending' AND NOT p_allow_onboarding THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_REQUIRED');
        END IF;
        v_target_identity := v_identity.value;
        SELECT i.value INTO v_target_email
        FROM auth.identities AS i
        WHERE i.user_id = v_user.id AND i.kind = 'email' AND i.verified_at IS NOT NULL;
    ELSE
        IF NOT p_allow_onboarding THEN
            RETURN jsonb_build_object('ok', false, 'error', 'TARGET_NOT_FOUND');
        END IF;
        IF position('@' IN btrim(p_target_username)) > 0 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ONBOARDING_REQUIRES_USERNAME');
        END IF;

        v_onboard := auth.create_pending_account(
            p_target_username, p_target_username, nullif(btrim(p_target_email), ''),
            (v_auth->>'user_id')::BIGINT, p_request_id
        );
        IF NOT (v_onboard->>'ok')::BOOLEAN THEN
            RETURN v_onboard;
        END IF;
        SELECT * INTO v_user FROM auth.users WHERE id = (v_onboard->>'user_id')::BIGINT;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INTERNAL_ERROR');
        END IF;
        v_created := TRUE;
        v_target_identity := lower(btrim(p_target_username));
        v_target_email := nullif(btrim(p_target_email), '');
    END IF;

    SELECT * INTO v_member FROM tenant.members
    WHERE tenant_id = p_tenant_id AND user_id = v_user.id
    FOR UPDATE;
    IF FOUND THEN
        IF v_member.status = 'active' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ALREADY_MEMBER');
        ELSIF v_member.status = 'suspended' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_SUSPENDED');
        END IF;
    END IF;

    IF p_department_id IS NOT NULL THEN
        SELECT * INTO v_dept FROM tenant.departments
        WHERE tenant_id = p_tenant_id AND id = p_department_id
          AND deleted_at IS NULL AND is_enabled;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
        END IF;
    END IF;

    UPDATE tenant.invitations
    SET status = 'revoked'
    WHERE tenant_id = p_tenant_id AND target_user_id = v_user.id
      AND purpose = 'member' AND status = 'pending';

    v_expires := v_now + interval '24 hours';

    INSERT INTO tenant.invitations
        (tenant_id, target_user_id, invited_by, issued_by_user_id, department_id,
         token_hash, purpose, status, expires_at, created_at)
    VALUES
        (p_tenant_id, v_user.id, (v_auth->>'member_id')::BIGINT,
         (v_auth->>'user_id')::BIGINT, p_department_id,
         p_token_hash, 'member', 'pending', v_expires, v_now)
    RETURNING id INTO v_invite_id;

    IF v_user.status = 'pending' THEN
        v_onboard := auth.register_account_onboarding(
            v_user.id, v_invite_id, p_token_hash, v_expires, p_request_id
        );
        IF NOT (v_onboard->>'ok')::BOOLEAN THEN
            RETURN v_onboard;
        END IF;
    END IF;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'invitation.create', 'invitation', v_invite_id, NULL, NULL,
        jsonb_build_object(
            'target_user_id', v_user.id::TEXT,
            'target_username', v_target_identity,
            'department_id', p_department_id::TEXT,
            'account_created', v_created,
            'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ),
        p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true,
        'invitation_id', v_invite_id::TEXT,
        'tenant_id', p_tenant_id::TEXT,
        'tenant_name', v_tenant.name,
        'target_user_id', v_user.id::TEXT,
        'target_display_name', v_user.display_name,
        'target_identity', v_target_identity,
        'target_email', v_target_email,
        'department_id', p_department_id::TEXT,
        'account_created', v_created,
        'account_pending', v_user.status = 'pending',
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_tenant.create_invitation(BYTEA, UUID, BIGINT, TEXT, BIGINT, BYTEA, BOOLEAN, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_invitation(BYTEA, UUID, BIGINT, TEXT, BIGINT, BYTEA, BOOLEAN, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_invitation(BYTEA, UUID, BIGINT, TEXT, BIGINT, BYTEA, BOOLEAN, TEXT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_invitations(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL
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
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:invitation:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_offset IS NULL OR p_offset < 0
       OR (p_status IS NOT NULL AND p_status NOT IN ('pending', 'accepted', 'revoked', 'expired')) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT count(*) INTO v_total
    FROM tenant.invitations AS i
    WHERE i.tenant_id = p_tenant_id
      AND i.purpose = 'member'
      AND (
          p_status IS NULL
          OR (p_status = 'expired' AND i.status = 'pending' AND i.expires_at <= clock_timestamp())
          OR (p_status = 'pending' AND i.status = 'pending' AND i.expires_at > clock_timestamp())
          OR (p_status IN ('accepted', 'revoked') AND i.status = p_status)
      );

    SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC, id DESC), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT i.id, i.created_at,
               jsonb_build_object(
                   'id', i.id::TEXT,
                   'target_user_id', i.target_user_id::TEXT,
                   'target_display_name', u.display_name,
                   'target_username', (
                       SELECT ident.value FROM auth.identities AS ident
                       WHERE ident.user_id = u.id AND ident.kind = 'username'
                       LIMIT 1
                   ),
                   'department_id', i.department_id::TEXT,
                   'department_name', d.name,
                   'status', CASE WHEN i.status = 'pending' AND i.expires_at <= clock_timestamp()
                                  THEN 'expired' ELSE i.status END,
                   'expires_at', to_char(i.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                   'accepted_at', CASE WHEN i.accepted_at IS NULL THEN NULL
                                       ELSE to_char(i.accepted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
                   'created_at', to_char(i.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
               ) AS row_data
        FROM tenant.invitations AS i
        JOIN auth.users AS u ON u.id = i.target_user_id
        LEFT JOIN tenant.departments AS d
            ON d.tenant_id = i.tenant_id AND d.id = i.department_id
        WHERE i.tenant_id = p_tenant_id
          AND i.purpose = 'member'
          AND (
              p_status IS NULL
              OR (p_status = 'expired' AND i.status = 'pending' AND i.expires_at <= clock_timestamp())
              OR (p_status = 'pending' AND i.status = 'pending' AND i.expires_at > clock_timestamp())
              OR (p_status IN ('accepted', 'revoked') AND i.status = p_status)
          )
        ORDER BY i.created_at DESC, i.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS page;

    RETURN jsonb_build_object(
        'ok', true,
        'items', v_items,
        'total', v_total::TEXT,
        'limit', p_limit,
        'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_tenant.list_invitations(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_invitations(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_invitations(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.revoke_invitation(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_invitation_id     BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_invite tenant.invitations%ROWTYPE;
    v_now    TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:invitation:revoke');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_invitation_id IS NULL OR p_invitation_id <= 0 THEN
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

    UPDATE tenant.invitations
    SET status = 'revoked'
    WHERE id = v_invite.id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'invitation.revoke', 'invitation', v_invite.id, NULL,
        jsonb_build_object('status', v_invite.status),
        jsonb_build_object('status', 'revoked'),
        p_request_id
    );

    RETURN jsonb_build_object('ok', true, 'invitation_id', v_invite.id::TEXT, 'status', 'revoked');
END
$function$;
ALTER FUNCTION api_tenant.revoke_invitation(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.revoke_invitation(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.revoke_invitation(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
