-- R__106：IoT 设备标签预设与设备标签设置。
-- 标签预设由各租户自行维护；设备标签仅用于展示与筛选，不影响 Node-RED 配置版本。

CREATE OR REPLACE FUNCTION iot.seed_default_tags(p_tenant_id BIGINT, p_actor_user_id BIGINT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_dimensions INTEGER;
    v_options    INTEGER;
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    INSERT INTO iot.tag_dimensions
        (tenant_id, code, name, allow_multiple, sort_order, is_enabled, created_by, updated_by)
    SELECT p_tenant_id, v.code, v.name, v.allow_multiple, v.sort_order, TRUE,
           p_actor_user_id, p_actor_user_id
    FROM (VALUES
        ('factory', '厂区', FALSE, 10),
        ('workshop', '车间', FALSE, 20),
        ('device_type', '设备类型', TRUE, 30),
        ('floor', '楼层', FALSE, 40)
    ) AS v(code, name, allow_multiple, sort_order)
    ON CONFLICT (tenant_id, code) DO NOTHING;
    GET DIAGNOSTICS v_dimensions = ROW_COUNT;

    INSERT INTO iot.tag_options
        (tenant_id, dimension_id, code, name, sort_order, is_enabled, created_by, updated_by)
    SELECT p_tenant_id, d.id, v.code, v.name, v.sort_order, TRUE,
           p_actor_user_id, p_actor_user_id
    FROM iot.tag_dimensions AS d
    JOIN (VALUES
        ('factory', 'factory_1', '一厂区', 10),
        ('factory', 'factory_2', '二厂区', 20),
        ('workshop', 'injection', '注塑车间', 10),
        ('workshop', 'assembly', '装配车间', 20),
        ('workshop', 'packaging', '包装车间', 30),
        ('device_type', 'plc', 'PLC', 10),
        ('device_type', 'inverter', '变频器', 20),
        ('device_type', 'meter', '电表', 30),
        ('device_type', 'sensor', '传感器', 40),
        ('device_type', 'pump', '泵', 50),
        ('floor', 'floor_1', '一楼', 10),
        ('floor', 'floor_2', '二楼', 20),
        ('floor', 'floor_3', '三楼', 30),
        ('floor', 'floor_b1', '负一层', 40)
    ) AS v(dimension_code, code, name, sort_order)
      ON v.dimension_code = d.code
    WHERE d.tenant_id = p_tenant_id
    ON CONFLICT (tenant_id, dimension_id, code) DO NOTHING;
    GET DIAGNOSTICS v_options = ROW_COUNT;

    RETURN jsonb_build_object(
        'ok', true,
        'dimensions_created', v_dimensions,
        'options_created', v_options
    );
END
$function$;
ALTER FUNCTION iot.seed_default_tags(BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.seed_default_tags(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.seed_default_tags(BIGINT, BIGINT) TO tenant_executor;

CREATE OR REPLACE FUNCTION api_tenant.list_iot_tags(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dims JSONB;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id::TEXT,
            'code', d.code,
            'name', d.name,
            'allow_multiple', d.allow_multiple,
            'sort_order', d.sort_order,
            'is_enabled', d.is_enabled,
            'version', d.version,
            'options', COALESCE((
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id', o.id::TEXT,
                        'code', o.code,
                        'name', o.name,
                        'sort_order', o.sort_order,
                        'is_enabled', o.is_enabled,
                        'version', o.version
                    ) ORDER BY o.sort_order, o.id
                )
                FROM iot.tag_options AS o
                WHERE o.tenant_id = d.tenant_id AND o.dimension_id = d.id
            ), '[]'::JSONB)
        ) ORDER BY d.sort_order, d.id
    ), '[]'::JSONB)
    INTO v_dims
    FROM iot.tag_dimensions AS d
    WHERE d.tenant_id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'dimensions', v_dims);
END
$function$;
ALTER FUNCTION api_tenant.list_iot_tags(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_tags(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_tags(BYTEA, UUID, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_tag_dimension(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_allow_multiple BOOLEAN,
    p_sort_order INTEGER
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
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order NOT BETWEEN -9999 AND 9999 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF EXISTS (
        SELECT 1 FROM iot.tag_dimensions AS d
        WHERE d.tenant_id = p_tenant_id AND d.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.tag_dimensions
        (tenant_id, code, name, allow_multiple, sort_order, created_by, updated_by)
    VALUES
        (p_tenant_id, p_code, btrim(p_name), COALESCE(p_allow_multiple, FALSE), p_sort_order,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('ok', true, 'dimension_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_iot_tag_dimension(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_tag_dimension(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_tag_dimension(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_tag_dimension(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_dimension_id BIGINT,
    p_name TEXT,
    p_allow_multiple BOOLEAN,
    p_sort_order INTEGER,
    p_is_enabled BOOLEAN,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dim  iot.tag_dimensions%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_dimension_id IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order NOT BETWEEN -9999 AND 9999
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_dim FROM iot.tag_dimensions
    WHERE tenant_id = p_tenant_id AND id = p_dimension_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'TAG_DIMENSION_NOT_FOUND'); END IF;
    IF v_dim.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.tag_dimensions
    SET name = btrim(p_name),
        allow_multiple = COALESCE(p_allow_multiple, allow_multiple),
        sort_order = p_sort_order,
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_dimension_id;

    RETURN jsonb_build_object('ok', true, 'dimension_id', p_dimension_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, TEXT, BOOLEAN, INTEGER, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, TEXT, BOOLEAN, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, TEXT, BOOLEAN, INTEGER, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_tag_dimension(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_dimension_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dim  iot.tag_dimensions%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_dimension_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_dim FROM iot.tag_dimensions
    WHERE tenant_id = p_tenant_id AND id = p_dimension_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'TAG_DIMENSION_NOT_FOUND'); END IF;
    IF v_dim.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    DELETE FROM iot.tag_dimensions WHERE tenant_id = p_tenant_id AND id = p_dimension_id;
    RETURN jsonb_build_object('ok', true, 'dimension_id', p_dimension_id::TEXT);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_tag_dimension(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_tag_option(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_dimension_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_sort_order INTEGER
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
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_dimension_id IS NULL OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order NOT BETWEEN -9999 AND 9999 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    IF NOT EXISTS (
        SELECT 1 FROM iot.tag_dimensions AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_dimension_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TAG_DIMENSION_NOT_FOUND');
    END IF;
    IF EXISTS (
        SELECT 1 FROM iot.tag_options AS o
        WHERE o.tenant_id = p_tenant_id AND o.dimension_id = p_dimension_id AND o.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.tag_options
        (tenant_id, dimension_id, code, name, sort_order, created_by, updated_by)
    VALUES
        (p_tenant_id, p_dimension_id, p_code, btrim(p_name), p_sort_order,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('ok', true, 'option_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_tag_option(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_option_id BIGINT,
    p_name TEXT,
    p_sort_order INTEGER,
    p_is_enabled BOOLEAN,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_opt  iot.tag_options%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_option_id IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_sort_order IS NULL OR p_sort_order NOT BETWEEN -9999 AND 9999
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_opt FROM iot.tag_options
    WHERE tenant_id = p_tenant_id AND id = p_option_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'TAG_OPTION_NOT_FOUND'); END IF;
    IF v_opt.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.tag_options
    SET name = btrim(p_name),
        sort_order = p_sort_order,
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_option_id;

    RETURN jsonb_build_object('ok', true, 'option_id', p_option_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_tag_option(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_option_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_opt  iot.tag_options%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_option_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_opt FROM iot.tag_options
    WHERE tenant_id = p_tenant_id AND id = p_option_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'TAG_OPTION_NOT_FOUND'); END IF;
    IF v_opt.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    DELETE FROM iot.tag_options WHERE tenant_id = p_tenant_id AND id = p_option_id;
    RETURN jsonb_build_object('ok', true, 'option_id', p_option_id::TEXT);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_tag_option(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.set_iot_device_tags(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_device_id BIGINT,
    p_tag_ids JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_raw   JSONB;
    v_text  TEXT;
    v_id    BIGINT;
    v_ids   BIGINT[] := ARRAY[]::BIGINT[];
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL OR p_tag_ids IS NULL
       OR jsonb_typeof(p_tag_ids) <> 'array'
       OR jsonb_array_length(p_tag_ids) > 200 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF NOT EXISTS (
        SELECT 1 FROM iot.devices AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_device_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND');
    END IF;

    FOR v_raw IN SELECT value FROM jsonb_array_elements(p_tag_ids) LOOP
        IF jsonb_typeof(v_raw) NOT IN ('string', 'number') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_text := btrim(v_raw #>> '{}');
        IF v_text !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_id := v_text::BIGINT;
        IF NOT EXISTS (
            SELECT 1 FROM iot.tag_options AS o
            WHERE o.tenant_id = p_tenant_id AND o.id = v_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'TAG_OPTION_NOT_FOUND');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM iot.tag_options AS o
            WHERE o.tenant_id = p_tenant_id AND o.id = v_id AND o.is_enabled
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF NOT (v_id = ANY(v_ids)) THEN
            v_ids := array_append(v_ids, v_id);
        END IF;
    END LOOP;

    DELETE FROM iot.device_tags
    WHERE tenant_id = p_tenant_id AND device_id = p_device_id;

    IF array_length(v_ids, 1) IS NOT NULL THEN
        INSERT INTO iot.device_tags (tenant_id, device_id, option_id, created_by)
        SELECT p_tenant_id, p_device_id, x, (v_auth->>'user_id')::BIGINT
        FROM unnest(v_ids) AS x;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'device_id', p_device_id::TEXT,
        'tags', iot.device_tags_json(p_tenant_id, p_device_id)
    );
END
$function$;
ALTER FUNCTION api_tenant.set_iot_device_tags(BYTEA, UUID, BIGINT, BIGINT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.set_iot_device_tags(BYTEA, UUID, BIGINT, BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.set_iot_device_tags(BYTEA, UUID, BIGINT, BIGINT, JSONB) TO tenant_api;
