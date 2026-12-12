-- R__046：平台成员/角色/权限目录只读函数。
-- 成员展示名通过 auth 受控最小投影取得，不返回凭证；每个函数显式校验平台权限。

CREATE OR REPLACE FUNCTION auth.minimal_identity(p_user_id BIGINT)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT CASE WHEN u.id IS NULL THEN NULL ELSE jsonb_build_object(
        'user_id', u.id::TEXT,
        'display_name', u.display_name,
        'username', (
            SELECT i.normalized_value FROM auth.identities AS i
            WHERE i.user_id = u.id AND i.kind = 'username'
        )
    ) END
    FROM auth.users AS u WHERE u.id = p_user_id
$function$;
ALTER FUNCTION auth.minimal_identity(BIGINT) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION auth.minimal_identity(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.minimal_identity(BIGINT) TO platform_executor, tenant_executor;


CREATE OR REPLACE FUNCTION api_platform.list_members(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('pending', 'active', 'suspended', 'removed') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM platform.members AS m0
        JOIN platform.member_roles AS mr0 ON mr0.member_id = m0.id
        JOIN platform.roles AS r0 ON r0.id = mr0.role_id AND r0.is_enabled AND r0.deleted_at IS NULL
        JOIN platform.role_permissions AS rp0 ON rp0.role_id = r0.id
        JOIN platform.permissions AS p0 ON p0.id = rp0.permission_id AND p0.is_enabled
        WHERE m0.user_id = (v_auth->>'user_id')::BIGINT AND m0.status = 'active'
          AND p0.code = 'platform:member:list'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    SELECT count(*) INTO v_total
    FROM platform.members AS m
    WHERE p_status IS NULL OR m.status = p_status;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id::TEXT,
            'user_id', m.user_id::TEXT,
            'status', m.status,
            'version', m.version,
            'identity', auth.minimal_identity(m.user_id),
            'roles', (
                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'id', r.id::TEXT, 'code', r.code, 'name', r.name
                ) ORDER BY r.id), '[]'::JSONB)
                FROM platform.member_roles AS mr
                JOIN platform.roles AS r
                    ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
                WHERE mr.member_id = m.id
            )
        ) ORDER BY m.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT m0.* FROM platform.members AS m0
        WHERE p_status IS NULL OR m0.status = p_status
        ORDER BY m0.id LIMIT p_limit OFFSET p_offset
    ) AS m;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_members(BYTEA, UUID, INTEGER, INTEGER, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_members(BYTEA, UUID, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_members(BYTEA, UUID, INTEGER, INTEGER, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_roles(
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
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        JOIN platform.member_roles AS mr ON mr.member_id = m.id
        JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p ON p.id = rp.permission_id AND p.is_enabled
        WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active'
          AND p.code = 'platform:role:list'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', r.id::TEXT,
            'code', r.code,
            'name', r.name,
            'description', r.description,
            'is_builtin', r.is_builtin,
            'is_enabled', r.is_enabled,
            'version', r.version,
            'permissions', (
                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'id', p.id::TEXT, 'code', p.code, 'name', p.name, 'module', p.module
                ) ORDER BY p.code), '[]'::JSONB)
                FROM platform.role_permissions AS rp
                JOIN platform.permissions AS p ON p.id = rp.permission_id AND p.is_enabled
                WHERE rp.role_id = r.id
            )
        ) ORDER BY r.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT r0.* FROM platform.roles AS r0
        WHERE r0.deleted_at IS NULL
        ORDER BY r0.id LIMIT p_limit OFFSET p_offset
    ) AS r;

    SELECT count(*) INTO v_total FROM platform.roles AS r0 WHERE r0.deleted_at IS NULL;

    RETURN jsonb_build_object('ok', true, 'roles', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_roles(BYTEA, UUID, INTEGER, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_roles(BYTEA, UUID, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_roles(BYTEA, UUID, INTEGER, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_permissions(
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
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        JOIN platform.member_roles AS mr ON mr.member_id = m.id
        JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p ON p.id = rp.permission_id AND p.is_enabled
        WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active'
          AND p.code = 'platform:permission:list'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id::TEXT,
            'code', p.code,
            'name', p.name,
            'description', p.description,
            'module', p.module,
            'risk_level', p.risk_level,
            'is_delegable', p.is_delegable,
            'is_enabled', p.is_enabled
        ) ORDER BY p.code
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT p0.* FROM platform.permissions AS p0
        ORDER BY p0.code LIMIT p_limit OFFSET p_offset
    ) AS p;

    SELECT count(*) INTO v_total FROM platform.permissions;

    RETURN jsonb_build_object('ok', true, 'permissions', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_permissions(BYTEA, UUID, INTEGER, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_permissions(BYTEA, UUID, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_permissions(BYTEA, UUID, INTEGER, INTEGER) TO platform_api;
