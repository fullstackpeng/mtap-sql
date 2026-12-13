-- R__079：租户成员暂停、恢复与移除。
-- 移除时释放 core 成员配额并清理角色/岗位/部门关联。

CREATE OR REPLACE FUNCTION api_tenant.change_member_status(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_member_id         BIGINT,
    p_action            TEXT,
    p_version           INTEGER,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_permission TEXT;
    v_target    TEXT;
    v_member    tenant.members%ROWTYPE;
    v_owner_id  BIGINT;
    v_release   JSONB;
    v_hash      BYTEA;
BEGIN
    v_permission := CASE p_action
        WHEN 'suspend' THEN 'tenant:member:suspend'
        WHEN 'resume' THEN 'tenant:member:resume'
        WHEN 'remove' THEN 'tenant:member:remove'
        ELSE NULL
    END;
    IF v_permission IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, v_permission);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_member_id IS NULL OR p_member_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT t.owner_member_id INTO v_owner_id
    FROM tenant.tenants AS t WHERE t.id = p_tenant_id;

    SELECT m.* INTO v_member FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;
    IF v_member.id = v_owner_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'OWNER_PROTECTED');
    END IF;
    IF v_member.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    IF p_action = 'suspend' THEN
        IF v_member.status <> 'active' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
        v_target := 'suspended';
    ELSIF p_action = 'resume' THEN
        IF v_member.status <> 'suspended' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
        v_target := 'active';
    ELSE
        IF v_member.status NOT IN ('active', 'suspended') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
        END IF;
        v_target := 'removed';
    END IF;

    IF p_action = 'remove' AND EXISTS (
        SELECT 1
        FROM billing.subscriptions AS s
        JOIN product.products AS p ON p.id = s.product_id AND p.code = 'core'
        WHERE s.tenant_id = p_tenant_id AND s.status = 'open'
    ) THEN
        v_hash := decode(md5(p_request_id::TEXT || ':member-release'), 'hex')
               || decode(md5(p_request_id::TEXT || ':member-release2'), 'hex');
        v_release := billing.release_quota(
            p_tenant_id, 'core', 'members', p_request_id, 1, v_hash
        );
        IF NOT (v_release->>'ok')::BOOLEAN THEN
            RETURN v_release;
        END IF;
    END IF;

    UPDATE tenant.members AS m
    SET status = v_target,
        removed_at = CASE WHEN v_target = 'removed' THEN clock_timestamp() ELSE NULL END,
        department_id = CASE WHEN v_target = 'removed' THEN NULL ELSE m.department_id END,
        version = m.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE m.tenant_id = p_tenant_id AND m.id = p_member_id;

    IF v_target = 'removed' THEN
        DELETE FROM tenant.member_roles AS mr
        WHERE mr.tenant_id = p_tenant_id AND mr.member_id = p_member_id;
        DELETE FROM tenant.member_positions AS mp
        WHERE mp.tenant_id = p_tenant_id AND mp.member_id = p_member_id;
    END IF;

    PERFORM tenant.write_rbac_event(
        p_tenant_id, 'tenant.member.' || p_action,
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'member', p_member_id,
        jsonb_build_object('status', v_member.status),
        jsonb_build_object('status', v_target), p_reason
    );

    RETURN jsonb_build_object('ok', true, 'member_id', p_member_id::TEXT,
                              'status', v_target, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.change_member_status(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.change_member_status(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.change_member_status(BYTEA, UUID, BIGINT, BIGINT, TEXT, INTEGER, TEXT) TO tenant_api;
