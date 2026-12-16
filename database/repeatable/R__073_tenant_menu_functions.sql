-- R__073：租户端当前成员权限与动态菜单。
-- 菜单按成员有效权限过滤；无可见子项的 group 不返回。

CREATE OR REPLACE FUNCTION tenant.menu_tree_for_member(
    p_tenant_id BIGINT,
    p_member_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_result JSONB;
BEGIN
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    WITH RECURSIVE allowed AS (
        SELECT p.code, p.feature_id
        FROM tenant.member_roles AS mr
        JOIN tenant.roles AS r
            ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
           AND r.is_enabled AND r.deleted_at IS NULL
        JOIN tenant.role_permissions AS rp
            ON rp.tenant_id = mr.tenant_id AND rp.role_id = r.id
        JOIN tenant.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.tenant_id = p_tenant_id AND mr.member_id = p_member_id
    ), entitled AS (
        SELECT DISTINCT a.code
        FROM allowed AS a
        LEFT JOIN product.features AS f ON f.id = a.feature_id
        LEFT JOIN product.products AS pr ON pr.id = f.product_id
        WHERE a.feature_id IS NULL
           OR billing.resolve_feature(p_tenant_id, pr.code, f.code)
    ), visible AS (
        SELECT m.*
        FROM tenant.menus AS m
        WHERE m.is_enabled AND m.is_visible
          AND (
              m.menu_type = 'group'
              OR EXISTS (
                  SELECT 1 FROM entitled AS a
                  WHERE a.code = (
                      SELECT p.code FROM tenant.permissions AS p WHERE p.id = m.permission_id
                  )
              )
          )
    ), tree AS (
        SELECT v.*, 1 AS depth
        FROM visible AS v
        WHERE v.parent_id IS NULL
        UNION ALL
        SELECT c.*, t.depth + 1
        FROM visible AS c
        JOIN tree AS t ON c.parent_id = t.id
        WHERE t.depth < 10
    ), leaves AS (
        SELECT t.*
        FROM tree AS t
        WHERE t.menu_type = 'page'
           OR EXISTS (SELECT 1 FROM tree AS c WHERE c.parent_id = t.id)
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', l.id::TEXT,
            'code', l.code,
            'name', l.name,
            'menu_type', l.menu_type,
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
                        'menu_type', c.menu_type,
                        'route_path', c.route_path,
                        'component_key', c.component_key,
                        'icon', c.icon,
                        'sort_order', c.sort_order
                    ) ORDER BY c.sort_order, c.id
                ), '[]'::JSONB)
                FROM leaves AS c WHERE c.parent_id = l.id
            )
        ) ORDER BY l.sort_order, l.id
    ), '[]'::JSONB) INTO v_result
    FROM leaves AS l
    WHERE l.parent_id IS NULL;

    RETURN v_result;
END
$function$;
ALTER FUNCTION tenant.menu_tree_for_member(BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.menu_tree_for_member(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.menu_tree_for_member(BIGINT, BIGINT) TO tenant_executor;


CREATE OR REPLACE FUNCTION api_tenant.list_my_permissions(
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
    v_membership JSONB;
    v_items      JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(DISTINCT p.code ORDER BY p.code), '[]'::JSONB) INTO v_items
    FROM tenant.member_roles AS mr
    JOIN tenant.roles AS r
        ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
       AND r.is_enabled AND r.deleted_at IS NULL
    JOIN tenant.role_permissions AS rp
        ON rp.tenant_id = mr.tenant_id AND rp.role_id = r.id
    JOIN tenant.permissions AS p
        ON p.id = rp.permission_id AND p.is_enabled
    LEFT JOIN product.features AS f ON f.id = p.feature_id
    LEFT JOIN product.products AS pr ON pr.id = f.product_id
    WHERE mr.tenant_id = p_tenant_id
      AND mr.member_id = (v_membership->>'member_id')::BIGINT
      AND (
          p.feature_id IS NULL
          OR billing.resolve_feature(p_tenant_id, pr.code, f.code)
      );

    RETURN jsonb_build_object('ok', true, 'permissions', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_my_permissions(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_my_permissions(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_my_permissions(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_my_menus(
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
    v_membership JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'menu_tree', tenant.menu_tree_for_member(
            p_tenant_id, (v_membership->>'member_id')::BIGINT
        )
    );
END
$function$;
ALTER FUNCTION api_tenant.list_my_menus(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_my_menus(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_my_menus(BYTEA, UUID, BIGINT) TO tenant_api;
