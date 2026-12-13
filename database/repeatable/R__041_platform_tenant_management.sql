-- R__041：平台端租户管理对外函数（详情、新建、更新、状态流转）。
-- 会话、平台成员、显式权限均在函数内校验；业务对象全限定，固定 search_path。

CREATE OR REPLACE FUNCTION api_platform.require_tenant_permission(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_permission        TEXT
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
BEGIN
    IF p_permission IS NULL OR p_permission = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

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
        WHERE mr.member_id = v_member_id AND p.code = p_permission
    ) INTO v_allowed;

    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    RETURN jsonb_build_object('ok', true, 'user_id', (v_auth->>'user_id')::TEXT, 'member_id', v_member_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.require_tenant_permission(BYTEA, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.require_tenant_permission(BYTEA, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.require_tenant_permission(BYTEA, UUID, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.get_tenant(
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
    v_auth   JSONB;
    v_tenant JSONB;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:get');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT jsonb_build_object(
        'id', t.id::TEXT,
        'code', t.code,
        'name', t.name,
        'description', t.description,
        'timezone', t.timezone,
        'locale', t.locale,
        'status', t.status,
        'owner_member_id', t.owner_member_id::TEXT,
        'owner_name', api_platform.tenant_owner_name(t.owner_member_id, t.id),
        'created_at', to_char(t.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'updated_at', to_char(t.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'version', t.version
    ) INTO v_tenant
    FROM tenant.tenants AS t
    WHERE t.id = p_tenant_id;

    IF v_tenant IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object('ok', true, 'tenant', v_tenant);
END
$function$;
ALTER FUNCTION api_platform.get_tenant(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_tenant(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_tenant(BYTEA, UUID, BIGINT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_tenant(
    p_access_token_hash  BYTEA,
    p_request_id         UUID,
    p_code               TEXT,
    p_name               TEXT,
    p_owner_user_id      BIGINT,
    p_invite_token_hash  BYTEA,
    p_core_plan_version_id BIGINT,
    p_description        TEXT DEFAULT NULL,
    p_timezone           TEXT DEFAULT 'UTC',
    p_locale             TEXT DEFAULT 'zh-CN'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth     JSONB;
    v_tenant   JSONB;
    v_init     JSONB;
    v_core     JSONB;
    v_id       BIGINT;
    v_now      TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9-]{2,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 150
       OR p_owner_user_id IS NULL OR p_owner_user_id <= 0
       OR p_invite_token_hash IS NULL OR octet_length(p_invite_token_hash) <> 32
       OR p_core_plan_version_id IS NULL OR p_core_plan_version_id <= 0
       OR p_timezone IS NULL OR char_length(btrim(p_timezone)) NOT BETWEEN 1 AND 64
       OR p_locale IS NULL OR char_length(btrim(p_locale)) NOT BETWEEN 2 AND 20 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM auth.users AS u WHERE u.id = p_owner_user_id AND u.status = 'active') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO tenant.tenants
        (code, name, description, timezone, locale, status, created_by, updated_by)
    VALUES
        (btrim(p_code), btrim(p_name), p_description, btrim(p_timezone), btrim(p_locale),
         'pending', (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    -- 同一事务内完成 guard、根部门、初始所有者邀请初始化。
    v_init := tenant.initialize_tenant(
        v_id, p_owner_user_id, (v_auth->>'user_id')::BIGINT, p_invite_token_hash, p_request_id
    );
    IF NOT (v_init->>'ok')::BOOLEAN THEN
        RAISE EXCEPTION 'tenant initialization failed: %', v_init->>'error';
    END IF;

    v_core := billing.create_initial_subscription(
        v_id, p_core_plan_version_id,
        (v_auth->>'user_id')::BIGINT, p_request_id
    );
    IF NOT (v_core->>'ok')::BOOLEAN THEN
        RAISE EXCEPTION 'core subscription initialization failed: %', v_core->>'error';
    END IF;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.tenant.create', 'success', 'platform',
         p_request_id, jsonb_build_object('tenant_id', v_id::TEXT, 'code', btrim(p_code),
                                         'owner_user_id', p_owner_user_id::TEXT,
                                         'core_plan_version_id', p_core_plan_version_id::TEXT,
                                         'subscription_id', v_core->>'subscription_id'), v_now);

    SELECT jsonb_build_object(
        'id', t.id::TEXT, 'code', t.code, 'name', t.name, 'description', t.description,
        'timezone', t.timezone, 'locale', t.locale, 'status', t.status,
        'owner_member_id', t.owner_member_id::TEXT,
        'owner_name', api_platform.tenant_owner_name(t.owner_member_id, t.id),
        'created_at', to_char(t.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'updated_at', to_char(t.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'version', t.version
    ) INTO v_tenant
    FROM tenant.tenants AS t WHERE t.id = v_id;

    RETURN jsonb_build_object('ok', true, 'tenant', v_tenant,
                              'core_subscription', jsonb_build_object(
                                  'subscription_id', v_core->>'subscription_id',
                                  'period_id', v_core->>'period_id'
                              ));
END
$function$;
ALTER FUNCTION api_platform.create_tenant(BYTEA, UUID, TEXT, TEXT, BIGINT, BYTEA, BIGINT, TEXT, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_tenant(BYTEA, UUID, TEXT, TEXT, BIGINT, BYTEA, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_tenant(BYTEA, UUID, TEXT, TEXT, BIGINT, BYTEA, BIGINT, TEXT, TEXT, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_tenant(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_description       TEXT,
    p_timezone          TEXT,
    p_locale            TEXT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_tenant  tenant.tenants%ROWTYPE;
    v_result  JSONB;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_tenant_id IS NULL OR p_tenant_id <= 0 OR p_version IS NULL OR p_version < 1
       OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9-]{2,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 150
       OR p_timezone IS NULL OR char_length(btrim(p_timezone)) NOT BETWEEN 1 AND 64
       OR p_locale IS NULL OR char_length(btrim(p_locale)) NOT BETWEEN 2 AND 20 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status = 'closed' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_tenant.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE tenant.tenants AS t
    SET code = btrim(p_code), name = btrim(p_name), description = p_description,
        timezone = btrim(p_timezone), locale = btrim(p_locale),
        version = t.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE t.id = p_tenant_id;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.tenant.update', 'success', 'platform',
         p_request_id, jsonb_build_object('tenant_id', p_tenant_id::TEXT), clock_timestamp());

    SELECT jsonb_build_object(
        'id', t.id::TEXT, 'code', t.code, 'name', t.name, 'description', t.description,
        'timezone', t.timezone, 'locale', t.locale, 'status', t.status,
        'owner_member_id', t.owner_member_id::TEXT,
        'owner_name', api_platform.tenant_owner_name(t.owner_member_id, t.id),
        'created_at', to_char(t.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'updated_at', to_char(t.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'version', t.version
    ) INTO v_result
    FROM tenant.tenants AS t WHERE t.id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'tenant', v_result);
END
$function$;
ALTER FUNCTION api_platform.update_tenant(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_tenant(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_tenant(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.change_tenant_status(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_action            TEXT,
    p_version           INTEGER DEFAULT NULL,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth        JSONB;
    v_permission  TEXT;
    v_target      TEXT;
    v_tenant      tenant.tenants%ROWTYPE;
    v_event       TEXT;
    v_now         TIMESTAMPTZ := clock_timestamp();
    v_result      JSONB;
BEGIN
    v_permission := CASE p_action
        WHEN 'activate' THEN 'platform:tenant:activate'
        WHEN 'resume' THEN 'platform:tenant:resume'
        WHEN 'suspend' THEN 'platform:tenant:suspend'
        WHEN 'close' THEN 'platform:tenant:close'
        ELSE NULL
    END;
    v_target := CASE p_action
        WHEN 'activate' THEN 'active'
        WHEN 'resume' THEN 'active'
        WHEN 'suspend' THEN 'suspended'
        WHEN 'close' THEN 'closed'
        ELSE NULL
    END;

    IF v_permission IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, v_permission);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR (p_action = 'close' AND (p_reason IS NULL OR char_length(btrim(p_reason)) < 2)) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    -- 高风险关闭要求近期完整认证（文档 04 保护操作约定）。
    IF p_action = 'close' THEN
        IF NOT EXISTS (
            SELECT 1 FROM auth.sessions AS s
            WHERE s.id = (auth.verify_access_token(p_access_token_hash, 'platform', p_request_id)->>'session_id')::BIGINT
              AND s.authenticated_at >= v_now - interval '5 minutes'
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
        END IF;
    END IF;

    SELECT * INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status = 'closed' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF p_version IS NOT NULL AND v_tenant.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    IF p_action IN ('activate', 'resume') THEN
        IF v_tenant.status NOT IN ('pending', 'suspended') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
        -- 激活/恢复必须满足文档 04 的完整性前置条件；校验与更新在同一行锁内完成。
        IF NOT (api_platform.tenant_activation_check(p_access_token_hash, p_request_id, p_tenant_id)->>'ready')::BOOLEAN THEN
            RETURN jsonb_build_object('ok', false, 'error', 'PRECONDITION_FAILED');
        END IF;
    ELSIF p_action = 'suspend' THEN
        IF v_tenant.status <> 'active' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
    ELSIF p_action = 'close' THEN
        IF v_tenant.status = 'closed' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
    END IF;

    UPDATE tenant.tenants AS t
    SET status = v_target,
        activated_at = CASE WHEN v_target = 'active' THEN v_now ELSE t.activated_at END,
        suspended_at = CASE WHEN v_target = 'suspended' THEN v_now
                            WHEN v_target = 'active' THEN NULL ELSE t.suspended_at END,
        closed_at = CASE WHEN v_target = 'closed' THEN v_now ELSE t.closed_at END,
        version = t.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE t.id = p_tenant_id;

    v_event := CASE p_action
        WHEN 'activate' THEN 'platform.tenant.activate'
        WHEN 'resume' THEN 'platform.tenant.resume'
        WHEN 'suspend' THEN 'platform.tenant.suspend'
        WHEN 'close' THEN 'platform.tenant.close'
    END;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, v_event, 'success', 'platform', p_request_id,
         jsonb_build_object('tenant_id', p_tenant_id::TEXT, 'reason', p_reason,
                            'from_status', v_tenant.status, 'to_status', v_target), v_now);

    SELECT jsonb_build_object(
        'id', t.id::TEXT, 'code', t.code, 'name', t.name, 'status', t.status,
        'owner_member_id', t.owner_member_id::TEXT,
        'owner_name', api_platform.tenant_owner_name(t.owner_member_id, t.id), 'version', t.version,
        'updated_at', to_char(t.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    ) INTO v_result
    FROM tenant.tenants AS t WHERE t.id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'tenant', v_result);
END
$function$;
ALTER FUNCTION api_platform.change_tenant_status(BYTEA, UUID, BIGINT, TEXT, INTEGER, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.change_tenant_status(BYTEA, UUID, BIGINT, TEXT, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.change_tenant_status(BYTEA, UUID, BIGINT, TEXT, INTEGER, TEXT) TO platform_api;
