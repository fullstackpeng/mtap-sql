-- R__030：租户端对外函数与 db_owner 拥有的成员自举函数。
-- 自举函数配合 V005 的 db_owner SELECT 策略，解决 FORCE RLS 下的身份解析。

CREATE OR REPLACE FUNCTION tenant.list_verified_tenants(p_access_token_hash BYTEA)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_result JSONB;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'tenant', NULL);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN '[]'::JSONB;
    END IF;

    SELECT COALESCE(jsonb_agg(
               jsonb_build_object(
                   'id', t.id::TEXT,
                   'code', t.code,
                   'name', t.name,
                   'status', t.status
               ) ORDER BY t.id
           ), '[]'::JSONB)
    INTO v_result
    FROM tenant.tenants AS t
    JOIN tenant.members AS m ON m.tenant_id = t.id
    WHERE m.user_id = (v_auth->>'user_id')::BIGINT
      AND m.status = 'active'
      AND t.status IN ('pending', 'active');

    RETURN v_result;
END
$function$;
ALTER FUNCTION tenant.list_verified_tenants(BYTEA) OWNER TO db_owner;
REVOKE ALL ON FUNCTION tenant.list_verified_tenants(BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.list_verified_tenants(BYTEA)
    TO db_owner, tenant_executor;


CREATE OR REPLACE FUNCTION tenant.resolve_membership(
    p_access_token_hash BYTEA,
    p_tenant_id         BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    r      RECORD;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'tenant', NULL);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN jsonb_build_object('ok', false, 'error', v_auth->>'error');
    END IF;

    SELECT m.id AS member_id, m.user_id, m.status AS member_status,
           t.id AS tenant_id, t.status AS tenant_status
    INTO r
    FROM tenant.members AS m
    JOIN tenant.tenants AS t ON t.id = m.tenant_id
    WHERE m.tenant_id = p_tenant_id
      AND m.user_id = (v_auth->>'user_id')::BIGINT;

    IF NOT FOUND OR r.member_status <> 'active' OR r.tenant_status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_ACTIVE_MEMBER');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', r.tenant_id::TEXT,
        'member_id', r.member_id::TEXT,
        'user_id', r.user_id::TEXT
    );
END
$function$;
ALTER FUNCTION tenant.resolve_membership(BYTEA, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION tenant.resolve_membership(BYTEA, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.resolve_membership(BYTEA, BIGINT)
    TO db_owner, tenant_executor;


CREATE OR REPLACE FUNCTION api_tenant.list_my_tenants(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_tenants JSONB;
BEGIN
    v_tenants := tenant.list_verified_tenants(p_access_token_hash);
    RETURN jsonb_build_object('ok', true, 'tenants', v_tenants);
END
$function$;
ALTER FUNCTION api_tenant.list_my_tenants(BYTEA, UUID) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_my_tenants(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_my_tenants(BYTEA, UUID) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.get_my_membership(
    p_access_token_hash BYTEA,
    p_tenant_id         BIGINT,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership     JSONB;
    v_department_count BIGINT;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    -- 仅在此处设置事务局部上下文；GUC 不是身份凭证，只作为 RLS 行过滤条件。
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT count(*) INTO v_department_count
    FROM tenant.departments
    WHERE tenant_id = p_tenant_id;

    RETURN v_membership || jsonb_build_object('department_count', v_department_count);
END
$function$;
ALTER FUNCTION api_tenant.get_my_membership(BYTEA, BIGINT, UUID) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_my_membership(BYTEA, BIGINT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_my_membership(BYTEA, BIGINT, UUID) TO tenant_api;
