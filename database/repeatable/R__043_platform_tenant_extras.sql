-- R__043：租户编码生成与所有者名称投影辅助函数。

CREATE OR REPLACE FUNCTION api_platform.suggest_tenant_code(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_code TEXT;
    v_i    INTEGER;
BEGIN
    v_auth := api_platform.require_tenant_permission(p_access_token_hash, p_request_id, 'platform:tenant:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    -- 固定格式：tn-yymmdd-8位随机小写十六进制，满足 tenants.code 约束且可读。
    FOR v_i IN 1..12 LOOP
        v_code := 'tn-' || to_char(clock_timestamp(), 'yymmdd') || '-' ||
                  substr(md5(clock_timestamp()::TEXT || random()::TEXT), 1, 8);
        IF NOT EXISTS (SELECT 1 FROM tenant.tenants AS t WHERE t.code = v_code) THEN
            RETURN jsonb_build_object('ok', true, 'code', v_code);
        END IF;
    END LOOP;

    RETURN jsonb_build_object('ok', false, 'error', 'CODE_GENERATION_FAILED');
END
$function$;
ALTER FUNCTION api_platform.suggest_tenant_code(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.suggest_tenant_code(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.suggest_tenant_code(BYTEA, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.tenant_owner_name(
    p_owner_member_id BIGINT,
    p_tenant_id       BIGINT
)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT COALESCE(NULLIF(btrim(m.display_name), ''), NULLIF(btrim(u.display_name), ''), '')
    FROM tenant.members AS m
    JOIN auth.users AS u ON u.id = m.user_id
    WHERE m.id = p_owner_member_id AND m.tenant_id = p_tenant_id
$function$;
ALTER FUNCTION api_platform.tenant_owner_name(BIGINT, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.tenant_owner_name(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.tenant_owner_name(BIGINT, BIGINT) TO platform_executor, platform_api;
