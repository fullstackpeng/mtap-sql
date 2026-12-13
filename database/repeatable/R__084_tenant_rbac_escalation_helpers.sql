-- R__084：租户 RBAC 防提权辅助函数。
-- 数据范围按 none < self < department < department_tree < all 比较；
-- custom_departments 要求授权人拥有 all 或其自定义部门集合为超集。

CREATE OR REPLACE FUNCTION tenant.scope_rank(p_scope TEXT)
RETURNS INTEGER
LANGUAGE sql
IMMUTABLE
AS $function$
    SELECT CASE p_scope
        WHEN 'none' THEN 0
        WHEN 'self' THEN 1
        WHEN 'department' THEN 2
        WHEN 'department_tree' THEN 3
        WHEN 'custom_departments' THEN 3
        WHEN 'all' THEN 4
        ELSE -1
    END;
$function$;
ALTER FUNCTION tenant.scope_rank(TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.scope_rank(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.scope_rank(TEXT) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.actor_permission_scope(
    p_tenant_id     BIGINT,
    p_member_id     BIGINT,
    p_permission_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_found BOOLEAN;
    v_all   BOOLEAN;
    v_tree  BOOLEAN;
    v_dept  BOOLEAN;
    v_self  BOOLEAN;
    v_none  BOOLEAN;
    v_ids   JSONB;
    v_scope TEXT;
BEGIN
    IF p_tenant_id IS NULL OR p_member_id IS NULL OR p_permission_id IS NULL THEN
        RETURN jsonb_build_object('found', false, 'scope', NULL, 'department_ids', '[]'::JSONB);
    END IF;

    SELECT count(*) > 0,
           coalesce(bool_or(rp.data_scope = 'all'), FALSE),
           coalesce(bool_or(rp.data_scope = 'department_tree'), FALSE),
           coalesce(bool_or(rp.data_scope = 'department'), FALSE),
           coalesce(bool_or(rp.data_scope = 'self'), FALSE),
           coalesce(bool_or(rp.data_scope = 'none'), FALSE)
    INTO v_found, v_all, v_tree, v_dept, v_self, v_none
    FROM tenant.member_roles AS mr
    JOIN tenant.roles AS r
        ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
       AND r.is_enabled AND r.deleted_at IS NULL
    JOIN tenant.role_permissions AS rp
        ON rp.tenant_id = r.tenant_id AND rp.role_id = r.id
    WHERE mr.tenant_id = p_tenant_id
      AND mr.member_id = p_member_id
      AND rp.permission_id = p_permission_id;

    SELECT coalesce(jsonb_agg(DISTINCT rpd.department_id::TEXT), '[]'::JSONB)
    INTO v_ids
    FROM tenant.member_roles AS mr
    JOIN tenant.roles AS r
        ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
       AND r.is_enabled AND r.deleted_at IS NULL
    JOIN tenant.role_permissions AS rp
        ON rp.tenant_id = r.tenant_id AND rp.role_id = r.id
       AND rp.permission_id = p_permission_id
       AND rp.data_scope = 'custom_departments'
    JOIN tenant.role_permission_departments AS rpd
        ON rpd.tenant_id = rp.tenant_id AND rpd.role_id = rp.role_id
       AND rpd.permission_id = rp.permission_id
    WHERE mr.tenant_id = p_tenant_id
      AND mr.member_id = p_member_id;

    v_scope := CASE
        WHEN v_all THEN 'all'
        WHEN v_tree THEN 'department_tree'
        WHEN v_ids <> '[]'::JSONB THEN 'custom_departments'
        WHEN v_dept THEN 'department'
        WHEN v_self THEN 'self'
        WHEN v_none THEN 'none'
        ELSE NULL
    END;

    RETURN jsonb_build_object(
        'found', v_found,
        'scope', v_scope,
        'department_ids', v_ids
    );
END
$function$;
ALTER FUNCTION tenant.actor_permission_scope(BIGINT, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.actor_permission_scope(BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.actor_permission_scope(BIGINT, BIGINT, BIGINT) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.can_grant_data_scope(
    p_actor_scope         JSONB,
    p_target_scope        TEXT,
    p_target_departments  BIGINT[]
)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_actor TEXT;
BEGIN
    IF p_actor_scope IS NULL OR (p_actor_scope->>'found')::BOOLEAN IS NOT TRUE THEN
        RETURN FALSE;
    END IF;

    v_actor := p_actor_scope->>'scope';

    IF p_target_scope = 'none' THEN
        RETURN TRUE;
    ELSIF p_target_scope = 'all' THEN
        RETURN v_actor = 'all';
    ELSIF p_target_scope = 'department_tree' THEN
        RETURN v_actor IN ('all', 'department_tree');
    ELSIF p_target_scope = 'department' THEN
        RETURN v_actor IN ('all', 'department_tree', 'department');
    ELSIF p_target_scope = 'self' THEN
        RETURN coalesce(tenant.scope_rank(v_actor), -1) >= 1;
    ELSIF p_target_scope = 'custom_departments' THEN
        IF v_actor = 'all' THEN
            RETURN TRUE;
        END IF;
        IF v_actor <> 'custom_departments' THEN
            RETURN FALSE;
        END IF;
        RETURN NOT EXISTS (
            SELECT 1 FROM unnest(coalesce(p_target_departments, '{}'::BIGINT[])) AS d(id)
            WHERE NOT ((p_actor_scope->'department_ids') ? d.id::TEXT)
        );
    END IF;

    RETURN FALSE;
END
$function$;
ALTER FUNCTION tenant.can_grant_data_scope(JSONB, TEXT, BIGINT[]) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.can_grant_data_scope(JSONB, TEXT, BIGINT[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.can_grant_data_scope(JSONB, TEXT, BIGINT[]) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.role_grantable_by_actor(
    p_tenant_id BIGINT,
    p_member_id BIGINT,
    p_role_id   BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_rp       RECORD;
    v_scope    JSONB;
    v_targets  BIGINT[];
BEGIN
    IF p_tenant_id IS NULL OR p_member_id IS NULL OR p_role_id IS NULL THEN
        RETURN FALSE;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM tenant.roles AS ro
        WHERE ro.tenant_id = p_tenant_id AND ro.id = p_role_id
    ) THEN
        RETURN FALSE;
    END IF;

    FOR v_rp IN
        SELECT rp.permission_id, rp.data_scope, p.is_delegable,
               coalesce((
                   SELECT array_agg(rpd.department_id)
                   FROM tenant.role_permission_departments AS rpd
                   WHERE rpd.tenant_id = rp.tenant_id
                     AND rpd.role_id = rp.role_id
                     AND rpd.permission_id = rp.permission_id
               ), '{}'::BIGINT[]) AS department_ids
        FROM tenant.role_permissions AS rp
        JOIN tenant.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE rp.tenant_id = p_tenant_id AND rp.role_id = p_role_id
    LOOP
        IF NOT v_rp.is_delegable THEN
            RETURN FALSE;
        END IF;

        v_scope := tenant.actor_permission_scope(p_tenant_id, p_member_id, v_rp.permission_id);
        IF NOT tenant.can_grant_data_scope(v_scope, v_rp.data_scope, v_rp.department_ids) THEN
            RETURN FALSE;
        END IF;
    END LOOP;

    RETURN TRUE;
END
$function$;
ALTER FUNCTION tenant.role_grantable_by_actor(BIGINT, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.role_grantable_by_actor(BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.role_grantable_by_actor(BIGINT, BIGINT, BIGINT) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.role_assignable_to_member(
    p_tenant_id        BIGINT,
    p_actor_member_id  BIGINT,
    p_role_id          BIGINT,
    p_target_member_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r       RECORD;
    v_scope JSONB;
BEGIN
    IF NOT tenant.role_grantable_by_actor(p_tenant_id, p_actor_member_id, p_role_id) THEN
        RETURN FALSE;
    END IF;

    -- 部门类数据范围还要求目标成员落在授权人的数据范围内，避免把不可见部门的权限转授出去。
    FOR r IN
        SELECT rp.permission_id, rp.data_scope, p.code, p.scope_kind
        FROM tenant.role_permissions AS rp
        JOIN tenant.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE rp.tenant_id = p_tenant_id AND rp.role_id = p_role_id
          AND p.scope_kind = 'record'
          AND rp.data_scope IN ('department', 'department_tree', 'custom_departments')
    LOOP
        v_scope := tenant.actor_permission_scope(p_tenant_id, p_actor_member_id, r.permission_id);
        IF (v_scope->>'scope') IS DISTINCT FROM 'all' THEN
            IF NOT tenant.member_in_scope(
                p_tenant_id, p_actor_member_id, r.code, p_target_member_id
            ) THEN
                RETURN FALSE;
            END IF;
        END IF;
    END LOOP;

    RETURN TRUE;
END
$function$;
ALTER FUNCTION tenant.role_assignable_to_member(BIGINT, BIGINT, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.role_assignable_to_member(BIGINT, BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.role_assignable_to_member(BIGINT, BIGINT, BIGINT, BIGINT) TO tenant_executor;
