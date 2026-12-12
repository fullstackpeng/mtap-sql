-- R__047：平台成员状态管理与邀请函数。会话、成员权限、近期完整认证与 owner 保护在函数内校验。
-- 所有管理写入通过 platform.rbac_guard 串行化，并记录 platform.rbac_events。

CREATE OR REPLACE FUNCTION api_platform.require_member_permission(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_permission        TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_member_id BIGINT;
    v_allowed   BOOLEAN;
    v_session   BIGINT;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT m.id INTO v_member_id
    FROM platform.members AS m
    WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM platform.member_roles AS mr
        JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.member_id = v_member_id AND p.code = p_permission
    ) INTO v_allowed;
    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    SELECT s.id INTO v_session
    FROM auth.sessions AS s
    WHERE s.access_token_hash = p_access_token_hash;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', (v_auth->>'user_id')::TEXT,
        'member_id', v_member_id::TEXT,
        'session_id', v_session::TEXT
    );
END
$function$;
ALTER FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.write_rbac_event(
    p_actor_user_id  BIGINT,
    p_actor_member_id BIGINT,
    p_session_id     BIGINT,
    p_request_id     UUID,
    p_action         TEXT,
    p_target_type    TEXT,
    p_target_id      BIGINT,
    p_outcome        TEXT,
    p_before         JSONB DEFAULT NULL,
    p_after          JSONB DEFAULT NULL,
    p_reason         TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    INSERT INTO platform.rbac_events
        (actor_user_id, actor_member_id, session_id, request_id, action,
         target_type, target_id, outcome, before_data, after_data, reason_code)
    VALUES
        (p_actor_user_id, p_actor_member_id, p_session_id, p_request_id, p_action,
         p_target_type, p_target_id, p_outcome, p_before, p_after, p_reason);
END
$function$;
ALTER FUNCTION api_platform.write_rbac_event(BIGINT, BIGINT, BIGINT, UUID, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.write_rbac_event(BIGINT, BIGINT, BIGINT, UUID, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.write_rbac_event(BIGINT, BIGINT, BIGINT, UUID, TEXT, TEXT, BIGINT, TEXT, JSONB, JSONB, TEXT) TO platform_executor;


CREATE OR REPLACE FUNCTION api_platform.change_member_status(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_member_id         BIGINT,
    p_target_status     TEXT,
    p_version           INTEGER DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_permission TEXT;
    v_target     platform.members%ROWTYPE;
    v_owner_role BIGINT;
    v_owner_left INTEGER;
BEGIN
    v_permission := CASE p_target_status
        WHEN 'active' THEN 'platform:member:resume'
        WHEN 'suspended' THEN 'platform:member:suspend'
        WHEN 'removed' THEN 'platform:member:remove'
        ELSE NULL
    END;
    IF v_permission IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, v_permission);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    -- 近期完整认证（MFA 尚未上线，暂以 15 分钟内 authenticated_at 替代）。
    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '15 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT r.id INTO v_owner_role FROM platform.roles AS r
    WHERE r.code = 'platform_owner' AND r.is_enabled AND r.deleted_at IS NULL;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;

    SELECT m.* INTO v_target FROM platform.members AS m WHERE m.id = p_member_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;
    IF p_version IS NOT NULL AND v_target.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_target.status = 'removed' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF p_target_status = 'active' AND v_target.status <> 'suspended' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF p_target_status = 'suspended' AND v_target.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    -- 不得减少有效 owner 数量至 0。
    IF p_target_status IN ('suspended', 'removed') AND v_owner_role IS NOT NULL THEN
        SELECT count(*) INTO v_owner_left
        FROM platform.members AS m
        JOIN platform.member_roles AS mr ON mr.member_id = m.id AND mr.role_id = v_owner_role
        WHERE m.status = 'active' AND m.id <> p_member_id;
        IF v_owner_left = 0 AND EXISTS (
            SELECT 1 FROM platform.member_roles WHERE member_id = p_member_id AND role_id = v_owner_role
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'LAST_OWNER_PROTECTED');
        END IF;
    END IF;

    UPDATE platform.members AS m
    SET status = p_target_status,
        version = m.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE m.id = p_member_id;

    IF p_target_status = 'removed' THEN
        DELETE FROM platform.member_roles AS mr WHERE mr.member_id = p_member_id;
    END IF;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        CASE p_target_status WHEN 'active' THEN 'member.resume' WHEN 'suspended' THEN 'member.suspend' ELSE 'member.remove' END,
        'member', p_member_id, 'success',
        jsonb_build_object('status', v_target.status), jsonb_build_object('status', p_target_status), NULL
    );

    RETURN jsonb_build_object(
        'ok', true,
        'member', jsonb_build_object('id', p_member_id::TEXT, 'status', p_target_status)
    );
END
$function$;
ALTER FUNCTION api_platform.change_member_status(BYTEA, UUID, BIGINT, TEXT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.change_member_status(BYTEA, UUID, BIGINT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.change_member_status(BYTEA, UUID, BIGINT, TEXT, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.invite_member(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_target_user_id    BIGINT,
    p_token_hash        BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_id     BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:invite');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_target_user_id IS NULL OR p_target_user_id <= 0
       OR p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM auth.users AS u WHERE u.id = p_target_user_id AND u.status = 'active') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;

    -- 重发先撤销旧 pending 邀请。
    UPDATE platform.invitations AS i
    SET status = 'revoked'
    WHERE i.target_user_id = p_target_user_id AND i.status = 'pending';

    INSERT INTO platform.invitations (target_user_id, invited_by, token_hash)
    VALUES (p_target_user_id, (v_auth->>'member_id')::BIGINT, p_token_hash)
    RETURNING id INTO v_id;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member.invite', 'invitation', v_id, 'success',
        NULL, jsonb_build_object('target_user_id', p_target_user_id::TEXT), NULL
    );

    RETURN jsonb_build_object('ok', true, 'invitation_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.invite_member(BYTEA, UUID, BIGINT, BYTEA) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.invite_member(BYTEA, UUID, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.invite_member(BYTEA, UUID, BIGINT, BYTEA) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.revoke_invitation(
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
    v_auth JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:invite');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;

    UPDATE platform.invitations AS i
    SET status = 'revoked'
    WHERE i.id = p_invitation_id AND i.status = 'pending';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVITATION_NOT_FOUND');
    END IF;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member.invitation_revoke', 'invitation', p_invitation_id, 'success',
        NULL, NULL, NULL
    );

    RETURN jsonb_build_object('ok', true, 'invitation_id', p_invitation_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.revoke_invitation(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.revoke_invitation(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.revoke_invitation(BYTEA, UUID, BIGINT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_invitations(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0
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
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:list');
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', i.id::TEXT,
            'target_user_id', i.target_user_id::TEXT,
            'target_name', u.display_name,
            'status', i.status,
            'expires_at', to_char(i.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'created_at', to_char(i.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ) ORDER BY i.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT i0.* FROM platform.invitations AS i0
        ORDER BY i0.id DESC LIMIT p_limit OFFSET p_offset
    ) AS i
    JOIN auth.users AS u ON u.id = i.target_user_id;

    SELECT count(*) INTO v_total FROM platform.invitations;
    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_invitations(BYTEA, UUID, INTEGER, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_invitations(BYTEA, UUID, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_invitations(BYTEA, UUID, INTEGER, INTEGER) TO platform_api;
