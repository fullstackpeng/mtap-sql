-- R__072：租户 RBAC 管理接口（角色、权限目录、成员角色、RBAC 事件）。
-- 自定义角色可管理；内置角色受保护。角色/成员授权写入锁组织 guard 并记录 RBAC 事件。

CREATE OR REPLACE FUNCTION api_tenant.list_permissions(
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
    v_auth  JSONB;
    v_items JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:permission:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id::TEXT, 'code', p.code, 'name', p.name,
            'description', p.description, 'scope_kind', p.scope_kind,
            'is_delegable', p.is_delegable, 'risk_level', p.risk_level
        ) ORDER BY p.code
    ), '[]'::JSONB) INTO v_items
    FROM tenant.permissions AS p
    WHERE p.is_enabled;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_permissions(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_permissions(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_permissions(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_roles(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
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
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', r.id::TEXT, 'code', r.code, 'name', r.name,
            'description', r.description, 'is_builtin', r.is_builtin,
            'is_enabled', r.is_enabled, 'version', r.version,
            'member_count', (
                SELECT count(*) FROM tenant.member_roles AS mr
                WHERE mr.tenant_id = r.tenant_id AND mr.role_id = r.id
            ),
            'permissions', (
                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'permission_id', p.id::TEXT, 'code', p.code,
                    'name', p.name, 'data_scope', rp.data_scope,
                    'department_ids', (
                        SELECT COALESCE(jsonb_agg(rpd.department_id::TEXT ORDER BY rpd.department_id), '[]'::JSONB)
                        FROM tenant.role_permission_departments AS rpd
                        WHERE rpd.tenant_id = rp.tenant_id
                          AND rpd.role_id = rp.role_id
                          AND rpd.permission_id = rp.permission_id
                    )
                ) ORDER BY p.code), '[]'::JSONB)
                FROM tenant.role_permissions AS rp
                JOIN tenant.permissions AS p ON p.id = rp.permission_id
                WHERE rp.tenant_id = r.tenant_id AND rp.role_id = r.id
            )
        ) ORDER BY r.is_builtin DESC, r.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT r0.* FROM tenant.roles AS r0
        WHERE r0.tenant_id = p_tenant_id AND r0.deleted_at IS NULL
        ORDER BY r0.is_builtin DESC, r0.id
        LIMIT p_limit OFFSET p_offset
    ) AS r;

    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_tenant.list_roles(BYTEA, UUID, BIGINT, INTEGER, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_roles(BYTEA, UUID, BIGINT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_roles(BYTEA, UUID, BIGINT, INTEGER, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.create_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_description       TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    IF EXISTS (
        SELECT 1 FROM tenant.roles AS r
        WHERE r.tenant_id = p_tenant_id AND r.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO tenant.roles
        (tenant_id, code, name, description, is_builtin, created_by, updated_by)
    VALUES
        (p_tenant_id, p_code, btrim(p_name), p_description, FALSE,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.create',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role', v_id, NULL,
        jsonb_build_object('code', p_code, 'name', btrim(p_name)), NULL
    );

    RETURN jsonb_build_object('ok', true, 'role_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_role(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_role(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_role(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.update_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_role_id           BIGINT,
    p_name              TEXT,
    p_description       TEXT,
    p_is_enabled        BOOLEAN,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_role tenant.roles%ROWTYPE;
    v_is_owner BOOLEAN;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_role_id IS NULL OR p_role_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT r.* INTO v_role FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id
      AND r.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    v_is_owner := EXISTS (
        SELECT 1 FROM tenant.tenants AS t
        WHERE t.id = p_tenant_id
          AND t.owner_member_id = (v_auth->>'member_id')::BIGINT
    );

    -- 非所有者重新启用角色时，角色权限必须在授权人可转授范围内。
    IF NOT v_role.is_enabled
       AND COALESCE(p_is_enabled, FALSE)
       AND NOT v_is_owner
       AND NOT tenant.role_grantable_by_actor(
           p_tenant_id, (v_auth->>'member_id')::BIGINT, p_role_id
       ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
    END IF;

    UPDATE tenant.roles AS r
    SET name = btrim(p_name), description = p_description,
        is_enabled = COALESCE(p_is_enabled, r.is_enabled),
        version = r.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.update',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role', p_role_id,
        jsonb_build_object('name', v_role.name, 'is_enabled', v_role.is_enabled),
        jsonb_build_object('name', btrim(p_name), 'is_enabled', COALESCE(p_is_enabled, v_role.is_enabled)),
        NULL
    );

    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_role(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_role(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_role(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.delete_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_role_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_role tenant.roles%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:delete');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_role_id IS NULL OR p_role_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT r.* INTO v_role FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id
      AND r.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM tenant.member_roles AS mr
        WHERE mr.tenant_id = p_tenant_id AND mr.role_id = p_role_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_IN_USE');
    END IF;

    UPDATE tenant.roles AS r
    SET deleted_at = clock_timestamp(), deleted_by = (v_auth->>'user_id')::BIGINT,
        version = r.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.delete',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role', p_role_id,
        jsonb_build_object('code', v_role.code, 'name', v_role.name), NULL, NULL
    );

    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.delete_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.restore_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_role_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_role tenant.roles%ROWTYPE;
    v_is_owner BOOLEAN;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:restore');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_role_id IS NULL OR p_role_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT r.* INTO v_role FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin OR v_role.deleted_at IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    v_is_owner := EXISTS (
        SELECT 1 FROM tenant.tenants AS t
        WHERE t.id = p_tenant_id
          AND t.owner_member_id = (v_auth->>'member_id')::BIGINT
    );

    IF v_role.is_enabled
       AND NOT v_is_owner
       AND NOT tenant.role_grantable_by_actor(
           p_tenant_id, (v_auth->>'member_id')::BIGINT, p_role_id
       ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
    END IF;

    UPDATE tenant.roles AS r
    SET deleted_at = NULL, deleted_by = NULL,
        version = r.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.restore',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role', p_role_id, NULL, jsonb_build_object('code', v_role.code), NULL
    );

    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.restore_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.restore_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.restore_role(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.replace_role_permissions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_role_id           BIGINT,
    p_permissions       JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_role      tenant.roles%ROWTYPE;
    v_item      JSONB;
    v_pid       BIGINT;
    v_scope     TEXT;
    v_perm      tenant.permissions%ROWTYPE;
    v_is_owner  BOOLEAN;
    v_count     INTEGER;
    v_dept_json JSONB;
    v_dept_item JSONB;
    v_dept_id   BIGINT;
    v_actor_scope JSONB;
    v_target_depts BIGINT[];
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:grant_permission');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_role_id IS NULL OR p_role_id <= 0
       OR p_version IS NULL OR p_version < 1
       OR p_permissions IS NULL OR jsonb_typeof(p_permissions) <> 'array' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT r.* INTO v_role FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id
      AND r.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    v_is_owner := EXISTS (
        SELECT 1 FROM tenant.tenants AS t
        WHERE t.id = p_tenant_id
          AND t.owner_member_id = (v_auth->>'member_id')::BIGINT
    );

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_permissions) AS e
        GROUP BY e.value->>'permission_id' HAVING count(*) > 1
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_permissions) AS e LOOP
        IF jsonb_typeof(v_item) <> 'object'
           OR (v_item->>'permission_id') IS NULL
           OR (v_item->>'permission_id') !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_pid := (v_item->>'permission_id')::BIGINT;
        v_scope := COALESCE(v_item->>'data_scope', 'none');
        IF v_scope NOT IN ('none', 'self', 'department', 'department_tree', 'custom_departments', 'all') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;

        SELECT p.* INTO v_perm FROM tenant.permissions AS p
        WHERE p.id = v_pid AND p.is_enabled;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF (v_perm.scope_kind = 'none' AND v_scope <> 'none')
           OR (v_perm.scope_kind = 'record' AND v_scope = 'none') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;

        v_dept_json := COALESCE(v_item->'department_ids', '[]'::JSONB);
        IF jsonb_typeof(v_dept_json) <> 'array' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF v_scope = 'custom_departments' THEN
            IF jsonb_array_length(v_dept_json) = 0 THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            FOR v_dept_item IN SELECT e.value FROM jsonb_array_elements(v_dept_json) AS e LOOP
                IF jsonb_typeof(v_dept_item) <> 'string'
                   OR (v_dept_item #>> '{}') !~ '^[1-9][0-9]*$' THEN
                    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
                END IF;
                v_dept_id := (v_dept_item #>> '{}')::BIGINT;
                IF NOT EXISTS (
                    SELECT 1 FROM tenant.departments AS d
                    WHERE d.tenant_id = p_tenant_id AND d.id = v_dept_id
                      AND d.deleted_at IS NULL AND d.is_enabled
                ) THEN
                    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
                END IF;
            END LOOP;
        ELSIF jsonb_array_length(v_dept_json) > 0 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;

        IF NOT v_is_owner THEN
            IF NOT v_perm.is_delegable THEN
                RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
            END IF;

            v_actor_scope := tenant.actor_permission_scope(
                p_tenant_id, (v_auth->>'member_id')::BIGINT, v_pid
            );
            v_target_depts := ARRAY(
                SELECT (e.value #>> '{}')::BIGINT
                FROM jsonb_array_elements(v_dept_json) AS e
            );

            IF NOT tenant.can_grant_data_scope(v_actor_scope, v_scope, v_target_depts) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
            END IF;
        END IF;
    END LOOP;

    DELETE FROM tenant.role_permission_departments AS rpd
    WHERE rpd.tenant_id = p_tenant_id AND rpd.role_id = p_role_id;

    DELETE FROM tenant.role_permissions AS rp
    WHERE rp.tenant_id = p_tenant_id AND rp.role_id = p_role_id;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_permissions) AS e LOOP
        INSERT INTO tenant.role_permissions
            (tenant_id, role_id, permission_id, data_scope, created_by)
        VALUES
            (p_tenant_id, p_role_id, (v_item->>'permission_id')::BIGINT,
             COALESCE(v_item->>'data_scope', 'none'),
             (v_auth->>'user_id')::BIGINT);

        IF COALESCE(v_item->>'data_scope', 'none') = 'custom_departments' THEN
            FOR v_dept_item IN SELECT e.value FROM jsonb_array_elements(COALESCE(v_item->'department_ids', '[]'::JSONB)) AS e LOOP
                INSERT INTO tenant.role_permission_departments
                    (tenant_id, role_id, permission_id, department_id, created_by)
                VALUES
                    (p_tenant_id, p_role_id, (v_item->>'permission_id')::BIGINT,
                     (v_dept_item #>> '{}')::BIGINT, (v_auth->>'user_id')::BIGINT)
                ON CONFLICT DO NOTHING;
            END LOOP;
        END IF;
    END LOOP;

    SELECT count(*) INTO v_count
    FROM tenant.role_permissions AS rp
    WHERE rp.tenant_id = p_tenant_id AND rp.role_id = p_role_id;

    UPDATE tenant.roles AS r
    SET version = r.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE r.tenant_id = p_tenant_id AND r.id = p_role_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.grant_permission',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role', p_role_id, NULL,
        jsonb_build_object('permission_count', v_count), NULL
    );

    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT,
                              'permission_count', v_count, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_members(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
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
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:member:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('pending', 'active', 'suspended', 'removed') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id
      AND (p_status IS NULL OR m.status = p_status)
      AND tenant.member_in_scope(
          p_tenant_id, (v_auth->>'member_id')::BIGINT,
          'tenant:member:list', m.id
      );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id::TEXT, 'user_id', m.user_id::TEXT,
            'display_name', m.display_name, 'employee_code', m.employee_code,
            'department_id', m.department_id::TEXT,
            'department_name', (
                SELECT d.name FROM tenant.departments AS d
                WHERE d.tenant_id = m.tenant_id AND d.id = m.department_id
            ),
            'status', m.status, 'version', m.version,
            'identity', auth.minimal_identity(m.user_id)
        ) ORDER BY m.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT m0.* FROM tenant.members AS m0
        WHERE m0.tenant_id = p_tenant_id
          AND (p_status IS NULL OR m0.status = p_status)
          AND tenant.member_in_scope(
              p_tenant_id, (v_auth->>'member_id')::BIGINT,
              'tenant:member:list', m0.id
          )
        ORDER BY m0.id
        LIMIT p_limit OFFSET p_offset
    ) AS m;

    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_tenant.list_members(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_members(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_members(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_member_roles(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_member_id         BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member tenant.members%ROWTYPE;
    v_roles  JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_member_id IS NULL OR p_member_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT m.* INTO v_member FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id::TEXT, 'code', r.code, 'name', r.name,
        'is_builtin', r.is_builtin
    ) ORDER BY r.id), '[]'::JSONB) INTO v_roles
    FROM tenant.member_roles AS mr
    JOIN tenant.roles AS r ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
    WHERE mr.tenant_id = p_tenant_id AND mr.member_id = p_member_id
      AND r.deleted_at IS NULL;

    RETURN jsonb_build_object(
        'ok', true,
        'member', jsonb_build_object(
            'id', v_member.id::TEXT, 'user_id', v_member.user_id::TEXT,
            'display_name', v_member.display_name, 'status', v_member.status,
            'version', v_member.version
        ),
        'roles', v_roles
    );
END
$function$;
ALTER FUNCTION api_tenant.list_member_roles(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_member_roles(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_member_roles(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.replace_member_roles(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_member_id         BIGINT,
    p_role_ids          JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member tenant.members%ROWTYPE;
    v_owner  BIGINT;
    v_item   JSONB;
    v_role   tenant.roles%ROWTYPE;
    v_count  INTEGER;
    v_is_owner BOOLEAN;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:assign');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_member_id IS NULL OR p_member_id <= 0
       OR p_version IS NULL OR p_version < 1
       OR p_role_ids IS NULL OR jsonb_typeof(p_role_ids) <> 'array' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT t.owner_member_id INTO v_owner
    FROM tenant.tenants AS t WHERE t.id = p_tenant_id;

    SELECT m.* INTO v_member FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;
    IF v_member.id = v_owner THEN
        RETURN jsonb_build_object('ok', false, 'error', 'OWNER_PROTECTED');
    END IF;
    IF v_member.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_member.id = (v_auth->>'member_id')::BIGINT THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SELF_ROLE_CHANGE');
    END IF;
    IF v_member.status NOT IN ('active', 'suspended') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    v_is_owner := EXISTS (
        SELECT 1 FROM tenant.tenants AS t
        WHERE t.id = p_tenant_id
          AND t.owner_member_id = (v_auth->>'member_id')::BIGINT
    );

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_role_ids) AS e
        GROUP BY e.value HAVING count(*) > 1
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_role_ids) AS e LOOP
        IF jsonb_typeof(v_item) <> 'string'
           OR (v_item #>> '{}') !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        SELECT r.* INTO v_role FROM tenant.roles AS r
        WHERE r.tenant_id = p_tenant_id
          AND r.id = (v_item #>> '{}')::BIGINT
          AND r.deleted_at IS NULL;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
        END IF;
        IF v_role.code = 'tenant_owner' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'OWNER_PROTECTED');
        END IF;
        IF NOT v_role.is_enabled THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
        IF NOT v_is_owner
           AND NOT tenant.role_assignable_to_member(
               p_tenant_id, (v_auth->>'member_id')::BIGINT,
               v_role.id, p_member_id
           ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
        END IF;
    END LOOP;

    DELETE FROM tenant.member_roles AS mr
    WHERE mr.tenant_id = p_tenant_id AND mr.member_id = p_member_id;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_role_ids) AS e LOOP
        INSERT INTO tenant.member_roles (tenant_id, member_id, role_id, created_by)
        VALUES (p_tenant_id, p_member_id, (v_item #>> '{}')::BIGINT,
                (v_auth->>'user_id')::BIGINT);
    END LOOP;

    SELECT count(*) INTO v_count
    FROM tenant.member_roles AS mr
    WHERE mr.tenant_id = p_tenant_id AND mr.member_id = p_member_id;

    UPDATE tenant.members AS m
    SET version = m.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.role.assign',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member', p_member_id, NULL,
        jsonb_build_object('role_count', v_count), NULL
    );

    RETURN jsonb_build_object('ok', true, 'member_id', p_member_id::TEXT,
                              'role_count', v_count, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.replace_member_roles(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.replace_member_roles(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.replace_member_roles(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_rbac_events(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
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
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:role:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM tenant.rbac_events AS e WHERE e.tenant_id = p_tenant_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id::TEXT, 'event_type', e.event_type,
            'actor_user_id', e.actor_user_id::TEXT,
            'actor_member_id', e.actor_member_id::TEXT,
            'target_type', e.target_type, 'target_id', e.target_id::TEXT,
            'before_data', e.before_data, 'after_data', e.after_data,
            'reason', e.reason, 'request_id', e.request_id,
            'created_at', e.created_at
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT e0.* FROM tenant.rbac_events AS e0
        WHERE e0.tenant_id = p_tenant_id
        ORDER BY e0.created_at DESC, e0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS e;

    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_tenant.list_rbac_events(BYTEA, UUID, BIGINT, INTEGER, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_rbac_events(BYTEA, UUID, BIGINT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_rbac_events(BYTEA, UUID, BIGINT, INTEGER, INTEGER) TO tenant_api;
