-- R__075：租户部门创建、编辑、移动、软删除与恢复。
-- 部门树单根、最大深度 20；删除前要求无子部门和成员。

CREATE OR REPLACE FUNCTION api_tenant.create_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_parent_id         BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_sort_order        INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_id     BIGINT;
    v_depth  INTEGER;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:department:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_parent_id IS NULL OR p_parent_id <= 0
       OR p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{0,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    IF NOT EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_parent_id
          AND d.deleted_at IS NULL AND d.is_enabled
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;

    WITH RECURSIVE parents AS (
        SELECT d.id, d.parent_id, 1 AS depth
        FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_parent_id
        UNION ALL
        SELECT d.id, d.parent_id, p.depth + 1
        FROM tenant.departments AS d
        JOIN parents AS p ON d.id = p.parent_id
        WHERE d.tenant_id = p_tenant_id AND p.depth < 20
    )
    SELECT max(depth) INTO v_depth FROM parents;
    IF v_depth >= 20 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.code = p_code AND d.deleted_at IS NULL
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO tenant.departments
        (tenant_id, parent_id, code, name, sort_order, created_by, updated_by)
    VALUES
        (p_tenant_id, p_parent_id, p_code, btrim(p_name), p_sort_order,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.department.create',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'department', v_id, NULL,
        jsonb_build_object('parent_id', p_parent_id::TEXT, 'code', p_code,
                           'name', btrim(p_name), 'sort_order', p_sort_order),
        NULL
    );

    RETURN jsonb_build_object('ok', true, 'department_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.update_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_department_id     BIGINT,
    p_name              TEXT,
    p_sort_order        INTEGER,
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
    v_dept tenant.departments%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:department:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_department_id IS NULL OR p_department_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order < 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT d.* INTO v_dept FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id AND d.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;
    IF v_dept.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_dept.parent_id IS NULL AND COALESCE(p_is_enabled, TRUE) = FALSE THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE tenant.departments AS d
    SET name = btrim(p_name), sort_order = p_sort_order,
        is_enabled = COALESCE(p_is_enabled, d.is_enabled),
        version = d.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.department.update',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'department', p_department_id,
        jsonb_build_object('name', v_dept.name, 'sort_order', v_dept.sort_order,
                           'is_enabled', v_dept.is_enabled),
        jsonb_build_object('name', btrim(p_name), 'sort_order', p_sort_order,
                           'is_enabled', COALESCE(p_is_enabled, v_dept.is_enabled)),
        NULL
    );

    RETURN jsonb_build_object('ok', true, 'department_id', p_department_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_department(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.move_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_department_id     BIGINT,
    p_parent_id         BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_dept  tenant.departments%ROWTYPE;
    v_depth INTEGER;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:department:move');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_department_id IS NULL OR p_department_id <= 0
       OR p_parent_id IS NULL OR p_parent_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT d.* INTO v_dept FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id AND d.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;
    IF v_dept.parent_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_dept.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF p_parent_id = p_department_id OR NOT EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_parent_id
          AND d.deleted_at IS NULL AND d.is_enabled
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF EXISTS (
        WITH RECURSIVE subtree AS (
            SELECT d.id, 1 AS depth
            FROM tenant.departments AS d
            WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id
            UNION ALL
            SELECT d.id, s.depth + 1
            FROM tenant.departments AS d
            JOIN subtree AS s ON d.parent_id = s.id
            WHERE d.tenant_id = p_tenant_id AND d.deleted_at IS NULL AND s.depth < 20
        )
        SELECT 1 FROM subtree WHERE id = p_parent_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    WITH RECURSIVE parents AS (
        SELECT d.id, d.parent_id, 1 AS depth
        FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_parent_id
        UNION ALL
        SELECT d.id, d.parent_id, p.depth + 1
        FROM tenant.departments AS d
        JOIN parents AS p ON d.id = p.parent_id
        WHERE d.tenant_id = p_tenant_id AND p.depth < 20
    )
    SELECT max(depth) INTO v_depth FROM parents;
    IF v_depth >= 20 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE tenant.departments AS d
    SET parent_id = p_parent_id, version = d.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.department.move',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'department', p_department_id,
        jsonb_build_object('parent_id', v_dept.parent_id::TEXT),
        jsonb_build_object('parent_id', p_parent_id::TEXT), NULL
    );

    RETURN jsonb_build_object('ok', true, 'department_id', p_department_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.move_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.move_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.move_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.delete_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_department_id     BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dept tenant.departments%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:department:delete');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_department_id IS NULL OR p_department_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT d.* INTO v_dept FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id AND d.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;
    IF v_dept.parent_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_dept.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.parent_id = p_department_id
          AND d.deleted_at IS NULL
    ) OR EXISTS (
        SELECT 1 FROM tenant.members AS m
        WHERE m.tenant_id = p_tenant_id AND m.department_id = p_department_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_IN_USE');
    END IF;

    UPDATE tenant.departments AS d
    SET deleted_at = clock_timestamp(), deleted_by = (v_auth->>'user_id')::BIGINT,
        version = d.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.department.delete',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'department', p_department_id,
        jsonb_build_object('code', v_dept.code, 'name', v_dept.name), NULL, NULL
    );

    RETURN jsonb_build_object('ok', true, 'department_id', p_department_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.delete_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.restore_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_department_id     BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dept tenant.departments%ROWTYPE;
    v_depth INTEGER;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:department:restore');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_department_id IS NULL OR p_department_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT d.* INTO v_dept FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;
    IF v_dept.deleted_at IS NULL OR v_dept.parent_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_dept.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = v_dept.parent_id
          AND d.deleted_at IS NULL AND d.is_enabled
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;

    WITH RECURSIVE parents AS (
        SELECT d.id, d.parent_id, 1 AS depth
        FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = v_dept.parent_id
        UNION ALL
        SELECT d.id, d.parent_id, p.depth + 1
        FROM tenant.departments AS d
        JOIN parents AS p ON d.id = p.parent_id
        WHERE d.tenant_id = p_tenant_id AND p.depth < 20
    )
    SELECT max(depth) INTO v_depth FROM parents;
    IF v_depth >= 20 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE tenant.departments AS d
    SET deleted_at = NULL, deleted_by = NULL,
        version = d.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.department.restore',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'department', p_department_id, NULL,
        jsonb_build_object('code', v_dept.code, 'name', v_dept.name), NULL
    );

    RETURN jsonb_build_object('ok', true, 'department_id', p_department_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.restore_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.restore_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.restore_department(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;
