-- R__070：租户 RBAC 初始化、所有者角色同步与权限校验。
-- 本阶段只校验权限码；feature_id 绑定与权益门槛在 core 功能上线后补齐。

CREATE OR REPLACE FUNCTION tenant.initialize_roles(p_tenant_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    INSERT INTO tenant.roles (tenant_id, code, name, description, is_builtin, is_enabled)
    VALUES
        (p_tenant_id, 'tenant_owner', '租户所有者', '租户治理、所有权与授权管理', TRUE, TRUE),
        (p_tenant_id, 'tenant_admin', '租户管理员', '组织、成员与普通授权管理', TRUE, TRUE),
        (p_tenant_id, 'tenant_member', '租户成员', '成员本人最小工作台', TRUE, TRUE),
        (p_tenant_id, 'tenant_auditor', '租户审计员', '授权范围内的审计查询', TRUE, TRUE)
    ON CONFLICT (tenant_id, code) DO NOTHING;

    INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
    SELECT p_tenant_id, r.id, p.id,
           CASE WHEN p.code = 'tenant:member:list' THEN 'all' ELSE 'none' END
    FROM tenant.roles AS r
    CROSS JOIN tenant.permissions AS p
    WHERE r.tenant_id = p_tenant_id
      AND r.deleted_at IS NULL
      AND r.code IN ('tenant_owner', 'tenant_admin')
      AND p.code IN (
          'tenant:subscription:list', 'tenant:subscription:usage',
          'tenant:member:list', 'tenant:member:update',
          'tenant:member:suspend', 'tenant:member:resume', 'tenant:member:remove',
          'tenant:invitation:list', 'tenant:invitation:create', 'tenant:invitation:revoke',
          'tenant:invitation:onboard',
          'tenant:announcement:list', 'tenant:announcement:create',
          'tenant:announcement:publish', 'tenant:announcement:withdraw',
          'tenant:announcement:export', 'tenant:announcement:send_email',
          'tenant:department:list',
          'tenant:department:create', 'tenant:department:update',
          'tenant:department:move', 'tenant:department:delete',
          'tenant:department:restore',
          'tenant:position:list', 'tenant:position:create',
          'tenant:position:update', 'tenant:position:delete',
          'tenant:position:assign',
          'tenant:permission:list',
          'tenant:role:list', 'tenant:role:create', 'tenant:role:update',
          'tenant:role:delete', 'tenant:role:restore',
          'tenant:role:assign', 'tenant:role:revoke',
          'tenant:role:grant_permission', 'tenant:role:revoke_permission',
          'tenant:audit:list',
          'tenant:iot:view', 'tenant:iot:manage',
          'tenant:iot:processing:view', 'tenant:iot:processing:manage',
          'tenant:iot:alerting:view', 'tenant:iot:alerting:manage'
      )
    ON CONFLICT DO NOTHING;

    -- 所有权交接仅授予所有者角色，不下放给管理员角色。
    INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
    SELECT p_tenant_id, r.id, p.id, 'none'
    FROM tenant.roles AS r
    CROSS JOIN tenant.permissions AS p
    WHERE r.tenant_id = p_tenant_id
      AND r.deleted_at IS NULL
      AND r.code = 'tenant_owner'
      AND p.code = 'tenant:ownership:transfer'
    ON CONFLICT DO NOTHING;

    INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
    SELECT p_tenant_id, r.id, p.id,
           CASE WHEN p.code = 'tenant:member:list' THEN 'all' ELSE 'none' END
    FROM tenant.roles AS r
    CROSS JOIN tenant.permissions AS p
    WHERE r.tenant_id = p_tenant_id
      AND r.deleted_at IS NULL
      AND r.code = 'tenant_auditor'
      AND p.code IN ('tenant:member:list', 'tenant:permission:list', 'tenant:role:list',
                     'tenant:audit:list')
    ON CONFLICT DO NOTHING;

    INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
    SELECT p_tenant_id, r.id, p.id, 'none'
    FROM tenant.roles AS r
    CROSS JOIN tenant.permissions AS p
    WHERE r.tenant_id = p_tenant_id
      AND r.deleted_at IS NULL
      AND p.code = 'tenant:overview:view'
    ON CONFLICT DO NOTHING;

    PERFORM iot.seed_default_tags(p_tenant_id, NULL);

    RETURN jsonb_build_object('ok', true, 'tenant_id', p_tenant_id::TEXT);
END
$function$;
ALTER FUNCTION tenant.initialize_roles(BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.initialize_roles(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.initialize_roles(BIGINT) TO db_owner, platform_executor, tenant_executor;


CREATE OR REPLACE FUNCTION tenant.sync_owner_role(p_tenant_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_owner_member_id BIGINT;
    v_owner_role_id   BIGINT;
    v_member_ok       BOOLEAN;
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    PERFORM tenant.initialize_roles(p_tenant_id);

    SELECT t.owner_member_id INTO v_owner_member_id
    FROM tenant.tenants AS t WHERE t.id = p_tenant_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;

    SELECT r.id INTO v_owner_role_id
    FROM tenant.roles AS r
    WHERE r.tenant_id = p_tenant_id AND r.code = 'tenant_owner'
      AND r.deleted_at IS NULL;

    DELETE FROM tenant.member_roles AS mr
    WHERE mr.tenant_id = p_tenant_id AND mr.role_id = v_owner_role_id;

    IF v_owner_member_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM tenant.members AS m
            WHERE m.tenant_id = p_tenant_id AND m.id = v_owner_member_id
              AND m.status = 'active'
        ) INTO v_member_ok;
        IF v_member_ok THEN
            INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
            VALUES (p_tenant_id, v_owner_member_id, v_owner_role_id)
            ON CONFLICT DO NOTHING;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'ok', true, 'tenant_id', p_tenant_id::TEXT,
        'owner_member_id', v_owner_member_id::TEXT
    );
END
$function$;
ALTER FUNCTION tenant.sync_owner_role(BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.sync_owner_role(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.sync_owner_role(BIGINT) TO db_owner, platform_executor, tenant_executor;


CREATE OR REPLACE FUNCTION tenant.require_permission(
    p_access_token_hash BYTEA,
    p_tenant_id         BIGINT,
    p_permission        TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership JSONB;
    v_session    JSONB;
    v_allowed    BOOLEAN;
    v_feature_id BIGINT;
    v_feature_code TEXT;
    v_product_code TEXT;
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_permission IS NULL OR p_permission = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    v_session := auth.verify_access_token(p_access_token_hash, 'tenant', NULL);
    IF NOT (v_session->>'ok')::BOOLEAN THEN
        RETURN v_session;
    END IF;

    -- GUC 只是 RLS 行过滤条件；成员身份已由 resolve_membership 验证。
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT EXISTS (
        SELECT 1
        FROM tenant.member_roles AS mr
        JOIN tenant.roles AS r
            ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
           AND r.is_enabled AND r.deleted_at IS NULL
        JOIN tenant.role_permissions AS rp
            ON rp.tenant_id = mr.tenant_id AND rp.role_id = r.id
        JOIN tenant.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.tenant_id = p_tenant_id
          AND mr.member_id = (v_membership->>'member_id')::BIGINT
          AND p.code = p_permission
    ) INTO v_allowed;

    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    -- 权限若绑定产品功能，必须先通过订阅权益门槛；所有者同样不能绕过。
    SELECT tp.feature_id, f.code, pr.code
    INTO v_feature_id, v_feature_code, v_product_code
    FROM tenant.permissions AS tp
    LEFT JOIN product.features AS f ON f.id = tp.feature_id
    LEFT JOIN product.products AS pr ON pr.id = f.product_id
    WHERE tp.code = p_permission;

    IF v_feature_id IS NOT NULL THEN
        IF v_feature_code IS NULL OR v_product_code IS NULL
           OR NOT billing.require_feature(p_tenant_id, v_product_code, v_feature_code) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_ENABLED');
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', p_tenant_id::TEXT,
        'member_id', v_membership->>'member_id',
        'user_id', v_membership->>'user_id',
        'session_id', v_session->>'session_id',
        'permission', p_permission
    );
END
$function$;
ALTER FUNCTION tenant.require_permission(BYTEA, BIGINT, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.require_permission(BYTEA, BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.require_permission(BYTEA, BIGINT, TEXT) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.member_in_scope(
    p_tenant_id       BIGINT,
    p_actor_member_id BIGINT,
    p_permission      TEXT,
    p_target_member_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_actor_department  BIGINT;
    v_target_department BIGINT;
    v_allowed           BOOLEAN;
BEGIN
    IF p_tenant_id IS NULL OR p_actor_member_id IS NULL
       OR p_target_member_id IS NULL OR p_permission IS NULL THEN
        RETURN FALSE;
    END IF;

    SELECT m.department_id INTO v_actor_department
    FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_actor_member_id;

    SELECT m.department_id INTO v_target_department
    FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_target_member_id;

    SELECT EXISTS (
        SELECT 1
        FROM tenant.member_roles AS mr
        JOIN tenant.roles AS r
            ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
           AND r.is_enabled AND r.deleted_at IS NULL
        JOIN tenant.role_permissions AS rp
            ON rp.tenant_id = mr.tenant_id AND rp.role_id = r.id
        JOIN tenant.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.tenant_id = p_tenant_id
          AND mr.member_id = p_actor_member_id
          AND p.code = p_permission
          AND (
              rp.data_scope = 'all'
              OR (rp.data_scope = 'self' AND p_target_member_id = p_actor_member_id)
              OR (rp.data_scope = 'department'
                  AND v_actor_department IS NOT NULL
                  AND v_target_department = v_actor_department)
              OR (rp.data_scope = 'department_tree'
                  AND v_actor_department IS NOT NULL
                  AND v_target_department IS NOT NULL
                  AND EXISTS (
                      WITH RECURSIVE tree AS (
                          SELECT d.id, 1 AS depth
                          FROM tenant.departments AS d
                          WHERE d.tenant_id = p_tenant_id
                            AND d.id = v_actor_department
                            AND d.deleted_at IS NULL
                          UNION ALL
                          SELECT d.id, t.depth + 1
                          FROM tenant.departments AS d
                          JOIN tree AS t ON d.parent_id = t.id
                          WHERE d.tenant_id = p_tenant_id
                            AND d.deleted_at IS NULL
                            AND t.depth < 20
                      )
                      SELECT 1 FROM tree WHERE tree.id = v_target_department
                  ))
              OR (rp.data_scope = 'custom_departments'
                  AND v_target_department IS NOT NULL
                  AND EXISTS (
                      SELECT 1
                      FROM tenant.role_permission_departments AS rpd
                      WHERE rpd.tenant_id = p_tenant_id
                        AND rpd.role_id = rp.role_id
                        AND rpd.permission_id = rp.permission_id
                        AND rpd.department_id = v_target_department
                  ))
          )
    ) INTO v_allowed;

    RETURN COALESCE(v_allowed, FALSE);
END
$function$;
ALTER FUNCTION tenant.member_in_scope(BIGINT, BIGINT, TEXT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.member_in_scope(BIGINT, BIGINT, TEXT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.member_in_scope(BIGINT, BIGINT, TEXT, BIGINT) TO tenant_executor;


CREATE OR REPLACE FUNCTION tenant.write_rbac_event(
    p_tenant_id       BIGINT,
    p_event_type      TEXT,
    p_actor_user_id   BIGINT,
    p_actor_member_id BIGINT,
    p_session_id      BIGINT,
    p_request_id      UUID,
    p_target_type     TEXT DEFAULT NULL,
    p_target_id       BIGINT DEFAULT NULL,
    p_before          JSONB DEFAULT NULL,
    p_after           JSONB DEFAULT NULL,
    p_reason          TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    INSERT INTO tenant.rbac_events
        (tenant_id, actor_user_id, actor_member_id, session_id, request_id,
         event_type, target_type, target_id, before_data, after_data, reason)
    VALUES
        (p_tenant_id, p_actor_user_id, p_actor_member_id, p_session_id, p_request_id,
         p_event_type, p_target_type, p_target_id, p_before, p_after, p_reason);
$function$;
ALTER FUNCTION tenant.write_rbac_event(BIGINT, TEXT, BIGINT, BIGINT, BIGINT, UUID, TEXT, BIGINT, JSONB, JSONB, TEXT)
    OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.write_rbac_event(BIGINT, TEXT, BIGINT, BIGINT, BIGINT, UUID, TEXT, BIGINT, JSONB, JSONB, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.write_rbac_event(BIGINT, TEXT, BIGINT, BIGINT, BIGINT, UUID, TEXT, BIGINT, JSONB, JSONB, TEXT)
    TO tenant_executor;
