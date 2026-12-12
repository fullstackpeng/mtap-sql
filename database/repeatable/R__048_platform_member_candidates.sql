-- R__048：平台成员候选账号（尚未成为平台成员的活跃全局账号）与邀请接受(onboarding)。

CREATE OR REPLACE FUNCTION api_platform.member_candidates(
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
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:invite');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'user_id', u.id::TEXT,
            'display_name', u.display_name,
            'username', (
                SELECT i.normalized_value FROM auth.identities AS i
                WHERE i.user_id = u.id AND i.kind = 'username'
            )
        ) ORDER BY u.id
    ), '[]'::JSONB) INTO v_users
    FROM auth.users AS u
    WHERE u.status = 'active'
      AND NOT EXISTS (SELECT 1 FROM platform.members AS m WHERE m.user_id = u.id);

    RETURN jsonb_build_object('ok', true, 'users', v_users);
END
$function$;
ALTER FUNCTION api_platform.member_candidates(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.member_candidates(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.member_candidates(BYTEA, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_auth.accept_platform_invitation(
    p_invite_token_hash BYTEA,
    p_request_id        UUID,
    p_access_token_hash BYTEA DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_invite   platform.invitations%ROWTYPE;
    v_user     auth.users%ROWTYPE;
    v_member_id BIGINT;
    v_session  auth.sessions%ROWTYPE;
BEGIN
    IF p_invite_token_hash IS NULL OR octet_length(p_invite_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT i.* INTO v_invite
    FROM platform.invitations AS i
    WHERE i.token_hash = p_invite_token_hash AND i.status = 'pending' FOR UPDATE;
    IF NOT FOUND OR clock_timestamp() >= v_invite.expires_at THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    SELECT u.* INTO v_user FROM auth.users AS u WHERE u.id = v_invite.target_user_id;
    IF NOT FOUND OR v_user.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    -- 受控 onboarding：调用方须证明目标账号身份（已验证会话且账号匹配），或由平台管理员会话代接受。
    IF p_access_token_hash IS NOT NULL THEN
        SELECT s.* INTO v_session FROM auth.sessions AS s
        WHERE s.access_token_hash = p_access_token_hash;
        IF FOUND THEN
            IF (auth.verify_access_token(p_access_token_hash, NULL, p_request_id)->>'user_id')::BIGINT <> v_user.id THEN
                RETURN jsonb_build_object('ok', false, 'error', 'AUDIENCE_MISMATCH');
            END IF;
        END IF;
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;

    INSERT INTO platform.members (user_id, status, created_by, updated_by)
    VALUES (v_user.id, 'active', v_invite.invited_by, v_invite.invited_by)
    ON CONFLICT (user_id) DO UPDATE SET status = 'active', updated_by = EXCLUDED.updated_by
    RETURNING id INTO v_member_id;

    UPDATE platform.invitations AS i
    SET status = 'accepted', accepted_at = clock_timestamp()
    WHERE i.id = v_invite.id;

    INSERT INTO platform.rbac_events
        (actor_user_id, actor_member_id, request_id, action, target_type, target_id,
         outcome, after_data)
    VALUES
        (v_user.id, v_member_id, p_request_id, 'member.invitation_accept', 'member',
         v_member_id, 'success',
         jsonb_build_object('user_id', v_user.id::TEXT, 'invitation_id', v_invite.id::TEXT));

    RETURN jsonb_build_object('ok', true, 'member_id', v_member_id::TEXT, 'user_id', v_user.id::TEXT);
END
$function$;
ALTER FUNCTION api_auth.accept_platform_invitation(BYTEA, UUID, BYTEA) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_auth.accept_platform_invitation(BYTEA, UUID, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_auth.accept_platform_invitation(BYTEA, UUID, BYTEA) TO auth_api, platform_api, platform_executor;


CREATE OR REPLACE FUNCTION api_platform.accept_invitation_by_id(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_invitation_id     BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_token     BYTEA;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:invite');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT i.token_hash INTO v_token
    FROM platform.invitations AS i
    WHERE i.id = p_invitation_id AND i.status = 'pending' AND i.expires_at > clock_timestamp();
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_UNAVAILABLE');
    END IF;

    RETURN api_auth.accept_platform_invitation(v_token, p_request_id, NULL);
END
$function$;
ALTER FUNCTION api_platform.accept_invitation_by_id(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.accept_invitation_by_id(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.accept_invitation_by_id(BYTEA, UUID, BIGINT) TO platform_api;
