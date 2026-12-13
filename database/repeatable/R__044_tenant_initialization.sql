-- R__044：租户开户初始化与激活前置校验函数。
-- 开户事务：权限校验 → guard → 根部门 → 初始所有者邀请 → 事件。
-- 激活前置：有效所有者、根部门、初始化记录均满足才允许 pending → active。

CREATE OR REPLACE FUNCTION tenant.initialize_tenant(
    p_tenant_id         BIGINT,
    p_owner_user_id     BIGINT,
    p_issued_by_user_id BIGINT,
    p_invite_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_tenant  tenant.tenants%ROWTYPE;
    v_root_id BIGINT;
BEGIN
    IF p_tenant_id IS NULL OR p_owner_user_id IS NULL OR p_issued_by_user_id IS NULL
       OR p_invite_token_hash IS NULL OR octet_length(p_invite_token_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT t.* INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    INSERT INTO tenant.organization_guards (tenant_id) VALUES (p_tenant_id)
    ON CONFLICT (tenant_id) DO NOTHING;

    INSERT INTO tenant.departments (tenant_id, parent_id, code, name, created_by, updated_by)
    VALUES (p_tenant_id, NULL, 'root', '总部门', p_issued_by_user_id, p_issued_by_user_id)
    RETURNING id INTO v_root_id;

    INSERT INTO tenant.invitations
        (tenant_id, target_user_id, issued_by_user_id, token_hash, purpose)
    VALUES
        (p_tenant_id, p_owner_user_id, p_issued_by_user_id, p_invite_token_hash, 'initial_owner');

    -- 初始化租户内置角色与订阅权限；所有者角色在邀请接受后同步。
    PERFORM tenant.initialize_roles(p_tenant_id);

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        (p_issued_by_user_id, 'platform.tenant.initialize', 'success', 'platform', p_request_id,
         jsonb_build_object('tenant_id', p_tenant_id::TEXT, 'root_department_id', v_root_id::TEXT),
         clock_timestamp());

    RETURN jsonb_build_object('ok', true, 'tenant_id', p_tenant_id::TEXT, 'root_department_id', v_root_id::TEXT);
END
$function$;
-- 平台开户无租户上下文，由 db_owner（具备 bootstrap 策略）执行，不授予 tenant_executor 直接调用。
ALTER FUNCTION tenant.initialize_tenant(BIGINT, BIGINT, BIGINT, BYTEA, UUID) OWNER TO db_owner;
REVOKE ALL ON FUNCTION tenant.initialize_tenant(BIGINT, BIGINT, BIGINT, BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.initialize_tenant(BIGINT, BIGINT, BIGINT, BYTEA, UUID) TO platform_executor;


CREATE OR REPLACE FUNCTION api_platform.tenant_activation_check(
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
    v_auth       JSONB;
    v_tenant     tenant.tenants%ROWTYPE;
    v_owner_ok   BOOLEAN := false;
    v_root_ok    BOOLEAN := false;
    v_invite_ok  BOOLEAN := false;
    v_core_ok    BOOLEAN := false;
    v_ready      BOOLEAN;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:get');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT t.* INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM tenant.members AS m
        JOIN auth.users AS u ON u.id = m.user_id
        WHERE m.id = v_tenant.owner_member_id
          AND m.tenant_id = v_tenant.id
          AND m.status = 'active'
          AND u.status = 'active'
    ) INTO v_owner_ok;

    SELECT EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = v_tenant.id AND d.parent_id IS NULL
          AND d.code = 'root' AND d.is_enabled AND d.deleted_at IS NULL
    ) INTO v_root_ok;

    SELECT EXISTS (
        SELECT 1 FROM tenant.invitations AS i
        WHERE i.tenant_id = v_tenant.id AND i.purpose = 'initial_owner'
          AND i.status = 'accepted'
    ) INTO v_invite_ok;

    SELECT EXISTS (
        SELECT 1
        FROM billing.subscriptions AS s
        JOIN product.products AS p ON p.id = s.product_id AND p.code = 'core'
        JOIN billing.subscription_periods AS sp
            ON sp.tenant_id = s.tenant_id AND sp.subscription_id = s.id
           AND sp.status = 'valid'
           AND sp.starts_at <= clock_timestamp()
           AND clock_timestamp() < sp.ends_at
        WHERE s.tenant_id = v_tenant.id AND s.status = 'open'
    ) INTO v_core_ok;

    v_ready := v_owner_ok AND v_root_ok AND v_invite_ok AND v_core_ok;

    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', v_tenant.id::TEXT,
        'status', v_tenant.status,
        'ready', v_ready,
        'checks', jsonb_build_object(
            'owner', v_owner_ok,
            'root_department', v_root_ok,
            'initial_invitation', v_invite_ok,
            'core_subscription', v_core_ok
        ),
        'owner_name', api_platform.tenant_owner_name(v_tenant.owner_member_id, v_tenant.id)
    );
END
$function$;
ALTER FUNCTION api_platform.tenant_activation_check(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.tenant_activation_check(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.tenant_activation_check(BYTEA, UUID, BIGINT) TO platform_api;
