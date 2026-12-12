-- R__051：菜单树函数。按成员有效权限过滤，隐藏/停用祖先的后代不返回，空分组裁剪。

CREATE OR REPLACE FUNCTION api_platform.menu_tree_for_member(
    p_member_id BIGINT
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    WITH RECURSIVE allowed AS (
        SELECT p.code
        FROM platform.member_roles AS mr
        JOIN platform.roles AS r
            ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.member_id = p_member_id
    ), visible AS (
        SELECT m.*
        FROM platform.menus AS m
        WHERE m.is_enabled AND m.is_visible
          AND (m.kind = 'group' OR EXISTS (
              SELECT 1 FROM allowed AS a WHERE a.code = (
                  SELECT p.code FROM platform.permissions AS p WHERE p.id = m.permission_id
              )
          ))
    ), tree AS (
        SELECT v.*, 1 AS depth
        FROM visible AS v
        WHERE v.parent_id IS NULL
        UNION ALL
        SELECT c.*, t.depth + 1
        FROM visible AS c
        JOIN tree AS t ON c.parent_id = t.id
        WHERE t.depth < 5
    ), leaves AS (
        SELECT t.*
        FROM tree AS t
        WHERE t.kind = 'page'
           OR EXISTS (SELECT 1 FROM tree AS c WHERE c.parent_id = t.id)
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', l.id::TEXT,
            'code', l.code,
            'name', l.name,
            'kind', l.kind,
            'route_name', l.route_name,
            'route_path', l.route_path,
            'component_key', l.component_key,
            'icon', l.icon,
            'sort_order', l.sort_order,
            'children', (
                SELECT COALESCE(jsonb_agg(
                    jsonb_build_object(
                        'id', c.id::TEXT,
                        'code', c.code,
                        'name', c.name,
                        'kind', c.kind,
                        'route_name', c.route_name,
                        'route_path', c.route_path,
                        'component_key', c.component_key,
                        'icon', c.icon,
                        'sort_order', c.sort_order
                    ) ORDER BY c.sort_order, c.id
                ), '[]'::JSONB)
                FROM leaves AS c WHERE c.parent_id = l.id
            )
        ) ORDER BY l.sort_order, l.id
    ), '[]'::JSONB)
    FROM leaves AS l
    WHERE l.parent_id IS NULL
$function$;
ALTER FUNCTION api_platform.menu_tree_for_member(BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.menu_tree_for_member(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.menu_tree_for_member(BIGINT) TO platform_executor;


CREATE OR REPLACE FUNCTION api_platform.list_menus(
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
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:menu:list');
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id::TEXT,
            'parent_id', m.parent_id::TEXT,
            'code', m.code,
            'name', m.name,
            'kind', m.kind,
            'route_name', m.route_name,
            'route_path', m.route_path,
            'component_key', m.component_key,
            'icon', m.icon,
            'permission_code', p.code,
            'sort_order', m.sort_order,
            'is_visible', m.is_visible,
            'is_enabled', m.is_enabled
        ) ORDER BY m.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT m0.* FROM platform.menus AS m0
        ORDER BY m0.id LIMIT p_limit OFFSET p_offset
    ) AS m
    LEFT JOIN platform.permissions AS p ON p.id = m.permission_id;

    SELECT count(*) INTO v_total FROM platform.menus;
    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_menus(BYTEA, UUID, INTEGER, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_menus(BYTEA, UUID, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_menus(BYTEA, UUID, INTEGER, INTEGER) TO platform_api;
