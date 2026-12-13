-- R__077：租户岗位管理与成员岗位分配（文档 04 第 4.6 节）。

CREATE OR REPLACE FUNCTION api_tenant.list_positions(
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
        p_access_token_hash, p_tenant_id, 'tenant:position:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id::TEXT, 'code', p.code, 'name', p.name,
            'description', p.description, 'sort_order', p.sort_order,
            'is_enabled', p.is_enabled, 'version', p.version,
            'member_count', (
                SELECT count(*) FROM tenant.member_positions AS mp
                WHERE mp.tenant_id = p.tenant_id AND mp.position_id = p.id
            )
        ) ORDER BY p.sort_order, p.id
    ), '[]'::JSONB) INTO v_items
    FROM tenant.positions AS p
    WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_positions(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_positions(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_positions(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.create_position(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_description       TEXT DEFAULT NULL,
    p_sort_order        INTEGER DEFAULT 0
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
        p_access_token_hash, p_tenant_id, 'tenant:position:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{0,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    IF EXISTS (
        SELECT 1 FROM tenant.positions AS p
        WHERE p.tenant_id = p_tenant_id AND p.code = p_code AND p.deleted_at IS NULL
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO tenant.positions
        (tenant_id, code, name, description, sort_order, created_by, updated_by)
    VALUES
        (p_tenant_id, p_code, btrim(p_name), p_description, p_sort_order,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.position.create',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'position', v_id, NULL,
        jsonb_build_object('code', p_code, 'name', btrim(p_name)), NULL
    );

    RETURN jsonb_build_object('ok', true, 'position_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_position(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_position(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_position(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.update_position(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_position_id       BIGINT,
    p_name              TEXT,
    p_description       TEXT,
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
    v_pos  tenant.positions%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:position:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_position_id IS NULL OR p_position_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order < 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT p.* INTO v_pos FROM tenant.positions AS p
    WHERE p.tenant_id = p_tenant_id AND p.id = p_position_id AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'POSITION_NOT_FOUND');
    END IF;
    IF v_pos.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF COALESCE(p_is_enabled, TRUE) = FALSE AND EXISTS (
        SELECT 1 FROM tenant.member_positions AS mp
        WHERE mp.tenant_id = p_tenant_id AND mp.position_id = p_position_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'POSITION_IN_USE');
    END IF;

    UPDATE tenant.positions AS p
    SET name = btrim(p_name), description = p_description, sort_order = p_sort_order,
        is_enabled = COALESCE(p_is_enabled, p.is_enabled),
        version = p.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE p.tenant_id = p_tenant_id AND p.id = p_position_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.position.update',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'position', p_position_id,
        jsonb_build_object('name', v_pos.name, 'sort_order', v_pos.sort_order,
                           'is_enabled', v_pos.is_enabled),
        jsonb_build_object('name', btrim(p_name), 'sort_order', p_sort_order,
                           'is_enabled', COALESCE(p_is_enabled, v_pos.is_enabled)), NULL
    );

    RETURN jsonb_build_object('ok', true, 'position_id', p_position_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_position(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_position(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_position(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.delete_position(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_position_id       BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_pos  tenant.positions%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:position:delete');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_position_id IS NULL OR p_position_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT p.* INTO v_pos FROM tenant.positions AS p
    WHERE p.tenant_id = p_tenant_id AND p.id = p_position_id AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'POSITION_NOT_FOUND');
    END IF;
    IF v_pos.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM tenant.member_positions AS mp
        WHERE mp.tenant_id = p_tenant_id AND mp.position_id = p_position_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'POSITION_IN_USE');
    END IF;

    UPDATE tenant.positions AS p
    SET deleted_at = clock_timestamp(), deleted_by = (v_auth->>'user_id')::BIGINT,
        version = p.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE p.tenant_id = p_tenant_id AND p.id = p_position_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.position.delete',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'position', p_position_id,
        jsonb_build_object('code', v_pos.code, 'name', v_pos.name), NULL, NULL
    );

    RETURN jsonb_build_object('ok', true, 'position_id', p_position_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.delete_position(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_position(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_position(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.list_member_positions(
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
    v_items  JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:position:list');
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
        'id', p.id::TEXT, 'code', p.code, 'name', p.name,
        'is_primary', mp.is_primary
    ) ORDER BY p.sort_order, p.id), '[]'::JSONB) INTO v_items
    FROM tenant.member_positions AS mp
    JOIN tenant.positions AS p ON p.tenant_id = mp.tenant_id AND p.id = mp.position_id
    WHERE mp.tenant_id = p_tenant_id AND mp.member_id = p_member_id
      AND p.deleted_at IS NULL;

    RETURN jsonb_build_object(
        'ok', true,
        'member', jsonb_build_object(
            'id', v_member.id::TEXT, 'user_id', v_member.user_id::TEXT,
            'display_name', v_member.display_name, 'status', v_member.status,
            'version', v_member.version
        ),
        'positions', v_items
    );
END
$function$;
ALTER FUNCTION api_tenant.list_member_positions(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_member_positions(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_member_positions(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.set_member_positions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_member_id         BIGINT,
    p_positions         JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_member    tenant.members%ROWTYPE;
    v_item      JSONB;
    v_pid       BIGINT;
    v_primary   BOOLEAN;
    v_count     INTEGER := 0;
    v_primary_count INTEGER := 0;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:position:assign');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_member_id IS NULL OR p_member_id <= 0
       OR p_version IS NULL OR p_version < 1
       OR p_positions IS NULL OR jsonb_typeof(p_positions) <> 'array' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT m.* INTO v_member FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;
    IF v_member.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_positions) AS e
        GROUP BY e.value->>'position_id' HAVING count(*) > 1
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_positions) AS e LOOP
        IF jsonb_typeof(v_item) <> 'object'
           OR (v_item->>'position_id') IS NULL
           OR (v_item->>'position_id') !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_pid := (v_item->>'position_id')::BIGINT;
        v_primary := COALESCE((v_item->>'is_primary')::BOOLEAN, FALSE);
        IF v_primary THEN
            v_primary_count := v_primary_count + 1;
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM tenant.positions AS p
            WHERE p.tenant_id = p_tenant_id AND p.id = v_pid
              AND p.deleted_at IS NULL AND p.is_enabled
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'POSITION_NOT_FOUND');
        END IF;
    END LOOP;

    IF v_primary_count > 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    DELETE FROM tenant.member_positions AS mp
    WHERE mp.tenant_id = p_tenant_id AND mp.member_id = p_member_id;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_positions) AS e LOOP
        INSERT INTO tenant.member_positions
            (tenant_id, member_id, position_id, is_primary, created_by)
        VALUES
            (p_tenant_id, p_member_id, (v_item->>'position_id')::BIGINT,
             COALESCE((v_item->>'is_primary')::BOOLEAN, FALSE),
             (v_auth->>'user_id')::BIGINT);
        v_count := v_count + 1;
    END LOOP;

    UPDATE tenant.members AS m
    SET version = m.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.position.assign',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member', p_member_id, NULL,
        jsonb_build_object('position_count', v_count), NULL
    );

    RETURN jsonb_build_object('ok', true, 'member_id', p_member_id::TEXT,
                              'position_count', v_count, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.set_member_positions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.set_member_positions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.set_member_positions(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) TO tenant_api;
