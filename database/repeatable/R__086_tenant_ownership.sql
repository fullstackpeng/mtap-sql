-- R__086：租户所有者交接。
-- 发起与接受均要求最近 5 分钟内完成完整认证；目标成员本人接受后才切换所有者。

CREATE OR REPLACE FUNCTION tenant.session_recently_authenticated(
    p_session_id BIGINT,
    p_minutes    INTEGER DEFAULT 5
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = p_session_id
          AND s.authenticated_at >= clock_timestamp() - make_interval(mins => coalesce(p_minutes, 5))
    );
$function$;
ALTER FUNCTION tenant.session_recently_authenticated(BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION tenant.session_recently_authenticated(BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant.session_recently_authenticated(BIGINT, INTEGER) TO tenant_executor, platform_executor;


CREATE OR REPLACE FUNCTION api_tenant.get_ownership(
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
    v_membership JSONB;
    v_tenant     tenant.tenants%ROWTYPE;
    v_owner_name TEXT;
    v_transfer   tenant.ownership_transfers%ROWTYPE;
    v_transfer_json JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_tenant FROM tenant.tenants WHERE id = p_tenant_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;

    SELECT COALESCE(m.display_name, u.display_name) INTO v_owner_name
    FROM tenant.members AS m
    JOIN auth.users AS u ON u.id = m.user_id
    WHERE m.tenant_id = p_tenant_id AND m.id = v_tenant.owner_member_id;

    SELECT * INTO v_transfer FROM tenant.ownership_transfers
    WHERE tenant_id = p_tenant_id AND status = 'pending'
    ORDER BY id DESC LIMIT 1;

    IF FOUND AND (
        (v_membership->>'member_id')::BIGINT IN (v_tenant.owner_member_id, v_transfer.from_member_id, v_transfer.to_member_id)
    ) THEN
        v_transfer_json := jsonb_build_object(
            'id', v_transfer.id::TEXT,
            'from_member_id', v_transfer.from_member_id::TEXT,
            'to_member_id', v_transfer.to_member_id::TEXT,
            'status', CASE WHEN v_transfer.expires_at <= clock_timestamp()
                           THEN 'expired' ELSE v_transfer.status END,
            'expires_at', to_char(v_transfer.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'created_at', to_char(v_transfer.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        );
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'tenant_id', v_tenant.id::TEXT,
        'member_id', v_membership->>'member_id',
        'owner_member_id', v_tenant.owner_member_id::TEXT,
        'owner_display_name', v_owner_name,
        'pending_transfer', v_transfer_json,
        'can_initiate', v_tenant.owner_member_id = (v_membership->>'member_id')::BIGINT,
        'can_accept', v_transfer_json IS NOT NULL
            AND v_transfer_json->>'to_member_id' = v_membership->>'member_id'
    );
END
$function$;
ALTER FUNCTION api_tenant.get_ownership(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_ownership(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_ownership(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.initiate_ownership_transfer(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_to_member_id      BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth     JSONB;
    v_tenant   tenant.tenants%ROWTYPE;
    v_target   tenant.members%ROWTYPE;
    v_user     auth.users%ROWTYPE;
    v_now      TIMESTAMPTZ := clock_timestamp();
    v_expires  TIMESTAMPTZ;
    v_id       BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:ownership:transfer');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_to_member_id IS NULL OR p_to_member_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT * INTO v_tenant FROM tenant.tenants
    WHERE id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_tenant.owner_member_id <> (v_auth->>'member_id')::BIGINT THEN
        RETURN jsonb_build_object('ok', false, 'error', 'OWNER_MANAGE_REQUIRED');
    END IF;

    SELECT * INTO v_target FROM tenant.members
    WHERE tenant_id = p_tenant_id AND id = p_to_member_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MEMBER_NOT_FOUND');
    END IF;
    IF v_target.id = v_tenant.owner_member_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF v_target.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT * INTO v_user FROM auth.users WHERE id = v_target.user_id;
    IF NOT FOUND OR v_user.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TARGET_INACTIVE');
    END IF;

    UPDATE tenant.ownership_transfers
    SET status = 'cancelled'
    WHERE tenant_id = p_tenant_id AND status = 'pending';

    v_expires := v_now + interval '24 hours';

    INSERT INTO tenant.ownership_transfers
        (tenant_id, from_member_id, to_member_id, status, expires_at, created_at)
    VALUES
        (p_tenant_id, v_tenant.owner_member_id, p_to_member_id, 'pending', v_expires, v_now)
    RETURNING id INTO v_id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'ownership.transfer_request', 'ownership', v_id, NULL,
        jsonb_build_object('owner_member_id', v_tenant.owner_member_id::TEXT),
        jsonb_build_object('to_member_id', p_to_member_id::TEXT,
                           'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
        p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true,
        'transfer_id', v_id::TEXT,
        'from_member_id', v_tenant.owner_member_id::TEXT,
        'to_member_id', p_to_member_id::TEXT,
        'expires_at', to_char(v_expires AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_tenant.initiate_ownership_transfer(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.initiate_ownership_transfer(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.initiate_ownership_transfer(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.accept_ownership_transfer(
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
    v_auth     JSONB;
    v_membership JSONB;
    v_tenant   tenant.tenants%ROWTYPE;
    v_transfer tenant.ownership_transfers%ROWTYPE;
    v_user     auth.users%ROWTYPE;
    v_now      TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'tenant', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;

    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT * INTO v_tenant FROM tenant.tenants
    WHERE id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT * INTO v_transfer FROM tenant.ownership_transfers
    WHERE tenant_id = p_tenant_id AND status = 'pending'
    ORDER BY id DESC LIMIT 1
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_NOT_FOUND');
    END IF;
    IF v_transfer.to_member_id <> (v_membership->>'member_id')::BIGINT THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_UNAVAILABLE');
    END IF;
    IF v_transfer.expires_at <= v_now THEN
        UPDATE tenant.ownership_transfers SET status = 'expired' WHERE id = v_transfer.id;
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_EXPIRED');
    END IF;
    IF v_tenant.owner_member_id <> v_transfer.from_member_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_UNAVAILABLE');
    END IF;

    SELECT * INTO v_user FROM auth.users
    WHERE id = (v_auth->>'user_id')::BIGINT;
    IF NOT FOUND OR v_user.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TARGET_INACTIVE');
    END IF;

    UPDATE tenant.tenants
    SET owner_member_id = v_transfer.to_member_id,
        version = version + 1,
        updated_at = v_now
    WHERE id = p_tenant_id;

    UPDATE tenant.ownership_transfers
    SET status = 'accepted', accepted_at = v_now
    WHERE id = v_transfer.id;

    PERFORM tenant.sync_owner_role(p_tenant_id);

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_membership->>'member_id')::BIGINT,
        NULL, 'ownership.transfer_accept', 'ownership', v_transfer.id, NULL,
        jsonb_build_object('owner_member_id', v_transfer.from_member_id::TEXT),
        jsonb_build_object('owner_member_id', v_transfer.to_member_id::TEXT),
        p_request_id
    );

    RETURN jsonb_build_object(
        'ok', true,
        'owner_member_id', v_transfer.to_member_id::TEXT,
        'from_member_id', v_transfer.from_member_id::TEXT,
        'to_member_id', v_transfer.to_member_id::TEXT
    );
END
$function$;
ALTER FUNCTION api_tenant.accept_ownership_transfer(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.accept_ownership_transfer(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.accept_ownership_transfer(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.cancel_ownership_transfer(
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
    v_auth     JSONB;
    v_transfer tenant.ownership_transfers%ROWTYPE;
    v_now      TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:ownership:transfer');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT * INTO v_transfer FROM tenant.ownership_transfers
    WHERE tenant_id = p_tenant_id AND status = 'pending'
    ORDER BY id DESC LIMIT 1
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_NOT_FOUND');
    END IF;

    IF v_transfer.expires_at <= v_now THEN
        UPDATE tenant.ownership_transfers SET status = 'expired' WHERE id = v_transfer.id;
        RETURN jsonb_build_object('ok', false, 'error', 'TRANSFER_EXPIRED');
    END IF;

    UPDATE tenant.ownership_transfers
    SET status = 'cancelled'
    WHERE id = v_transfer.id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'ownership.transfer_cancel', 'ownership', v_transfer.id, NULL,
        jsonb_build_object('status', 'pending'),
        jsonb_build_object('status', 'cancelled'),
        p_request_id
    );

    RETURN jsonb_build_object('ok', true, 'transfer_id', v_transfer.id::TEXT, 'status', 'cancelled');
END
$function$;
ALTER FUNCTION api_tenant.cancel_ownership_transfer(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.cancel_ownership_transfer(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.cancel_ownership_transfer(BYTEA, UUID, BIGINT) TO tenant_api;
