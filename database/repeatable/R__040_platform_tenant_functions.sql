-- R__040：平台端租户列表。会话、平台成员与权限均由数据库校验。
-- 支持游标（兼容）与 offset/limit 分页；返回 total 供前端页码展示。

CREATE OR REPLACE FUNCTION api_platform.list_tenants(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_limit             INTEGER DEFAULT 20,
    p_cursor            BIGINT DEFAULT NULL,
    p_status            TEXT DEFAULT NULL,
    p_keyword           TEXT DEFAULT NULL,
    p_offset            INTEGER DEFAULT 0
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
    v_items     JSONB;
    v_next_id   BIGINT;
    v_total     BIGINT;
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
        SELECT 1
        FROM platform.member_roles AS mr
        JOIN platform.roles AS r
            ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.member_id = v_member_id
          AND p.code = 'platform:tenant:list'
    ) INTO v_allowed;

    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_status IS NOT NULL
       AND p_status NOT IN ('pending', 'active', 'suspended', 'closed') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM tenant.tenants AS t0
    WHERE (p_cursor IS NULL OR t0.id > p_cursor)
      AND (p_status IS NULL OR t0.status = p_status)
      AND (
          p_keyword IS NULL OR btrim(p_keyword) = ''
          OR t0.code ILIKE '%' || p_keyword || '%'
          OR t0.name ILIKE '%' || p_keyword || '%'
      );

    SELECT COALESCE(jsonb_agg(
               jsonb_build_object(
                   'id', t.id::TEXT,
                   'code', t.code,
                   'name', t.name,
                   'status', t.status,
                   'owner_member_id', t.owner_member_id::TEXT,
                   'owner_name', api_platform.tenant_owner_name(t.owner_member_id, t.id),
                    'created_at', to_char(t.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
               ) ORDER BY t.id
           ), '[]'::JSONB),
           max(t.id)
    INTO v_items, v_next_id
    FROM (
        SELECT t0.*
        FROM tenant.tenants AS t0
        WHERE (p_cursor IS NULL OR t0.id > p_cursor)
          AND (p_status IS NULL OR t0.status = p_status)
          AND (
              p_keyword IS NULL OR btrim(p_keyword) = ''
              OR t0.code ILIKE '%' || p_keyword || '%'
              OR t0.name ILIKE '%' || p_keyword || '%'
          )
        ORDER BY t0.id
        LIMIT p_limit OFFSET p_offset
    ) AS t;

    RETURN jsonb_build_object(
        'ok', true,
        'items', v_items,
        'total', v_total::TEXT,
        'limit', p_limit,
        'offset', p_offset,
        'next_cursor', CASE WHEN v_next_id IS NULL THEN NULL ELSE v_next_id::TEXT END
    );
END
$function$;
ALTER FUNCTION api_platform.list_tenants(BYTEA, UUID, INTEGER, BIGINT, TEXT, TEXT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_tenants(BYTEA, UUID, INTEGER, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_tenants(BYTEA, UUID, INTEGER, BIGINT, TEXT, TEXT, INTEGER)
    TO platform_api;
