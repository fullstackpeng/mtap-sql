-- R__105：IoT 边缘管理 API、Agent 接口与内部辅助函数。
-- 云端为唯一配置源；网关 Token 鉴权；租户权限与 RLS 双重隔离。

CREATE OR REPLACE FUNCTION iot.json_ts(p_ts TIMESTAMPTZ)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT CASE WHEN p_ts IS NULL THEN NULL
                ELSE to_char(p_ts AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END;
$function$;
ALTER FUNCTION iot.json_ts(TIMESTAMPTZ) OWNER TO db_owner;
REVOKE ALL ON FUNCTION iot.json_ts(TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.json_ts(TIMESTAMPTZ) TO db_owner, tenant_executor, platform_executor;

CREATE OR REPLACE FUNCTION iot.gateway_json(p_gateway iot.gateways)
RETURNS JSONB
LANGUAGE sql
VOLATILE
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT jsonb_build_object(
        'id', p_gateway.id::TEXT,
        'tenant_id', p_gateway.tenant_id::TEXT,
        'code', p_gateway.code,
        'name', p_gateway.name,
        'description', p_gateway.description,
        'is_enabled', p_gateway.is_enabled,
        'registered', p_gateway.token_hash IS NOT NULL,
        'enrollment_pending', p_gateway.enrollment_code_hash IS NOT NULL,
        'enrollment_expires_at', iot.json_ts(p_gateway.enrollment_expires_at),
        'online', p_gateway.is_enabled
            AND p_gateway.last_seen_at IS NOT NULL
            AND p_gateway.last_seen_at >= clock_timestamp() - interval '90 seconds',
        'last_seen_at', iot.json_ts(p_gateway.last_seen_at),
        'agent_version', p_gateway.agent_version,
        'node_red_version', p_gateway.node_red_version,
        'node_red_status', p_gateway.node_red_status,
        'desired_config_version', p_gateway.desired_config_version,
        'applied_config_version', p_gateway.applied_config_version,
        'last_sync_status', p_gateway.last_sync_status,
        'last_sync_error', p_gateway.last_sync_error,
        'last_sync_at', iot.json_ts(p_gateway.last_sync_at),
        'version', p_gateway.version,
        'created_at', iot.json_ts(p_gateway.created_at),
        'updated_at', iot.json_ts(p_gateway.updated_at)
    );
$function$;
ALTER FUNCTION iot.gateway_json(iot.gateways) OWNER TO db_owner;
REVOKE ALL ON FUNCTION iot.gateway_json(iot.gateways) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.gateway_json(iot.gateways) TO tenant_executor, platform_executor;

CREATE OR REPLACE FUNCTION iot.device_tags_json(p_tenant_id BIGINT, p_device_id BIGINT)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'dimension_id', d.id::TEXT,
            'dimension_code', d.code,
            'dimension_name', d.name,
            'allow_multiple', d.allow_multiple,
            'option_id', o.id::TEXT,
            'option_code', o.code,
            'option_name', o.name
        ) ORDER BY d.sort_order, d.id, o.sort_order, o.id
    ), '[]'::JSONB)
    FROM iot.device_tags AS dt
    JOIN iot.tag_options AS o
      ON o.tenant_id = dt.tenant_id AND o.id = dt.option_id
    JOIN iot.tag_dimensions AS d
      ON d.tenant_id = o.tenant_id AND d.id = o.dimension_id
    WHERE dt.tenant_id = p_tenant_id AND dt.device_id = p_device_id;
$function$;
ALTER FUNCTION iot.device_tags_json(BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.device_tags_json(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.device_tags_json(BIGINT, BIGINT) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.endpoint_params_valid(p_protocol TEXT, p_params JSONB)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_text TEXT;
BEGIN
    IF p_params IS NULL OR jsonb_typeof(p_params) <> 'object' THEN
        RETURN FALSE;
    END IF;
    IF p_protocol = 's7' THEN
        IF p_params ? 'rack' THEN
            v_text := p_params->>'rack';
            IF v_text IS NULL OR v_text !~ '^[0-7]$' THEN RETURN FALSE; END IF;
        END IF;
        IF p_params ? 'slot' THEN
            v_text := p_params->>'slot';
            IF v_text IS NULL OR v_text !~ '^([0-9]|[12][0-9]|3[01])$' THEN RETURN FALSE; END IF;
        END IF;
        RETURN TRUE;
    ELSIF p_protocol = 'modbus_tcp' THEN
        IF p_params ? 'unit_id' THEN
            v_text := p_params->>'unit_id';
            IF v_text IS NULL OR v_text !~ '^([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$' THEN
                RETURN FALSE;
            END IF;
        END IF;
        IF p_params ? 'command_delay' THEN
            v_text := p_params->>'command_delay';
            IF v_text IS NULL OR v_text !~ '^[0-9]{1,4}$' THEN RETURN FALSE; END IF;
        END IF;
        RETURN TRUE;
    END IF;
    RETURN FALSE;
END
$function$;
ALTER FUNCTION iot.endpoint_params_valid(TEXT, JSONB) OWNER TO db_owner;
REVOKE ALL ON FUNCTION iot.endpoint_params_valid(TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.endpoint_params_valid(TEXT, JSONB) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.resolve_gateway_by_enrollment(p_hash BYTEA)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_gw iot.gateways%ROWTYPE;
BEGIN
    IF p_hash IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ENROLLMENT_CODE');
    END IF;
    SELECT g.* INTO v_gw
    FROM iot.gateways AS g
    WHERE g.enrollment_code_hash = p_hash
      AND g.is_enabled
      AND g.enrollment_expires_at IS NOT NULL
      AND g.enrollment_expires_at > clock_timestamp()
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ENROLLMENT_CODE');
    END IF;
    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', v_gw.tenant_id::TEXT,
        'gateway_id', v_gw.id::TEXT,
        'gateway_code', v_gw.code
    );
END
$function$;
ALTER FUNCTION iot.resolve_gateway_by_enrollment(BYTEA) OWNER TO db_owner;
REVOKE ALL ON FUNCTION iot.resolve_gateway_by_enrollment(BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.resolve_gateway_by_enrollment(BYTEA) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.resolve_gateway_by_token(p_hash BYTEA)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_gw iot.gateways%ROWTYPE;
BEGIN
    IF p_hash IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;
    SELECT g.* INTO v_gw
    FROM iot.gateways AS g
    WHERE g.token_hash = p_hash
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;
    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', v_gw.tenant_id::TEXT,
        'gateway_id', v_gw.id::TEXT,
        'gateway_code', v_gw.code
    );
END
$function$;
ALTER FUNCTION iot.resolve_gateway_by_token(BYTEA) OWNER TO db_owner;
REVOKE ALL ON FUNCTION iot.resolve_gateway_by_token(BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.resolve_gateway_by_token(BYTEA) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.build_gateway_config(p_tenant_id BIGINT, p_gateway_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_config JSONB;
BEGIN
    SELECT jsonb_build_object(
        'gateway', jsonb_build_object(
            'id', g.id::TEXT,
            'code', g.code,
            'name', g.name,
            'is_enabled', g.is_enabled
        ),
        'devices', COALESCE((
            SELECT jsonb_agg(
                jsonb_build_object(
                    'id', d.id::TEXT,
                    'code', d.code,
                    'name', d.name,
                    'is_enabled', d.is_enabled,
                    'endpoints', COALESCE((
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'id', e.id::TEXT,
                                'code', e.code,
                                'name', e.name,
                                'protocol', e.protocol,
                                'host', e.host,
                                'port', e.port,
                                'poll_interval_ms', e.poll_interval_ms,
                                'timeout_ms', e.timeout_ms,
                                'params', e.params,
                                'is_enabled', e.is_enabled,
                                'flow_binding', (
                                    SELECT jsonb_build_object(
                                        'flow_key', fb.flow_key,
                                        'template_key', fb.template_key,
                                        'is_enabled', fb.is_enabled
                                    )
                                    FROM iot.flow_bindings AS fb
                                    WHERE fb.tenant_id = e.tenant_id AND fb.endpoint_id = e.id
                                    LIMIT 1
                                ),
                                'points', COALESCE((
                                    SELECT jsonb_agg(
                                        jsonb_build_object(
                                            'id', p.id::TEXT,
                                            'code', p.code,
                                            'name', p.name,
                                            'address', p.address,
                                            'register_type', p.register_type,
                                            'data_type', p.data_type,
                                            'quantity', p.quantity,
                                            'unit', p.unit,
                                            'scale_factor', p.scale_factor,
                                            'byte_order', p.byte_order,
                                            'sample_interval_ms', p.sample_interval_ms,
                                            'is_enabled', p.is_enabled
                                        ) ORDER BY p.id
                                    )
                                    FROM iot.data_points AS p
                                    WHERE p.tenant_id = e.tenant_id AND p.endpoint_id = e.id
                                ), '[]'::JSONB)
                            ) ORDER BY e.id
                        )
                        FROM iot.device_endpoints AS e
                        WHERE e.tenant_id = d.tenant_id AND e.device_id = d.id
                    ), '[]'::JSONB)
                ) ORDER BY d.id
            )
            FROM iot.devices AS d
            WHERE d.tenant_id = g.tenant_id AND d.gateway_id = g.id
        ), '[]'::JSONB)
    )
    INTO v_config
    FROM iot.gateways AS g
    WHERE g.tenant_id = p_tenant_id AND g.id = p_gateway_id;

    RETURN v_config;
END
$function$;
ALTER FUNCTION iot.build_gateway_config(BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.build_gateway_config(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.build_gateway_config(BIGINT, BIGINT) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.publish_gateway_config(
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_actor_user_id BIGINT,
    p_summary TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_version INTEGER;
    v_config JSONB;
BEGIN
    SELECT g.desired_config_version + 1 INTO v_version
    FROM iot.gateways AS g
    WHERE g.tenant_id = p_tenant_id AND g.id = p_gateway_id
    FOR UPDATE;
    IF v_version IS NULL THEN
        RETURN NULL;
    END IF;

    UPDATE iot.gateways
    SET desired_config_version = v_version,
        last_sync_status = 'pending',
        last_sync_error = NULL
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id;

    v_config := iot.build_gateway_config(p_tenant_id, p_gateway_id);
    INSERT INTO iot.gateway_config_revisions
        (tenant_id, gateway_id, version, config, change_summary, created_by)
    VALUES
        (p_tenant_id, p_gateway_id, v_version, v_config, p_summary, p_actor_user_id);

    RETURN v_version;
END
$function$;
ALTER FUNCTION iot.publish_gateway_config(BIGINT, BIGINT, BIGINT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.publish_gateway_config(BIGINT, BIGINT, BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.publish_gateway_config(BIGINT, BIGINT, BIGINT, TEXT) TO tenant_executor;

-- ============ 租户端：网关 ============

CREATE OR REPLACE FUNCTION api_tenant.list_iot_gateways(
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
    v_auth  JSONB;
    v_items JSONB;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(iot.gateway_json(g) ORDER BY g.id), '[]'::JSONB)
    INTO v_items
    FROM iot.gateways AS g
    WHERE g.tenant_id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_iot_gateways(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_gateways(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_gateways(BYTEA, UUID, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_gateway(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_description TEXT,
    p_enrollment_hash BYTEA,
    p_enrollment_expires_at TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
    v_ver  INTEGER;
    v_gw   iot.gateways%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_description IS NOT NULL AND char_length(p_description) > 500
       OR p_enrollment_hash IS NULL OR octet_length(p_enrollment_hash) <> 32
       OR p_enrollment_expires_at IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF EXISTS (SELECT 1 FROM iot.gateways AS g WHERE g.tenant_id = p_tenant_id AND g.code = p_code) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.gateways
        (tenant_id, code, name, description, enrollment_code_hash, enrollment_expires_at,
         created_by, updated_by)
    VALUES
        (p_tenant_id, p_code, btrim(p_name), NULLIF(btrim(COALESCE(p_description, '')), ''),
         p_enrollment_hash, p_enrollment_expires_at,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_id, (v_auth->>'user_id')::BIGINT, 'gateway.create');

    SELECT * INTO v_gw FROM iot.gateways WHERE tenant_id = p_tenant_id AND id = v_id;
    RETURN jsonb_build_object(
        'ok', true,
        'gateway', iot.gateway_json(v_gw),
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.create_iot_gateway(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BYTEA, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_gateway(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BYTEA, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_gateway(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BYTEA, TIMESTAMPTZ) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_gateway(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_name TEXT,
    p_description TEXT,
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
    v_gw   iot.gateways%ROWTYPE;
    v_ver  INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_gateway_id IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_description IS NOT NULL AND char_length(p_description) > 500
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_NOT_FOUND'); END IF;
    IF v_gw.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.gateways
    SET name = btrim(p_name),
        description = NULLIF(btrim(COALESCE(p_description, '')), ''),
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id
    RETURNING * INTO v_gw;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, p_gateway_id, (v_auth->>'user_id')::BIGINT, 'gateway.update');
    SELECT * INTO v_gw FROM iot.gateways WHERE tenant_id = p_tenant_id AND id = p_gateway_id;

    RETURN jsonb_build_object(
        'ok', true,
        'gateway', iot.gateway_json(v_gw),
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.update_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.issue_iot_gateway_enrollment(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_enrollment_hash BYTEA,
    p_enrollment_expires_at TIMESTAMPTZ,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_gw   iot.gateways%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_gateway_id IS NULL OR p_enrollment_hash IS NULL
       OR octet_length(p_enrollment_hash) <> 32
       OR p_enrollment_expires_at IS NULL
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_NOT_FOUND'); END IF;
    IF v_gw.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.gateways
    SET enrollment_code_hash = p_enrollment_hash,
        enrollment_expires_at = p_enrollment_expires_at,
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id
    RETURNING * INTO v_gw;

    RETURN jsonb_build_object(
        'ok', true,
        'gateway', iot.gateway_json(v_gw),
        'enrollment_expires_at', iot.json_ts(p_enrollment_expires_at)
    );
END
$function$;
ALTER FUNCTION api_tenant.issue_iot_gateway_enrollment(BYTEA, UUID, BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.issue_iot_gateway_enrollment(BYTEA, UUID, BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.issue_iot_gateway_enrollment(BYTEA, UUID, BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.revoke_iot_gateway_token(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_gw   iot.gateways%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_gateway_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_NOT_FOUND'); END IF;
    IF v_gw.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.gateways
    SET token_hash = NULL, token_issued_at = NULL,
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id
    RETURNING * INTO v_gw;
    RETURN jsonb_build_object('ok', true, 'gateway', iot.gateway_json(v_gw));
END
$function$;
ALTER FUNCTION api_tenant.revoke_iot_gateway_token(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.revoke_iot_gateway_token(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.revoke_iot_gateway_token(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_gateway(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_gw   iot.gateways%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_gateway_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = p_tenant_id AND id = p_gateway_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_NOT_FOUND'); END IF;
    IF v_gw.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;
    IF EXISTS (SELECT 1 FROM iot.devices AS d WHERE d.tenant_id = p_tenant_id AND d.gateway_id = p_gateway_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_IN_USE');
    END IF;

    DELETE FROM iot.gateways WHERE tenant_id = p_tenant_id AND id = p_gateway_id;
    RETURN jsonb_build_object('ok', true, 'gateway_id', p_gateway_id::TEXT);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_gateway(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

-- ============ 租户端：设备 ============

DROP FUNCTION IF EXISTS api_tenant.list_iot_devices(BYTEA, UUID, BIGINT);
CREATE OR REPLACE FUNCTION api_tenant.list_iot_devices(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_tag_id BIGINT DEFAULT NULL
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
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id::TEXT,
            'gateway_id', d.gateway_id::TEXT,
            'gateway_code', gw.code,
            'gateway_name', gw.name,
            'code', d.code,
            'name', d.name,
            'description', d.description,
            'is_enabled', d.is_enabled,
            'version', d.version,
            'tags', iot.device_tags_json(d.tenant_id, d.id),
            'endpoint_count', (
                SELECT count(*) FROM iot.device_endpoints AS e
                WHERE e.tenant_id = d.tenant_id AND e.device_id = d.id
            ),
            'point_count', (
                SELECT count(*) FROM iot.data_points AS p
                JOIN iot.device_endpoints AS e2
                  ON e2.tenant_id = p.tenant_id AND e2.id = p.endpoint_id
                WHERE e2.tenant_id = d.tenant_id AND e2.device_id = d.id
            ),
            'created_at', iot.json_ts(d.created_at),
            'updated_at', iot.json_ts(d.updated_at)
        ) ORDER BY d.id
    ), '[]'::JSONB)
    INTO v_items
    FROM iot.devices AS d
    JOIN iot.gateways AS gw ON gw.tenant_id = d.tenant_id AND gw.id = d.gateway_id
    WHERE d.tenant_id = p_tenant_id
      AND (
          p_tag_id IS NULL
          OR EXISTS (
              SELECT 1 FROM iot.device_tags AS dt
              WHERE dt.tenant_id = d.tenant_id
                AND dt.device_id = d.id
                AND dt.option_id = p_tag_id
          )
      );

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_iot_devices(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_devices(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_devices(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.get_iot_device(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_device_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_device JSONB;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT'); END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT jsonb_build_object(
        'id', d.id::TEXT,
        'gateway_id', d.gateway_id::TEXT,
        'gateway_code', gw.code,
        'gateway_name', gw.name,
        'code', d.code,
        'name', d.name,
        'description', d.description,
        'is_enabled', d.is_enabled,
        'version', d.version,
        'tags', iot.device_tags_json(d.tenant_id, d.id),
        'created_at', iot.json_ts(d.created_at),
        'updated_at', iot.json_ts(d.updated_at),
        'virtual_points', COALESCE((
            SELECT jsonb_agg(
                jsonb_build_object(
                    'id', vp.id::TEXT,
                    'code', vp.code,
                    'name', vp.name,
                    'rule_type', vp.rule_type,
                    'expression', vp.expression,
                    'window_source', vp.window_source,
                    'aggregate_func', vp.aggregate_func,
                    'window_seconds', vp.window_seconds,
                    'unit', vp.unit,
                    'data_type', vp.data_type,
                    'is_enabled', vp.is_enabled,
                    'version', vp.version,
                    'latest_value', vl.value,
                    'latest_quality', vl.quality,
                    'latest_collected_at', iot.json_ts(vl.collected_at),
                    'latest_updated_at', iot.json_ts(vl.updated_at)
                ) ORDER BY vp.id
            )
            FROM iot.data_points AS vp
            LEFT JOIN iot.point_latest AS vl
              ON vl.tenant_id = vp.tenant_id AND vl.point_id = vp.id
            WHERE vp.tenant_id = d.tenant_id
              AND vp.device_id = d.id
              AND vp.point_kind = 'virtual'
        ), '[]'::JSONB),
        'endpoints', COALESCE((
            SELECT jsonb_agg(
                jsonb_build_object(
                    'id', e.id::TEXT,
                    'code', e.code,
                    'name', e.name,
                    'protocol', e.protocol,
                    'host', e.host,
                    'port', e.port,
                    'poll_interval_ms', e.poll_interval_ms,
                    'timeout_ms', e.timeout_ms,
                    'params', e.params,
                    'is_enabled', e.is_enabled,
                    'runtime_status', e.runtime_status,
                    'last_status_at', iot.json_ts(e.last_status_at),
                    'last_status_error', e.last_status_error,
                    'last_status_latency_ms', e.last_status_latency_ms,
                    'version', e.version,
                    'flow_binding', (
                        SELECT jsonb_build_object(
                            'id', fb.id::TEXT,
                            'flow_key', fb.flow_key,
                            'template_key', fb.template_key,
                            'is_enabled', fb.is_enabled
                        )
                        FROM iot.flow_bindings AS fb
                        WHERE fb.tenant_id = e.tenant_id AND fb.endpoint_id = e.id
                        LIMIT 1
                    ),
                    'points', COALESCE((
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'id', p.id::TEXT,
                                'code', p.code,
                                'name', p.name,
                                'address', p.address,
                                'register_type', p.register_type,
                                'data_type', p.data_type,
                                'quantity', p.quantity,
                                'unit', p.unit,
                                'scale_factor', p.scale_factor::TEXT,
                                'byte_order', p.byte_order,
                                'sample_interval_ms', p.sample_interval_ms,
                                'is_enabled', p.is_enabled,
                                'version', p.version
                            ) ORDER BY p.id
                        )
                        FROM iot.data_points AS p
                        WHERE p.tenant_id = e.tenant_id AND p.endpoint_id = e.id
                          AND p.point_kind = 'raw'
                    ), '[]'::JSONB)
                ) ORDER BY e.id
            )
            FROM iot.device_endpoints AS e
            WHERE e.tenant_id = d.tenant_id AND e.device_id = d.id
        ), '[]'::JSONB)
    )
    INTO v_device
    FROM iot.devices AS d
    JOIN iot.gateways AS gw ON gw.tenant_id = d.tenant_id AND gw.id = d.gateway_id
    WHERE d.tenant_id = p_tenant_id AND d.id = p_device_id;

    IF v_device IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND'); END IF;
    RETURN jsonb_build_object('ok', true, 'device', v_device);
END
$function$;
ALTER FUNCTION api_tenant.get_iot_device(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_iot_device(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_iot_device(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_device(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_gateway_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_description TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
    v_ver  INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_gateway_id IS NULL OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_description IS NOT NULL AND char_length(p_description) > 500 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    IF NOT EXISTS (SELECT 1 FROM iot.gateways AS g WHERE g.tenant_id = p_tenant_id AND g.id = p_gateway_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'GATEWAY_NOT_FOUND');
    END IF;
    IF EXISTS (
        SELECT 1 FROM iot.devices AS d
        WHERE d.tenant_id = p_tenant_id AND d.gateway_id = p_gateway_id AND d.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.devices
        (tenant_id, gateway_id, code, name, description, created_by, updated_by)
    VALUES
        (p_tenant_id, p_gateway_id, p_code, btrim(p_name),
         NULLIF(btrim(COALESCE(p_description, '')), ''),
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, p_gateway_id, (v_auth->>'user_id')::BIGINT, 'device.create');
    RETURN jsonb_build_object(
        'ok', true, 'device_id', v_id::TEXT, 'gateway_id', p_gateway_id::TEXT,
        'version', 1, 'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.create_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_device(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_device_id BIGINT,
    p_name TEXT,
    p_description TEXT,
    p_is_enabled BOOLEAN,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_dev   iot.devices%ROWTYPE;
    v_ver   INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_description IS NOT NULL AND char_length(p_description) > 500
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_dev FROM iot.devices
    WHERE tenant_id = p_tenant_id AND id = p_device_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND'); END IF;
    IF v_dev.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    UPDATE iot.devices
    SET name = btrim(p_name),
        description = NULLIF(btrim(COALESCE(p_description, '')), ''),
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_device_id;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'device.update');
    RETURN jsonb_build_object(
        'ok', true, 'device_id', p_device_id::TEXT, 'version', p_version + 1,
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.update_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_device(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_device(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_device_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_dev  iot.devices%ROWTYPE;
    v_ver  INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_dev FROM iot.devices
    WHERE tenant_id = p_tenant_id AND id = p_device_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND'); END IF;
    IF v_dev.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    DELETE FROM iot.devices WHERE tenant_id = p_tenant_id AND id = p_device_id;
    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'device.delete');
    RETURN jsonb_build_object('ok', true, 'device_id', p_device_id::TEXT, 'desired_config_version', v_ver);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_device(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_device(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_device(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

-- ============ 租户端：协议端点与流程绑定 ============

CREATE OR REPLACE FUNCTION api_tenant.create_iot_endpoint(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_device_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_protocol TEXT,
    p_host TEXT,
    p_port INTEGER,
    p_poll_interval_ms INTEGER,
    p_timeout_ms INTEGER,
    p_params JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_dev     iot.devices%ROWTYPE;
    v_id      BIGINT;
    v_flow_key TEXT;
    v_template TEXT;
    v_ver     INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_protocol NOT IN ('s7', 'modbus_tcp')
       OR p_host IS NULL OR char_length(btrim(p_host)) NOT BETWEEN 1 AND 255
       OR p_port IS NULL OR p_port NOT BETWEEN 1 AND 65535
       OR p_poll_interval_ms IS NULL OR p_poll_interval_ms NOT BETWEEN 100 AND 3600000
       OR p_timeout_ms IS NULL OR p_timeout_ms NOT BETWEEN 100 AND 60000
       OR NOT iot.endpoint_params_valid(p_protocol, COALESCE(p_params, '{}'::JSONB)) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_dev FROM iot.devices
    WHERE tenant_id = p_tenant_id AND id = p_device_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND'); END IF;
    IF EXISTS (
        SELECT 1 FROM iot.device_endpoints AS e
        WHERE e.tenant_id = p_tenant_id AND e.device_id = p_device_id AND e.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.device_endpoints
        (tenant_id, device_id, code, name, protocol, host, port,
         poll_interval_ms, timeout_ms, params, created_by, updated_by)
    VALUES
        (p_tenant_id, p_device_id, p_code, btrim(p_name), p_protocol, btrim(p_host), p_port,
         p_poll_interval_ms, p_timeout_ms, COALESCE(p_params, '{}'::JSONB),
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    v_flow_key := v_dev.code || '/' || p_code;
    v_template := CASE WHEN p_protocol = 's7' THEN 's7_read' ELSE 'modbus_tcp_read' END;
    INSERT INTO iot.flow_bindings
        (tenant_id, device_id, endpoint_id, flow_key, template_key, created_by, updated_by)
    VALUES
        (p_tenant_id, p_device_id, v_id, v_flow_key, v_template,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT);

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'endpoint.create');
    RETURN jsonb_build_object(
        'ok', true,
        'endpoint_id', v_id::TEXT,
        'device_id', p_device_id::TEXT,
        'version', 1,
        'flow_binding', jsonb_build_object('flow_key', v_flow_key, 'template_key', v_template),
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.create_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_endpoint(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_endpoint_id BIGINT,
    p_name TEXT,
    p_host TEXT,
    p_port INTEGER,
    p_poll_interval_ms INTEGER,
    p_timeout_ms INTEGER,
    p_params JSONB,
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
    v_ep   iot.device_endpoints%ROWTYPE;
    v_dev  iot.devices%ROWTYPE;
    v_ver  INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_ep FROM iot.device_endpoints
    WHERE tenant_id = p_tenant_id AND id = p_endpoint_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ENDPOINT_NOT_FOUND'); END IF;
    IF p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF v_ep.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;
    IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_host IS NULL OR char_length(btrim(p_host)) NOT BETWEEN 1 AND 255
       OR p_port IS NULL OR p_port NOT BETWEEN 1 AND 65535
       OR p_poll_interval_ms IS NULL OR p_poll_interval_ms NOT BETWEEN 100 AND 3600000
       OR p_timeout_ms IS NULL OR p_timeout_ms NOT BETWEEN 100 AND 60000
       OR NOT iot.endpoint_params_valid(v_ep.protocol, COALESCE(p_params, '{}'::JSONB)) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_dev FROM iot.devices
    WHERE tenant_id = p_tenant_id AND id = v_ep.device_id;

    UPDATE iot.device_endpoints
    SET name = btrim(p_name),
        host = btrim(p_host),
        port = p_port,
        poll_interval_ms = p_poll_interval_ms,
        timeout_ms = p_timeout_ms,
        params = COALESCE(p_params, '{}'::JSONB),
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        runtime_status = 'unknown',
        last_status_at = NULL,
        last_status_error = NULL,
        last_status_latency_ms = NULL,
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_endpoint_id;

    PERFORM iot.evaluate_endpoint_alerts(p_tenant_id, p_endpoint_id, 'unknown', clock_timestamp());

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'endpoint.update');
    RETURN jsonb_build_object(
        'ok', true, 'endpoint_id', p_endpoint_id::TEXT, 'version', p_version + 1,
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.update_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, INTEGER, INTEGER, INTEGER, JSONB, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_endpoint(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_endpoint_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_ep   iot.device_endpoints%ROWTYPE;
    v_dev  iot.devices%ROWTYPE;
    v_ver  INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_endpoint_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_ep FROM iot.device_endpoints
    WHERE tenant_id = p_tenant_id AND id = p_endpoint_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ENDPOINT_NOT_FOUND'); END IF;
    IF v_ep.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;
    SELECT * INTO v_dev FROM iot.devices WHERE tenant_id = p_tenant_id AND id = v_ep.device_id;

    DELETE FROM iot.device_endpoints WHERE tenant_id = p_tenant_id AND id = p_endpoint_id;
    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'endpoint.delete');
    RETURN jsonb_build_object('ok', true, 'endpoint_id', p_endpoint_id::TEXT, 'desired_config_version', v_ver);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_endpoint(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

-- ============ 租户端：数据点 ============

CREATE OR REPLACE FUNCTION api_tenant.create_iot_point(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_endpoint_id BIGINT,
    p_code TEXT,
    p_name TEXT,
    p_address TEXT,
    p_register_type TEXT,
    p_data_type TEXT,
    p_quantity INTEGER,
    p_unit TEXT,
    p_scale_factor NUMERIC,
    p_byte_order TEXT,
    p_sample_interval_ms INTEGER,
    p_is_enabled BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth     JSONB;
    v_ep       iot.device_endpoints%ROWTYPE;
    v_dev      iot.devices%ROWTYPE;
    v_id       BIGINT;
    v_quantity INTEGER;
    v_ver      INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_endpoint_id IS NULL OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_address IS NULL OR char_length(btrim(p_address)) NOT BETWEEN 1 AND 128
       OR p_data_type NOT IN ('bool', 'int16', 'uint16', 'int32', 'uint32', 'float32')
       OR p_byte_order NOT IN ('big_endian', 'little_endian', 'big_endian_byte_swap', 'little_endian_byte_swap')
       OR p_sample_interval_ms IS NOT NULL
          AND p_sample_interval_ms NOT BETWEEN 100 AND 3600000
       OR p_scale_factor IS NULL
       OR p_unit IS NOT NULL AND char_length(p_unit) > 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_ep FROM iot.device_endpoints
    WHERE tenant_id = p_tenant_id AND id = p_endpoint_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ENDPOINT_NOT_FOUND'); END IF;
    IF v_ep.protocol = 'modbus_tcp'
       AND (p_register_type IS NULL OR p_register_type NOT IN ('holding_register', 'input_register', 'coil', 'discrete_input'))
       OR v_ep.protocol = 's7' AND p_register_type IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_quantity := COALESCE(p_quantity, CASE
        WHEN v_ep.protocol = 's7' THEN 1
        WHEN p_data_type IN ('int32', 'uint32', 'float32') THEN 2
        ELSE 1 END);
    IF v_quantity NOT BETWEEN 1 AND 125 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM iot.data_points AS pt
        WHERE pt.tenant_id = p_tenant_id AND pt.endpoint_id = p_endpoint_id AND pt.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;
    SELECT * INTO v_dev FROM iot.devices WHERE tenant_id = p_tenant_id AND id = v_ep.device_id;

    INSERT INTO iot.data_points
        (tenant_id, device_id, endpoint_id, code, name, address, register_type,
         data_type, quantity, unit, scale_factor, byte_order, sample_interval_ms,
         is_enabled, created_by, updated_by)
    VALUES
        (p_tenant_id, v_ep.device_id, p_endpoint_id, p_code, btrim(p_name), btrim(p_address),
         p_register_type, p_data_type, v_quantity, NULLIF(btrim(COALESCE(p_unit, '')), ''),
         p_scale_factor, p_byte_order, p_sample_interval_ms, COALESCE(p_is_enabled, TRUE),
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'point.create');
    RETURN jsonb_build_object(
        'ok', true, 'point_id', v_id::TEXT, 'endpoint_id', p_endpoint_id::TEXT,
        'version', 1, 'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.create_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_point(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_point_id BIGINT,
    p_name TEXT,
    p_address TEXT,
    p_register_type TEXT,
    p_data_type TEXT,
    p_quantity INTEGER,
    p_unit TEXT,
    p_scale_factor NUMERIC,
    p_byte_order TEXT,
    p_sample_interval_ms INTEGER,
    p_is_enabled BOOLEAN,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth     JSONB;
    v_point    iot.data_points%ROWTYPE;
    v_ep       iot.device_endpoints%ROWTYPE;
    v_dev      iot.devices%ROWTYPE;
    v_quantity INTEGER;
    v_ver      INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_point FROM iot.data_points
    WHERE tenant_id = p_tenant_id AND id = p_point_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'POINT_NOT_FOUND'); END IF;
    IF p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF v_point.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;
    IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_address IS NULL OR char_length(btrim(p_address)) NOT BETWEEN 1 AND 128
       OR p_data_type NOT IN ('bool', 'int16', 'uint16', 'int32', 'uint32', 'float32')
       OR p_byte_order NOT IN ('big_endian', 'little_endian', 'big_endian_byte_swap', 'little_endian_byte_swap')
       OR p_sample_interval_ms IS NOT NULL
          AND p_sample_interval_ms NOT BETWEEN 100 AND 3600000
       OR p_scale_factor IS NULL
       OR p_unit IS NOT NULL AND char_length(p_unit) > 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    SELECT * INTO v_ep FROM iot.device_endpoints
    WHERE tenant_id = p_tenant_id AND id = v_point.endpoint_id;
    IF v_ep.protocol = 'modbus_tcp'
       AND (p_register_type IS NULL OR p_register_type NOT IN ('holding_register', 'input_register', 'coil', 'discrete_input'))
       OR v_ep.protocol = 's7' AND p_register_type IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_quantity := COALESCE(p_quantity, CASE
        WHEN v_ep.protocol = 's7' THEN 1
        WHEN p_data_type IN ('int32', 'uint32', 'float32') THEN 2
        ELSE 1 END);
    IF v_quantity NOT BETWEEN 1 AND 125 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    SELECT * INTO v_dev FROM iot.devices WHERE tenant_id = p_tenant_id AND id = v_point.device_id;

    UPDATE iot.data_points
    SET name = btrim(p_name),
        address = btrim(p_address),
        register_type = p_register_type,
        data_type = p_data_type,
        quantity = v_quantity,
        unit = NULLIF(btrim(COALESCE(p_unit, '')), ''),
        scale_factor = p_scale_factor,
        byte_order = p_byte_order,
        sample_interval_ms = p_sample_interval_ms,
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_point_id;

    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'point.update');
    RETURN jsonb_build_object(
        'ok', true, 'point_id', p_point_id::TEXT, 'version', p_version + 1,
        'desired_config_version', v_ver
    );
END
$function$;
ALTER FUNCTION api_tenant.update_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, NUMERIC, TEXT, INTEGER, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_point(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_point_id BIGINT,
    p_version INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_point iot.data_points%ROWTYPE;
    v_dev   iot.devices%ROWTYPE;
    v_ver   INTEGER;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_point_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_point FROM iot.data_points
    WHERE tenant_id = p_tenant_id AND id = p_point_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'POINT_NOT_FOUND'); END IF;
    IF v_point.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;
    SELECT * INTO v_dev FROM iot.devices WHERE tenant_id = p_tenant_id AND id = v_point.device_id;

    DELETE FROM iot.data_points WHERE tenant_id = p_tenant_id AND id = p_point_id;
    v_ver := iot.publish_gateway_config(
        p_tenant_id, v_dev.gateway_id, (v_auth->>'user_id')::BIGINT, 'point.delete');
    RETURN jsonb_build_object('ok', true, 'point_id', p_point_id::TEXT, 'desired_config_version', v_ver);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

-- ============ 租户端：最新值 ============

CREATE OR REPLACE FUNCTION api_tenant.list_iot_values(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_tenant_id BIGINT,
    p_limit INTEGER DEFAULT 100,
    p_offset INTEGER DEFAULT 0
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
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 500 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT count(*) INTO v_total FROM iot.data_points AS p WHERE p.tenant_id = p_tenant_id;

    SELECT COALESCE(jsonb_agg(x.item ORDER BY x.device_id, x.endpoint_id NULLS LAST, x.point_id), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT p.device_id, p.endpoint_id, p.id AS point_id,
               jsonb_build_object(
                   'point_id', p.id::TEXT,
                   'point_code', p.code,
                   'point_name', p.name,
                   'point_kind', p.point_kind,
                   'rule_type', p.rule_type,
                   'expression', p.expression,
                   'window_source', p.window_source,
                   'aggregate_func', p.aggregate_func,
                   'window_seconds', p.window_seconds,
                   'unit', p.unit,
                   'address', p.address,
                   'data_type', p.data_type,
                   'byte_order', p.byte_order,
                   'scale_factor', p.scale_factor::TEXT,
                   'is_enabled', p.is_enabled,
                   'endpoint_id', e.id::TEXT,
                   'endpoint_code', e.code,
                   'protocol', e.protocol,
                   'endpoint_status', e.runtime_status,
                   'endpoint_last_status_at', iot.json_ts(e.last_status_at),
                   'device_id', d.id::TEXT,
                   'device_code', d.code,
                   'device_name', d.name,
                   'gateway_code', gw.code,
                   'has_value', l.point_id IS NOT NULL,
                   'value', l.value,
                   'quality', l.quality,
                   'collected_at', iot.json_ts(l.collected_at),
                   'received_at', iot.json_ts(l.received_at)
               ) AS item
        FROM iot.data_points AS p
        JOIN iot.devices AS d ON d.tenant_id = p.tenant_id AND d.id = p.device_id
        LEFT JOIN iot.device_endpoints AS e ON e.tenant_id = p.tenant_id AND e.id = p.endpoint_id
        JOIN iot.gateways AS gw ON gw.tenant_id = d.tenant_id AND gw.id = d.gateway_id
        LEFT JOIN iot.point_latest AS l ON l.tenant_id = p.tenant_id AND l.point_id = p.id
        WHERE p.tenant_id = p_tenant_id
        ORDER BY p.device_id, p.endpoint_id NULLS LAST, p.id
        LIMIT p_limit OFFSET p_offset
    ) AS x;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_tenant.list_iot_values(BYTEA, UUID, BIGINT, INTEGER, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_values(BYTEA, UUID, BIGINT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_values(BYTEA, UUID, BIGINT, INTEGER, INTEGER) TO tenant_api;

-- ============ Agent 专用接口（网关 Token 鉴权） ============

CREATE OR REPLACE FUNCTION api_tenant.agent_register_gateway(
    p_enrollment_hash BYTEA,
    p_token_hash BYTEA,
    p_request_id UUID,
    p_agent_version TEXT DEFAULT NULL,
    p_node_red_version TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res  JSONB;
    v_gw   iot.gateways%ROWTYPE;
BEGIN
    IF p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_res := iot.resolve_gateway_by_enrollment(p_enrollment_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    PERFORM set_config('app.tenant_id', v_res->>'tenant_id', true);
    IF NOT billing.require_feature((v_res->>'tenant_id')::BIGINT, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    UPDATE iot.gateways
    SET token_hash = p_token_hash,
        token_issued_at = clock_timestamp(),
        enrollment_code_hash = NULL,
        enrollment_expires_at = NULL,
        agent_version = COALESCE(p_agent_version, agent_version),
        node_red_version = COALESCE(p_node_red_version, node_red_version),
        last_seen_at = clock_timestamp(),
        version = version + 1
    WHERE tenant_id = (v_res->>'tenant_id')::BIGINT
      AND id = (v_res->>'gateway_id')::BIGINT
      AND enrollment_code_hash = p_enrollment_hash
      AND is_enabled
      AND enrollment_expires_at > clock_timestamp()
    RETURNING * INTO v_gw;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ENROLLMENT_EXPIRED');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'gateway_id', v_gw.id::TEXT,
        'gateway_code', v_gw.code,
        'desired_config_version', v_gw.desired_config_version
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_register_gateway(BYTEA, BYTEA, UUID, TEXT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_register_gateway(BYTEA, BYTEA, UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_register_gateway(BYTEA, BYTEA, UUID, TEXT, TEXT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.agent_heartbeat(
    p_token_hash BYTEA,
    p_request_id UUID,
    p_agent_version TEXT DEFAULT NULL,
    p_node_red_version TEXT DEFAULT NULL,
    p_node_red_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res JSONB;
    v_gw  iot.gateways%ROWTYPE;
BEGIN
    v_res := iot.resolve_gateway_by_token(p_token_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    PERFORM set_config('app.tenant_id', v_res->>'tenant_id', true);
    IF NOT billing.require_feature((v_res->>'tenant_id')::BIGINT, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    UPDATE iot.gateways
    SET last_seen_at = clock_timestamp(),
        agent_version = COALESCE(p_agent_version, agent_version),
        node_red_version = COALESCE(p_node_red_version, node_red_version),
        node_red_status = COALESCE(p_node_red_status, node_red_status)
    WHERE tenant_id = (v_res->>'tenant_id')::BIGINT
      AND id = (v_res->>'gateway_id')::BIGINT
    RETURNING * INTO v_gw;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'gateway_id', v_gw.id::TEXT,
        'gateway_code', v_gw.code,
        'is_enabled', v_gw.is_enabled,
        'desired_config_version', v_gw.desired_config_version,
        'applied_config_version', v_gw.applied_config_version
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_heartbeat(BYTEA, UUID, TEXT, TEXT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_heartbeat(BYTEA, UUID, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_heartbeat(BYTEA, UUID, TEXT, TEXT, TEXT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.agent_get_config(
    p_token_hash BYTEA,
    p_request_id UUID,
    p_known_version INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res JSONB;
    v_gw  iot.gateways%ROWTYPE;
    v_rev iot.gateway_config_revisions%ROWTYPE;
BEGIN
    IF p_known_version IS NULL OR p_known_version < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_res := iot.resolve_gateway_by_token(p_token_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    PERFORM set_config('app.tenant_id', v_res->>'tenant_id', true);
    IF NOT billing.require_feature((v_res->>'tenant_id')::BIGINT, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = (v_res->>'tenant_id')::BIGINT
      AND id = (v_res->>'gateway_id')::BIGINT;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN'); END IF;

    IF v_gw.desired_config_version <= p_known_version THEN
        RETURN jsonb_build_object(
            'ok', true,
            'up_to_date', true,
            'gateway', jsonb_build_object(
                'id', v_gw.id::TEXT, 'code', v_gw.code,
                'name', v_gw.name, 'is_enabled', v_gw.is_enabled),
            'desired_config_version', v_gw.desired_config_version
        );
    END IF;

    SELECT * INTO v_rev FROM iot.gateway_config_revisions
    WHERE tenant_id = (v_res->>'tenant_id')::BIGINT
      AND gateway_id = (v_res->>'gateway_id')::BIGINT
      AND version = v_gw.desired_config_version;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'up_to_date', false,
        'gateway', jsonb_build_object(
            'id', v_gw.id::TEXT, 'code', v_gw.code,
            'name', v_gw.name, 'is_enabled', v_gw.is_enabled),
        'desired_config_version', v_gw.desired_config_version,
        'config_version', v_rev.version,
        'config', v_rev.config
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_get_config(BYTEA, UUID, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_get_config(BYTEA, UUID, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_get_config(BYTEA, UUID, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.agent_ack_config(
    p_token_hash BYTEA,
    p_request_id UUID,
    p_config_version INTEGER,
    p_status TEXT,
    p_error TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res     JSONB;
    v_gw      iot.gateways%ROWTYPE;
    v_applied INTEGER;
BEGIN
    IF p_config_version IS NULL OR p_config_version < 1
       OR p_status NOT IN ('applied', 'failed') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_res := iot.resolve_gateway_by_token(p_token_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    PERFORM set_config('app.tenant_id', v_res->>'tenant_id', true);
    IF NOT billing.require_feature((v_res->>'tenant_id')::BIGINT, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    SELECT * INTO v_gw FROM iot.gateways
    WHERE tenant_id = (v_res->>'tenant_id')::BIGINT
      AND id = (v_res->>'gateway_id')::BIGINT
    FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'INVALID_TOKEN'); END IF;

    IF p_status = 'applied' THEN
        v_applied := GREATEST(v_gw.applied_config_version, LEAST(p_config_version, v_gw.desired_config_version));
        IF v_applied >= v_gw.desired_config_version THEN
            UPDATE iot.gateways
            SET applied_config_version = v_applied,
                last_sync_status = 'applied',
                last_sync_error = NULL,
                last_sync_at = clock_timestamp()
            WHERE tenant_id = v_gw.tenant_id AND id = v_gw.id
            RETURNING * INTO v_gw;
        ELSE
            UPDATE iot.gateways
            SET applied_config_version = v_applied,
                last_sync_status = 'pending',
                last_sync_error = NULL,
                last_sync_at = clock_timestamp()
            WHERE tenant_id = v_gw.tenant_id AND id = v_gw.id
            RETURNING * INTO v_gw;
        END IF;
    ELSE
        UPDATE iot.gateways
        SET last_sync_status = 'failed',
            last_sync_error = COALESCE(NULLIF(btrim(COALESCE(p_error, '')), ''), 'AGENT_APPLY_FAILED'),
            last_sync_at = clock_timestamp()
        WHERE tenant_id = v_gw.tenant_id AND id = v_gw.id
        RETURNING * INTO v_gw;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'desired_config_version', v_gw.desired_config_version,
        'applied_config_version', v_gw.applied_config_version,
        'last_sync_status', v_gw.last_sync_status
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_ack_config(BYTEA, UUID, INTEGER, TEXT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_ack_config(BYTEA, UUID, INTEGER, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_ack_config(BYTEA, UUID, INTEGER, TEXT, TEXT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.agent_telemetry(
    p_token_hash BYTEA,
    p_request_id UUID,
    p_batch_id TEXT,
    p_items JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res      JSONB;
    v_tenant   BIGINT;
    v_gateway  BIGINT;
    v_batch_id BIGINT;
    v_item     JSONB;
    v_point    RECORD;
    v_value    JSONB;
    v_quality  TEXT;
    v_collected TIMESTAMPTZ;
    v_accepted INTEGER := 0;
    v_skipped  INTEGER := 0;
    v_dev      TEXT;
    v_ep       TEXT;
    v_pt       TEXT;
    v_processing BOOLEAN := FALSE;
    v_alerting BOOLEAN := FALSE;
    v_device_ids BIGINT[] := ARRAY[]::BIGINT[];
    v_point_ids BIGINT[] := ARRAY[]::BIGINT[];
    v_device_id BIGINT;
    v_pid BIGINT;
    v_changed JSONB;
    v_changed_id TEXT;
    v_latest RECORD;
BEGIN
    IF p_batch_id IS NULL OR char_length(btrim(p_batch_id)) NOT BETWEEN 1 AND 100
       OR p_items IS NULL OR jsonb_typeof(p_items) <> 'array'
       OR jsonb_array_length(p_items) > 500 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_res := iot.resolve_gateway_by_token(p_token_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    v_tenant := (v_res->>'tenant_id')::BIGINT;
    v_gateway := (v_res->>'gateway_id')::BIGINT;
    PERFORM set_config('app.tenant_id', v_tenant::TEXT, true);
    IF NOT billing.require_feature(v_tenant, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    INSERT INTO iot.telemetry_batches (tenant_id, gateway_id, batch_id, item_count)
    VALUES (v_tenant, v_gateway, btrim(p_batch_id), jsonb_array_length(p_items))
    ON CONFLICT (tenant_id, gateway_id, batch_id) DO NOTHING
    RETURNING id INTO v_batch_id;
    IF v_batch_id IS NULL THEN
        RETURN jsonb_build_object(
            'ok', true, 'batch_id', btrim(p_batch_id),
            'duplicate', true, 'accepted', 0, 'skipped', 0);
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        IF v_item IS NULL OR jsonb_typeof(v_item) <> 'object' THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        v_dev := v_item->>'device_code';
        v_ep := v_item->>'endpoint_code';
        v_pt := v_item->>'point_code';
        IF v_dev IS NULL OR v_ep IS NULL OR v_pt IS NULL
           OR NOT (v_item ? 'value')
           OR jsonb_typeof(v_item->'value') = 'null' THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        v_quality := COALESCE(NULLIF(v_item->>'quality', ''), 'good');
        IF v_quality NOT IN ('good', 'bad', 'stale', 'timeout') THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        v_collected := clock_timestamp();
        IF v_item ? 'collected_at' AND NULLIF(v_item->>'collected_at', '') IS NOT NULL THEN
            BEGIN
                v_collected := (v_item->>'collected_at')::TIMESTAMPTZ;
            EXCEPTION WHEN OTHERS THEN
                v_collected := clock_timestamp();
            END;
        END IF;

        SELECT p.id, p.device_id, p.endpoint_id
        INTO v_point
        FROM iot.data_points AS p
        JOIN iot.device_endpoints AS e
          ON e.tenant_id = p.tenant_id AND e.id = p.endpoint_id
        JOIN iot.devices AS d
          ON d.tenant_id = e.tenant_id AND d.id = e.device_id
        WHERE p.tenant_id = v_tenant
          AND d.gateway_id = v_gateway
          AND d.code = v_dev
          AND e.code = v_ep
          AND p.code = v_pt
          AND d.is_enabled AND e.is_enabled AND p.is_enabled
        LIMIT 1;
        IF NOT FOUND THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;

        v_value := v_item->'value';
        INSERT INTO iot.point_latest
            (tenant_id, point_id, device_id, endpoint_id, value, quality, collected_at, received_at)
        VALUES
            (v_tenant, v_point.id, v_point.device_id, v_point.endpoint_id,
             v_value, v_quality, v_collected, clock_timestamp())
        ON CONFLICT (tenant_id, point_id) DO UPDATE
        SET value = EXCLUDED.value,
            quality = EXCLUDED.quality,
            collected_at = EXCLUDED.collected_at,
            received_at = EXCLUDED.received_at,
            updated_at = clock_timestamp()
        WHERE EXCLUDED.collected_at >= iot.point_latest.collected_at;
        INSERT INTO iot.point_history
            (tenant_id, point_id, value, quality, collected_at, received_at)
        VALUES
            (v_tenant, v_point.id, v_value, v_quality, v_collected, clock_timestamp());
        v_device_ids := array_append(v_device_ids, v_point.device_id);
        v_point_ids := array_append(v_point_ids, v_point.id);
        v_accepted := v_accepted + 1;
    END LOOP;

    v_processing := billing.resolve_feature(v_tenant, 'iot', 'iot_processing');
    v_alerting := billing.resolve_feature(v_tenant, 'iot', 'iot_alerting');

    IF v_processing THEN
        FOR v_device_id IN
            SELECT DISTINCT x FROM unnest(v_device_ids) AS x
        LOOP
            v_changed := iot.refresh_virtual_points(v_tenant, v_device_id);
            IF v_alerting THEN
                FOR v_changed_id IN
                    SELECT jsonb_array_elements_text(v_changed)
                LOOP
                    v_pid := v_changed_id::BIGINT;
                    SELECT value, quality INTO v_latest
                    FROM iot.point_latest
                    WHERE tenant_id = v_tenant AND point_id = v_pid;
                    IF FOUND THEN
                        PERFORM iot.evaluate_point_alerts(
                            v_tenant, v_pid, v_latest.value, v_latest.quality, clock_timestamp());
                    END IF;
                END LOOP;
            END IF;
        END LOOP;
    END IF;

    IF v_alerting THEN
        FOR v_pid IN
            SELECT DISTINCT x FROM unnest(v_point_ids) AS x
        LOOP
            SELECT value, quality INTO v_latest
            FROM iot.point_latest
            WHERE tenant_id = v_tenant AND point_id = v_pid;
            IF FOUND THEN
                PERFORM iot.evaluate_point_alerts(
                    v_tenant, v_pid, v_latest.value, v_latest.quality, clock_timestamp());
            END IF;
        END LOOP;
    END IF;

    UPDATE iot.telemetry_batches
    SET accepted_count = v_accepted
    WHERE id = v_batch_id;

    RETURN jsonb_build_object(
        'ok', true, 'batch_id', btrim(p_batch_id),
        'duplicate', false, 'accepted', v_accepted, 'skipped', v_skipped
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_telemetry(BYTEA, UUID, TEXT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_telemetry(BYTEA, UUID, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_telemetry(BYTEA, UUID, TEXT, JSONB) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.agent_endpoint_status(
    p_token_hash BYTEA,
    p_request_id UUID,
    p_statuses JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_res       JSONB;
    v_tenant    BIGINT;
    v_gateway   BIGINT;
    v_item      JSONB;
    v_dev       TEXT;
    v_ep        TEXT;
    v_status    TEXT;
    v_error     TEXT;
    v_latency   INTEGER;
    v_count     INTEGER;
    v_updated   INTEGER := 0;
    v_skipped   INTEGER := 0;
    v_endpoint_id BIGINT;
BEGIN
    IF p_statuses IS NULL OR jsonb_typeof(p_statuses) <> 'array'
       OR jsonb_array_length(p_statuses) > 500 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_res := iot.resolve_gateway_by_token(p_token_hash);
    IF NOT (v_res->>'ok')::BOOLEAN THEN RETURN v_res; END IF;
    v_tenant := (v_res->>'tenant_id')::BIGINT;
    v_gateway := (v_res->>'gateway_id')::BIGINT;
    PERFORM set_config('app.tenant_id', v_tenant::TEXT, true);
    IF NOT billing.require_feature(v_tenant, 'iot', 'iot_management') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_statuses) LOOP
        IF v_item IS NULL OR jsonb_typeof(v_item) <> 'object' THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        v_dev := v_item->>'device_code';
        v_ep := v_item->>'endpoint_code';
        v_status := v_item->>'status';
        IF v_dev IS NULL OR v_ep IS NULL
           OR v_status NOT IN ('unknown', 'online', 'offline') THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        v_latency := NULL;
        IF v_item ? 'latency_ms' AND v_item->>'latency_ms' IS NOT NULL THEN
            BEGIN
                v_latency := (v_item->>'latency_ms')::INTEGER;
                IF v_latency < 0 THEN v_latency := NULL; END IF;
            EXCEPTION WHEN OTHERS THEN
                v_latency := NULL;
            END;
        END IF;
        v_error := NULLIF(btrim(COALESCE(v_item->>'error', '')), '');
        IF v_error IS NOT NULL THEN
            v_error := left(v_error, 500);
        END IF;

        UPDATE iot.device_endpoints AS e
        SET runtime_status = v_status,
            last_status_at = clock_timestamp(),
            last_status_error = CASE WHEN v_status = 'offline' THEN v_error ELSE NULL END,
            last_status_latency_ms = CASE WHEN v_status = 'online' THEN v_latency ELSE NULL END
        FROM iot.devices AS d
        WHERE e.tenant_id = v_tenant
          AND d.tenant_id = e.tenant_id
          AND d.id = e.device_id
          AND d.gateway_id = v_gateway
          AND d.code = v_dev
          AND e.code = v_ep
        RETURNING e.id INTO v_endpoint_id;
        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_updated := v_updated + v_count;
        IF v_count = 0 THEN
            v_skipped := v_skipped + 1;
        ELSE
            PERFORM iot.evaluate_endpoint_alerts(
                v_tenant, v_endpoint_id, v_status, clock_timestamp());
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'ok', true, 'updated', v_updated, 'skipped', v_skipped
    );
END
$function$;
ALTER FUNCTION api_tenant.agent_endpoint_status(BYTEA, UUID, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.agent_endpoint_status(BYTEA, UUID, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.agent_endpoint_status(BYTEA, UUID, JSONB) TO tenant_api;

-- ============ 平台端：IoT 监管 ============

CREATE OR REPLACE FUNCTION api_platform.list_iot_gateways(
    p_access_token_hash BYTEA,
    p_request_id UUID,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0,
    p_keyword TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_items   JSONB;
    v_total   BIGINT;
    v_summary JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:iot:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 200 OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM iot.gateways AS g
    JOIN tenant.tenants AS t ON t.id = g.tenant_id
    WHERE p_keyword IS NULL OR btrim(p_keyword) = ''
       OR g.code ILIKE '%' || btrim(p_keyword) || '%'
       OR g.name ILIKE '%' || btrim(p_keyword) || '%'
       OR t.code ILIKE '%' || btrim(p_keyword) || '%'
       OR t.name ILIKE '%' || btrim(p_keyword) || '%';

    SELECT COALESCE(jsonb_agg(x.item ORDER BY x.gateway_id), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT g.id AS gateway_id,
               iot.gateway_json(g) || jsonb_build_object(
                   'tenant_id', g.tenant_id::TEXT,
                   'tenant_code', t.code,
                   'tenant_name', t.name,
                   'device_count', (
                       SELECT count(*) FROM iot.devices AS d
                       WHERE d.tenant_id = g.tenant_id AND d.gateway_id = g.id
                   ),
                   'endpoint_count', (
                       SELECT count(*) FROM iot.device_endpoints AS e
                       JOIN iot.devices AS d2
                         ON d2.tenant_id = e.tenant_id AND d2.id = e.device_id
                       WHERE d2.tenant_id = g.tenant_id AND d2.gateway_id = g.id
                   ),
                   'point_count', (
                       SELECT count(*) FROM iot.data_points AS p
                       JOIN iot.device_endpoints AS e2
                         ON e2.tenant_id = p.tenant_id AND e2.id = p.endpoint_id
                       JOIN iot.devices AS d3
                         ON d3.tenant_id = e2.tenant_id AND d3.id = e2.device_id
                       WHERE d3.tenant_id = g.tenant_id AND d3.gateway_id = g.id
                   )
               ) AS item
        FROM iot.gateways AS g
        JOIN tenant.tenants AS t ON t.id = g.tenant_id
        WHERE p_keyword IS NULL OR btrim(p_keyword) = ''
           OR g.code ILIKE '%' || btrim(p_keyword) || '%'
           OR g.name ILIKE '%' || btrim(p_keyword) || '%'
           OR t.code ILIKE '%' || btrim(p_keyword) || '%'
           OR t.name ILIKE '%' || btrim(p_keyword) || '%'
        ORDER BY g.id
        LIMIT p_limit OFFSET p_offset
    ) AS x;

    SELECT jsonb_build_object(
        'gateways', (SELECT count(*) FROM iot.gateways),
        'registered', (SELECT count(*) FROM iot.gateways WHERE token_hash IS NOT NULL),
        'online', (
            SELECT count(*) FROM iot.gateways AS g
            WHERE g.is_enabled AND g.last_seen_at IS NOT NULL
              AND g.last_seen_at >= clock_timestamp() - interval '90 seconds'
        ),
        'devices', (SELECT count(*) FROM iot.devices),
        'endpoints', (SELECT count(*) FROM iot.device_endpoints),
        'points', (SELECT count(*) FROM iot.data_points)
    ) INTO v_summary;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset, 'summary', v_summary
    );
END
$function$;
ALTER FUNCTION api_platform.list_iot_gateways(BYTEA, UUID, INTEGER, INTEGER, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_iot_gateways(BYTEA, UUID, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_iot_gateways(BYTEA, UUID, INTEGER, INTEGER, TEXT) TO platform_api;
