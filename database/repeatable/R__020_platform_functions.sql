-- R__020：平台端对外函数。仅暴露平台身份与有效权限，实际授权由数据库函数完成。

CREATE OR REPLACE FUNCTION api_platform.get_me(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth        JSONB;
    v_member      RECORD;
    v_permissions JSONB;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT m.id, m.user_id, m.status INTO v_member
    FROM platform.members AS m
    WHERE m.user_id = (v_auth->>'user_id')::BIGINT;

    IF NOT FOUND OR v_member.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT COALESCE(jsonb_agg(p.code ORDER BY p.code), '[]'::JSONB)
    INTO v_permissions
    FROM platform.member_roles AS mr
    JOIN platform.roles AS r
        ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
    JOIN platform.role_permissions AS rp ON rp.role_id = r.id
    JOIN platform.permissions AS p
        ON p.id = rp.permission_id AND p.is_enabled
    WHERE mr.member_id = v_member.id;

    RETURN jsonb_build_object(
        'ok', true,
        'member', jsonb_build_object(
            'id', v_member.id::TEXT,
            'user_id', v_member.user_id::TEXT,
            'status', v_member.status
        ),
        'permissions', v_permissions,
        'menu', (
            SELECT COALESCE(jsonb_agg(m.component_key), '[]'::JSONB)
            FROM platform.menus AS m
            WHERE m.kind = 'page' AND m.is_enabled AND m.is_visible
              AND EXISTS (
                  SELECT 1
                  FROM platform.member_roles AS mr
                  JOIN platform.roles AS r
                      ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
                  JOIN platform.role_permissions AS rp ON rp.role_id = r.id
                  JOIN platform.permissions AS p
                      ON p.id = rp.permission_id AND p.is_enabled
                  WHERE mr.member_id = v_member.id AND p.id = m.permission_id
              )
        ),
        'menu_tree', api_platform.menu_tree_for_member(v_member.id)
    );
END
$function$;
ALTER FUNCTION api_platform.get_me(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_me(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_me(BYTEA, UUID) TO platform_api;
