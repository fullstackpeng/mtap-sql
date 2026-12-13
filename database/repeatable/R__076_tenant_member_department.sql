-- R__076：租户成员部门调整。
-- 部门变更影响数据范围，锁定组织 guard 并记录成员事件。

CREATE OR REPLACE FUNCTION api_tenant.update_member_department(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_member_id         BIGINT,
    p_department_id     BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member tenant.members%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:member:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_member_id IS NULL OR p_member_id <= 0
       OR p_department_id IS NULL OR p_department_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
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
    IF NOT EXISTS (
        SELECT 1 FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_department_id
          AND d.deleted_at IS NULL AND d.is_enabled
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEPARTMENT_NOT_FOUND');
    END IF;

    UPDATE tenant.members AS m
    SET department_id = p_department_id,
        version = m.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.member.update_department',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member', p_member_id,
        jsonb_build_object('department_id', v_member.department_id::TEXT),
        jsonb_build_object('department_id', p_department_id::TEXT),
        NULL
    );

    RETURN jsonb_build_object('ok', true, 'member_id', p_member_id::TEXT,
                              'department_id', p_department_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_member_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_member_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_member_department(BYTEA, UUID, BIGINT, BIGINT, BIGINT, INTEGER) TO tenant_api;
