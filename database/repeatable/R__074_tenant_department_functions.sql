-- R__074：租户部门只读接口，供数据范围选择和后续组织页面使用。

CREATE OR REPLACE FUNCTION api_tenant.list_departments(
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
        p_access_token_hash, p_tenant_id, 'tenant:department:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id::TEXT,
            'parent_id', d.parent_id::TEXT,
            'code', d.code,
            'name', d.name,
            'sort_order', d.sort_order,
            'is_enabled', d.is_enabled,
            'member_count', (
                SELECT count(*) FROM tenant.members AS m
                WHERE m.tenant_id = d.tenant_id AND m.department_id = d.id
                  AND m.status IN ('active', 'suspended')
            )
        ) ORDER BY d.sort_order, d.id
    ), '[]'::JSONB) INTO v_items
    FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id AND d.deleted_at IS NULL;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_departments(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_departments(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_departments(BYTEA, UUID, BIGINT) TO tenant_api;
