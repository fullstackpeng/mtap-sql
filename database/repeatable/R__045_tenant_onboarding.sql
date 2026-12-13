-- R__045：平台端开户辅助函数——候选所有者列表与受控接受初始所有者邀请。
-- 接受邀请由平台管理员在"开通审核"页操作，验证平台权限与近期认证。

CREATE OR REPLACE FUNCTION api_platform.list_owner_candidates(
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
    v_users JSONB;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'user_id', u.id::TEXT,
            'display_name', u.display_name,
            'identity', i.normalized_value
        ) ORDER BY u.id
    ), '[]'::JSONB) INTO v_users
    FROM auth.users AS u
    LEFT JOIN auth.identities AS i
        ON i.user_id = u.id AND i.kind = 'username'
    WHERE u.status = 'active';

    RETURN jsonb_build_object('ok', true, 'users', v_users);
END
$function$;
ALTER FUNCTION api_platform.list_owner_candidates(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_owner_candidates(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_owner_candidates(BYTEA, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.accept_initial_invitation(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth     JSONB;
    v_tenant   tenant.tenants%ROWTYPE;
    v_invite   tenant.invitations%ROWTYPE;
    v_user     auth.users%ROWTYPE;
    v_root     tenant.departments%ROWTYPE;
    v_member_id BIGINT;
    v_check    JSONB;
    v_quota    JSONB;
    v_hash     BYTEA;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:activate');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT t.* INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT i.* INTO v_invite
    FROM tenant.invitations AS i
    WHERE i.tenant_id = p_tenant_id AND i.purpose = 'initial_owner' AND i.status = 'pending'
    ORDER BY i.id DESC LIMIT 1 FOR UPDATE;
    IF NOT FOUND OR clock_timestamp() >= v_invite.expires_at THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    SELECT u.* INTO v_user FROM auth.users AS u WHERE u.id = v_invite.target_user_id;
    IF NOT FOUND OR v_user.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    SELECT d.* INTO v_root
    FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.parent_id IS NULL AND d.code = 'root'
      AND d.is_enabled AND d.deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRECONDITION_FAILED');
    END IF;

    -- 初始所有者计入 core 成员配额；配额失败时不创建成员，整笔开户保持 pending。
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    v_hash := decode(md5(p_request_id::TEXT || ':member-consume'), 'hex')
           || decode(md5(p_request_id::TEXT || ':member-consume2'), 'hex');
    v_quota := billing.consume_onboarding_member_quota(
        p_tenant_id, p_request_id, v_hash
    );
    IF NOT (v_quota->>'ok')::BOOLEAN THEN
        RETURN v_quota;
    END IF;

    INSERT INTO tenant.members
        (tenant_id, user_id, department_id, status, display_name, joined_at, created_by, updated_by)
    VALUES
        (p_tenant_id, v_user.id, v_root.id, 'active', v_user.display_name,
         clock_timestamp(), (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    ON CONFLICT (tenant_id, user_id) DO UPDATE
        SET status = 'active', department_id = EXCLUDED.department_id,
            display_name = EXCLUDED.display_name,
            joined_at = COALESCE(tenant.members.joined_at, EXCLUDED.joined_at),
            updated_by = EXCLUDED.updated_by
    RETURNING id INTO v_member_id;

    UPDATE tenant.invitations AS i
    SET status = 'accepted', accepted_at = clock_timestamp()
    WHERE i.id = v_invite.id;

    UPDATE tenant.tenants AS t
    SET owner_member_id = v_member_id
    WHERE t.id = p_tenant_id;

    PERFORM tenant.sync_owner_role(p_tenant_id);

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.tenant.initial_owner_accepted', 'success', 'platform',
         p_request_id,
         jsonb_build_object('tenant_id', p_tenant_id::TEXT, 'user_id', v_user.id::TEXT,
                            'member_id', v_member_id::TEXT),
         clock_timestamp());

    v_check := api_platform.tenant_activation_check(p_access_token_hash, p_request_id, p_tenant_id);

    RETURN jsonb_build_object('ok', true, 'tenant_id', p_tenant_id::TEXT,
                              'member_id', v_member_id::TEXT, 'check', v_check);
END
$function$;
ALTER FUNCTION api_platform.accept_initial_invitation(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.accept_initial_invitation(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.accept_initial_invitation(BYTEA, UUID, BIGINT) TO platform_api;
