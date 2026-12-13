-- R__083：成员邀请消费与接受。邀请消费支持普通成员接受和待激活账号开户完成。

CREATE OR REPLACE FUNCTION billing.consume_invitation_member_quota(
    p_tenant_id     BIGINT,
    p_operation_key UUID,
    p_request_hash  BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_operation_key IS NULL
       OR p_request_hash IS NULL OR octet_length(p_request_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    RETURN billing.consume_quota(
        p_tenant_id, 'core', 'members', p_operation_key, 1, p_request_hash
    );
END
$function$;
ALTER FUNCTION billing.consume_invitation_member_quota(BIGINT, UUID, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.consume_invitation_member_quota(BIGINT, UUID, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.consume_invitation_member_quota(BIGINT, UUID, BYTEA) TO auth_executor, tenant_executor;


CREATE OR REPLACE FUNCTION tenant.consume_member_invitation(
    p_invitation_id BIGINT,
    p_user_id       BIGINT,
    p_request_id    UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_invite    tenant.invitations%ROWTYPE;
    v_tenant    tenant.tenants%ROWTYPE;
    v_user      auth.users%ROWTYPE;
    v_member    tenant.members%ROWTYPE;
    v_dept      tenant.departments%ROWTYPE;
    v_quota     JSONB;
    v_now       TIMESTAMPTZ := clock_timestamp();
    v_member_id BIGINT;
    v_existed   BOOLEAN := FALSE;
    v_role_id   BIGINT;
    v_before_status TEXT;
BEGIN
    IF p_invitation_id IS NULL OR p_user_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_invite FROM tenant.invitations
    WHERE id = p_invitation_id AND purpose = 'member'
    FOR UPDATE;
    IF NOT FOUND
       OR v_invite.status <> 'pending'
       OR v_invite.target_user_id <> p_user_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;
    IF v_invite.expires_at <= v_now THEN
        UPDATE tenant.invitations SET status = 'expired' WHERE id = v_invite.id;
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    PERFORM set_config('app.tenant_id', v_invite.tenant_id::TEXT, true);

    SELECT * INTO v_tenant FROM tenant.tenants
    WHERE id = v_invite.tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = v_invite.tenant_id FOR UPDATE;

    IF v_invite.department_id IS NOT NULL THEN
        SELECT * INTO v_dept FROM tenant.departments
        WHERE tenant_id = v_invite.tenant_id AND id = v_invite.department_id
          AND deleted_at IS NULL AND is_enabled;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
        END IF;
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = p_user_id;
    IF NOT FOUND OR v_user.status NOT IN ('active', 'pending') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TARGET_INACTIVE');
    END IF;

    SELECT * INTO v_member FROM tenant.members
    WHERE tenant_id = v_invite.tenant_id AND user_id = p_user_id
    FOR UPDATE;
    IF FOUND THEN
        IF v_member.status = 'active' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ALREADY_MEMBER');
        ELSIF v_member.status = 'suspended' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_SUSPENDED');
        END IF;
        v_existed := TRUE;
        v_member_id := v_member.id;
        v_before_status := v_member.status;
    END IF;

    v_quota := billing.consume_invitation_member_quota(
        v_invite.tenant_id,
        p_request_id,
        sha256(convert_to(p_request_id::TEXT || ':invitation-member', 'UTF8'))
    );
    IF NOT (v_quota->>'ok')::BOOLEAN THEN
        RETURN v_quota;
    END IF;

    IF v_existed THEN
        IF v_member.status = 'removed' THEN
            DELETE FROM tenant.member_roles
            WHERE tenant_id = v_invite.tenant_id AND member_id = v_member.id;
            DELETE FROM tenant.member_positions
            WHERE tenant_id = v_invite.tenant_id AND member_id = v_member.id;
        END IF;

        UPDATE tenant.members AS m
        SET status = 'active',
            department_id = v_invite.department_id,
            display_name = coalesce(m.display_name, v_user.display_name),
            joined_at = coalesce(m.joined_at, v_now),
            removed_at = NULL,
            version = m.version + 1,
            updated_by = p_user_id
        WHERE m.tenant_id = v_invite.tenant_id AND m.id = v_member.id;
    ELSE
        INSERT INTO tenant.members
            (tenant_id, user_id, department_id, display_name, status,
             joined_at, created_by)
        VALUES
            (v_invite.tenant_id, p_user_id, v_invite.department_id, v_user.display_name,
             'active', v_now, p_user_id)
        RETURNING id INTO v_member_id;
    END IF;

    SELECT r.id INTO v_role_id
    FROM tenant.roles AS r
    WHERE r.tenant_id = v_invite.tenant_id AND r.code = 'tenant_member'
      AND r.deleted_at IS NULL AND r.is_enabled;

    IF v_role_id IS NOT NULL THEN
        INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
        VALUES (v_invite.tenant_id, v_member_id, v_role_id)
        ON CONFLICT DO NOTHING;
    END IF;

    UPDATE tenant.invitations
    SET status = 'accepted', accepted_at = v_now
    WHERE id = v_invite.id;

    PERFORM tenant.record_organization_event(
        v_invite.tenant_id, p_user_id, v_member_id, NULL,
        'invitation.accept', 'member', v_member_id, NULL,
        jsonb_build_object('invitation_id', v_invite.id::TEXT,
                           'status', coalesce(v_before_status, 'none'),
                           'existed', v_existed),
        jsonb_build_object('status', 'active',
                           'department_id', v_invite.department_id::TEXT,
                           'default_role', 'tenant_member'),
        p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', v_tenant.id::TEXT,
        'tenant_code', v_tenant.code,
        'tenant_name', v_tenant.name,
        'member_id', v_member_id::TEXT,
        'user_id', p_user_id::TEXT,
        'status', 'active',
        'joined_at', to_char(coalesce(v_member.joined_at, v_now) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION tenant.consume_member_invitation(BIGINT, BIGINT, UUID) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.consume_member_invitation(BIGINT, BIGINT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.consume_member_invitation(BIGINT, BIGINT, UUID) TO auth_executor, tenant_executor;


CREATE OR REPLACE FUNCTION api_auth.accept_tenant_invitation(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_token_hash        BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_invite tenant.invitations%ROWTYPE;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'tenant', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.invitation_target_user_id', v_auth->>'user_id', true);

    SELECT * INTO v_invite FROM tenant.invitations
    WHERE token_hash = p_token_hash AND purpose = 'member';
    IF NOT FOUND OR v_invite.target_user_id <> (v_auth->>'user_id')::BIGINT THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    RETURN tenant.consume_member_invitation(
        v_invite.id, (v_auth->>'user_id')::BIGINT, p_request_id
    );
END
$function$;
ALTER FUNCTION api_auth.accept_tenant_invitation(BYTEA, UUID, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_auth.accept_tenant_invitation(BYTEA, UUID, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.accept_tenant_invitation(BYTEA, UUID, BYTEA) TO auth_api, tenant_api, tenant_executor;
