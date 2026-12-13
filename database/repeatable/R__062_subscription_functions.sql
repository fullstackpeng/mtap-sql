-- R__062：订阅开通、续期、换套餐、暂停/恢复/关闭、周期取消与查询（文档 05 第 5.3/5.6 节）。
-- 平台写接口使用 billing.management_requests 幂等；业务写与订阅事件同事务提交。

CREATE OR REPLACE FUNCTION billing.begin_management_request(
    p_actor_user_id   BIGINT,
    p_operation       TEXT,
    p_idempotency_key UUID,
    p_request_hash    BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_id       BIGINT;
    v_existing billing.management_requests%ROWTYPE;
BEGIN
    IF p_actor_user_id IS NULL OR p_operation IS NULL OR p_operation = ''
       OR p_idempotency_key IS NULL
       OR p_request_hash IS NULL OR octet_length(p_request_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO billing.management_requests
        (actor_user_id, operation, idempotency_key, request_hash)
    VALUES
        (p_actor_user_id, p_operation, p_idempotency_key, p_request_hash)
    ON CONFLICT (actor_user_id, operation, idempotency_key) DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NOT NULL THEN
        RETURN jsonb_build_object('ok', true, 'replay', false, 'request_id', v_id::TEXT);
    END IF;

    SELECT r.* INTO v_existing
    FROM billing.management_requests AS r
    WHERE r.actor_user_id = p_actor_user_id
      AND r.operation = p_operation
      AND r.idempotency_key = p_idempotency_key
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INTERNAL_ERROR');
    END IF;
    IF v_existing.request_hash IS DISTINCT FROM p_request_hash THEN
        RETURN jsonb_build_object('ok', false, 'error', 'IDEMPOTENCY_CONFLICT');
    END IF;
    IF v_existing.result IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'IDEMPOTENCY_IN_PROGRESS');
    END IF;
    RETURN jsonb_build_object('ok', true, 'replay', true, 'result', v_existing.result);
END
$function$;
ALTER FUNCTION billing.begin_management_request(BIGINT, TEXT, UUID, BYTEA) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.begin_management_request(BIGINT, TEXT, UUID, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.begin_management_request(BIGINT, TEXT, UUID, BYTEA) TO platform_executor;


CREATE OR REPLACE FUNCTION billing.finish_management_request(
    p_request_id BIGINT,
    p_result     JSONB
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    UPDATE billing.management_requests AS r
    SET result = p_result
    WHERE r.id = p_request_id;
$function$;
ALTER FUNCTION billing.finish_management_request(BIGINT, JSONB) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.finish_management_request(BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.finish_management_request(BIGINT, JSONB) TO platform_executor;


CREATE OR REPLACE FUNCTION billing.fail_management_request(
    p_request_id BIGINT,
    p_error      TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_result JSONB;
BEGIN
    v_result := jsonb_build_object('ok', false, 'error', p_error);
    UPDATE billing.management_requests AS r
    SET result = v_result
    WHERE r.id = p_request_id;
    RETURN v_result;
END
$function$;
ALTER FUNCTION billing.fail_management_request(BIGINT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.fail_management_request(BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.fail_management_request(BIGINT, TEXT) TO platform_executor;


CREATE OR REPLACE FUNCTION billing.write_subscription_event(
    p_tenant_id       BIGINT,
    p_product_id      BIGINT,
    p_subscription_id BIGINT,
    p_event_type      TEXT,
    p_actor_user_id   BIGINT,
    p_request_id      UUID,
    p_before          JSONB DEFAULT NULL,
    p_after           JSONB DEFAULT NULL,
    p_reason          TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    INSERT INTO billing.subscription_events
        (tenant_id, product_id, subscription_id, event_type, actor_user_id,
         actor_kind, request_id, before_data, after_data, reason)
    VALUES
        (p_tenant_id, p_product_id, p_subscription_id, p_event_type, p_actor_user_id,
         'user', p_request_id, p_before, p_after, p_reason);
$function$;
ALTER FUNCTION billing.write_subscription_event(BIGINT, BIGINT, BIGINT, TEXT, BIGINT, UUID, JSONB, JSONB, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.write_subscription_event(BIGINT, BIGINT, BIGINT, TEXT, BIGINT, UUID, JSONB, JSONB, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.write_subscription_event(BIGINT, BIGINT, BIGINT, TEXT, BIGINT, UUID, JSONB, JSONB, TEXT)
    TO platform_executor;


CREATE OR REPLACE FUNCTION billing.effective_status(
    p_container_status TEXT,
    p_subscription_id  BIGINT,
    p_at               TIMESTAMPTZ
)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_type TEXT;
BEGIN
    IF p_container_status = 'closed' THEN
        RETURN 'closed';
    END IF;
    IF p_container_status = 'suspended' THEN
        RETURN 'suspended';
    END IF;

    SELECT sp.period_type INTO v_type
    FROM billing.subscription_periods AS sp
    WHERE sp.subscription_id = p_subscription_id
      AND sp.status = 'valid'
      AND sp.starts_at <= p_at
      AND p_at < sp.ends_at
    ORDER BY sp.starts_at DESC
    LIMIT 1;

    IF FOUND THEN
        RETURN CASE v_type WHEN 'trial' THEN 'trialing' ELSE 'active' END;
    END IF;

    IF EXISTS (
        SELECT 1 FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = p_subscription_id
          AND sp.status = 'valid'
          AND sp.starts_at > p_at
    ) THEN
        RETURN 'scheduled';
    END IF;

    RETURN 'expired';
END
$function$;
ALTER FUNCTION billing.effective_status(TEXT, BIGINT, TIMESTAMPTZ) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.effective_status(TEXT, BIGINT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.effective_status(TEXT, BIGINT, TIMESTAMPTZ) TO platform_executor;


CREATE OR REPLACE FUNCTION api_platform.create_subscription(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_product_id        BIGINT,
    p_plan_version_id   BIGINT,
    p_period_type       TEXT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_idem       JSONB;
    v_request_id BIGINT;
    v_tenant     tenant.tenants%ROWTYPE;
    v_product    product.products%ROWTYPE;
    v_plan       product.plans%ROWTYPE;
    v_version    product.plan_versions%ROWTYPE;
    v_sub        billing.subscriptions%ROWTYPE;
    v_sub_exists BOOLEAN;
    v_now        TIMESTAMPTZ;
    v_start      TIMESTAMPTZ;
    v_end        TIMESTAMPTZ;
    v_amount     NUMERIC(18, 4);
    v_period_id  BIGINT;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_product_id IS NULL OR p_product_id <= 0
       OR p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_period_type IS NULL OR p_period_type NOT IN ('trial', 'standard') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'create_subscription',
        p_idempotency_key, p_request_hash);
    IF NOT (v_idem->>'ok')::BOOLEAN THEN
        RETURN v_idem;
    END IF;
    IF (v_idem->>'replay')::BOOLEAN THEN
        RETURN v_idem->'result';
    END IF;
    v_request_id := (v_idem->>'request_id')::BIGINT;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    PERFORM 1 FROM tenant.organization_guards AS g WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    SELECT t.* INTO v_tenant FROM tenant.tenants AS t WHERE t.id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'TENANT_NOT_FOUND');
    END IF;
    IF v_tenant.status NOT IN ('pending', 'active') THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    SELECT v.* INTO v_version
    FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id AND v.product_id = p_product_id;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'PLAN_VERSION_NOT_FOUND');
    END IF;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = p_product_id;
    IF v_version.status <> 'published'
       OR v_plan.status <> 'active'
       OR v_product.status <> 'active' THEN
        RETURN billing.fail_management_request(v_request_id, 'PRECONDITION_FAILED');
    END IF;

    v_now := clock_timestamp();
    SELECT s.* INTO v_sub
    FROM billing.subscriptions AS s
    WHERE s.tenant_id = p_tenant_id AND s.product_id = p_product_id
    FOR UPDATE;
    v_sub_exists := FOUND;

    IF p_period_type = 'trial' THEN
        IF v_version.trial_days = 0 THEN
            RETURN billing.fail_management_request(v_request_id, 'PRECONDITION_FAILED');
        END IF;
        IF v_sub_exists AND v_sub.trial_used_at IS NOT NULL THEN
            RETURN billing.fail_management_request(v_request_id, 'TRIAL_ALREADY_USED');
        END IF;
    END IF;

    IF v_sub_exists THEN
        IF v_sub.status <> 'open' THEN
            RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
        END IF;
        IF EXISTS (
            SELECT 1 FROM billing.subscription_periods AS sp
            WHERE sp.subscription_id = v_sub.id
              AND sp.status = 'valid'
              AND sp.ends_at > v_now
        ) THEN
            RETURN billing.fail_management_request(v_request_id, 'PERIOD_OVERLAP');
        END IF;
    ELSE
        INSERT INTO billing.subscriptions
            (tenant_id, product_id, status, created_by, updated_by)
        VALUES
            (p_tenant_id, p_product_id, 'open',
             (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
        RETURNING * INTO v_sub;
    END IF;

    IF p_period_type = 'trial' THEN
        v_start := v_now;
        v_end := v_now + make_interval(days => v_version.trial_days);
        v_amount := 0;
        UPDATE billing.subscriptions AS s
        SET trial_used_at = v_now, version = s.version + 1,
            updated_by = (v_auth->>'user_id')::BIGINT
        WHERE s.id = v_sub.id;
    ELSE
        v_start := v_now;
        v_end := v_now + make_interval(days => v_version.duration_days);
        v_amount := v_version.price_amount;
    END IF;

    BEGIN
        INSERT INTO billing.subscription_periods
            (tenant_id, product_id, subscription_id, plan_version_id, period_type,
             status, starts_at, ends_at, quoted_amount, currency, created_by)
        VALUES
            (p_tenant_id, p_product_id, v_sub.id, v_version.id, p_period_type,
             'valid', v_start, v_end, v_amount, v_version.currency,
             (v_auth->>'user_id')::BIGINT)
        RETURNING id INTO v_period_id;
    EXCEPTION
        WHEN exclusion_violation THEN
            RETURN billing.fail_management_request(v_request_id, 'PERIOD_OVERLAP');
    END;

    PERFORM billing.write_subscription_event(
        p_tenant_id, p_product_id, v_sub.id, 'billing.subscription.create',
        (v_auth->>'user_id')::BIGINT, p_request_id, NULL,
        jsonb_build_object(
            'period_id', v_period_id::TEXT, 'plan_version_id', v_version.id::TEXT,
            'period_type', p_period_type, 'starts_at', v_start, 'ends_at', v_end,
            'quoted_amount', v_amount::TEXT, 'currency', v_version.currency
        ), p_reason);

    v_result := jsonb_build_object(
        'ok', true,
        'subscription_id', v_sub.id::TEXT,
        'period_id', v_period_id::TEXT,
        'status', v_sub.status,
        'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now),
        'starts_at', v_start,
        'ends_at', v_end
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.create_subscription(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_subscription(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_subscription(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.renew_subscription(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_plan_version_id   BIGINT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_idem       JSONB;
    v_request_id BIGINT;
    v_sub        billing.subscriptions%ROWTYPE;
    v_version    product.plan_versions%ROWTYPE;
    v_plan       product.plans%ROWTYPE;
    v_product    product.products%ROWTYPE;
    v_tenant_id  BIGINT;
    v_now        TIMESTAMPTZ;
    v_start      TIMESTAMPTZ;
    v_end        TIMESTAMPTZ;
    v_period_id  BIGINT;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:renew');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0
       OR p_plan_version_id IS NULL OR p_plan_version_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'renew_subscription',
        p_idempotency_key, p_request_hash);
    IF NOT (v_idem->>'ok')::BOOLEAN THEN
        RETURN v_idem;
    END IF;
    IF (v_idem->>'replay')::BOOLEAN THEN
        RETURN v_idem->'result';
    END IF;
    v_request_id := (v_idem->>'request_id')::BIGINT;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    PERFORM 1 FROM tenant.organization_guards AS g WHERE g.tenant_id = v_tenant_id FOR UPDATE;

    SELECT s.* INTO v_sub FROM billing.subscriptions AS s
    WHERE s.id = p_subscription_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'SUBSCRIPTION_NOT_FOUND');
    END IF;
    IF v_sub.status = 'closed' THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    SELECT v.* INTO v_version
    FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id AND v.product_id = v_sub.product_id;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'PLAN_VERSION_NOT_FOUND');
    END IF;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_sub.product_id;
    IF v_version.status <> 'published'
       OR v_plan.status <> 'active'
       OR v_product.status <> 'active' THEN
        RETURN billing.fail_management_request(v_request_id, 'PRECONDITION_FAILED');
    END IF;

    v_now := clock_timestamp();
    SELECT max(sp.ends_at) INTO v_start
    FROM billing.subscription_periods AS sp
    WHERE sp.subscription_id = v_sub.id AND sp.status = 'valid';
    IF v_start IS NULL OR v_start < v_now THEN
        v_start := v_now;
    END IF;
    v_end := v_start + make_interval(days => v_version.duration_days);

    BEGIN
        INSERT INTO billing.subscription_periods
            (tenant_id, product_id, subscription_id, plan_version_id, period_type,
             status, starts_at, ends_at, quoted_amount, currency, created_by)
        VALUES
            (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_version.id, 'standard',
             'valid', v_start, v_end, v_version.price_amount, v_version.currency,
             (v_auth->>'user_id')::BIGINT)
        RETURNING id INTO v_period_id;
    EXCEPTION
        WHEN exclusion_violation THEN
            RETURN billing.fail_management_request(v_request_id, 'PERIOD_OVERLAP');
    END;

    UPDATE billing.subscriptions AS s
    SET version = s.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE s.id = v_sub.id;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id, 'billing.subscription.renew',
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('last_period_end', v_start),
        jsonb_build_object(
            'period_id', v_period_id::TEXT, 'plan_version_id', v_version.id::TEXT,
            'starts_at', v_start, 'ends_at', v_end,
            'quoted_amount', v_version.price_amount::TEXT, 'currency', v_version.currency
        ), p_reason);

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'period_id', v_period_id::TEXT, 'starts_at', v_start, 'ends_at', v_end,
        'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now)
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.renew_subscription(BYTEA, UUID, BIGINT, BIGINT, UUID, BYTEA, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.renew_subscription(BYTEA, UUID, BIGINT, BIGINT, UUID, BYTEA, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.renew_subscription(BYTEA, UUID, BIGINT, BIGINT, UUID, BYTEA, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.change_subscription_plan(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_plan_version_id   BIGINT,
    p_immediate         BOOLEAN,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_idem       JSONB;
    v_request_id BIGINT;
    v_sub        billing.subscriptions%ROWTYPE;
    v_version    product.plan_versions%ROWTYPE;
    v_plan       product.plans%ROWTYPE;
    v_product    product.products%ROWTYPE;
    v_current    billing.subscription_periods%ROWTYPE;
    v_tenant_id  BIGINT;
    v_now        TIMESTAMPTZ;
    v_start      TIMESTAMPTZ;
    v_end        TIMESTAMPTZ;
    v_period_id  BIGINT;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:change');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0
       OR p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_immediate IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'change_subscription_plan',
        p_idempotency_key, p_request_hash);
    IF NOT (v_idem->>'ok')::BOOLEAN THEN
        RETURN v_idem;
    END IF;
    IF (v_idem->>'replay')::BOOLEAN THEN
        RETURN v_idem->'result';
    END IF;
    v_request_id := (v_idem->>'request_id')::BIGINT;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    PERFORM 1 FROM tenant.organization_guards AS g WHERE g.tenant_id = v_tenant_id FOR UPDATE;

    SELECT s.* INTO v_sub FROM billing.subscriptions AS s
    WHERE s.id = p_subscription_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'SUBSCRIPTION_NOT_FOUND');
    END IF;
    IF v_sub.status = 'closed' THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    SELECT v.* INTO v_version
    FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id AND v.product_id = v_sub.product_id;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'PLAN_VERSION_NOT_FOUND');
    END IF;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_sub.product_id;
    IF v_version.status <> 'published'
       OR v_plan.status <> 'active'
       OR v_product.status <> 'active' THEN
        RETURN billing.fail_management_request(v_request_id, 'PRECONDITION_FAILED');
    END IF;

    v_now := clock_timestamp();

    IF p_immediate THEN
        IF EXISTS (
            SELECT 1 FROM billing.subscription_periods AS sp
            WHERE sp.subscription_id = v_sub.id
              AND sp.status = 'valid'
              AND sp.starts_at > v_now
        ) THEN
            RETURN billing.fail_management_request(v_request_id, 'FUTURE_PERIOD_EXISTS');
        END IF;

        SELECT sp.* INTO v_current
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = v_sub.id
          AND sp.status = 'valid'
          AND sp.starts_at <= v_now
          AND v_now < sp.ends_at
        ORDER BY sp.starts_at DESC
        LIMIT 1
        FOR UPDATE;
        IF NOT FOUND THEN
            RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
        END IF;

        IF v_current.starts_at >= v_now THEN
            UPDATE billing.subscription_periods AS sp
            SET status = 'cancelled', cancelled_at = v_now
            WHERE sp.id = v_current.id;
        ELSE
            UPDATE billing.subscription_periods AS sp
            SET ends_at = v_now
            WHERE sp.id = v_current.id;
        END IF;
        v_start := v_now;
    ELSE
        SELECT max(sp.ends_at) INTO v_start
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = v_sub.id AND sp.status = 'valid';
        IF v_start IS NULL OR v_start < v_now THEN
            v_start := v_now;
        END IF;
    END IF;

    v_end := v_start + make_interval(days => v_version.duration_days);

    BEGIN
        INSERT INTO billing.subscription_periods
            (tenant_id, product_id, subscription_id, plan_version_id, period_type,
             status, starts_at, ends_at, quoted_amount, currency, created_by)
        VALUES
            (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_version.id, 'standard',
             'valid', v_start, v_end, v_version.price_amount, v_version.currency,
             (v_auth->>'user_id')::BIGINT)
        RETURNING id INTO v_period_id;
    EXCEPTION
        WHEN exclusion_violation THEN
            RETURN billing.fail_management_request(v_request_id, 'PERIOD_OVERLAP');
    END;

    UPDATE billing.subscriptions AS s
    SET version = s.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE s.id = v_sub.id;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id, 'billing.subscription.change_plan',
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('immediate', p_immediate),
        jsonb_build_object(
            'period_id', v_period_id::TEXT, 'plan_version_id', v_version.id::TEXT,
            'starts_at', v_start, 'ends_at', v_end,
            'quoted_amount', v_version.price_amount::TEXT, 'currency', v_version.currency
        ), p_reason);

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'period_id', v_period_id::TEXT, 'starts_at', v_start, 'ends_at', v_end,
        'immediate', p_immediate,
        'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now)
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.change_subscription_plan(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN, UUID, BYTEA, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.change_subscription_plan(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN, UUID, BYTEA, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.change_subscription_plan(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN, UUID, BYTEA, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.change_subscription_status(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_action            TEXT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_idem       JSONB;
    v_request_id BIGINT;
    v_sub        billing.subscriptions%ROWTYPE;
    v_tenant_id  BIGINT;
    v_permission TEXT;
    v_target     TEXT;
    v_now        TIMESTAMPTZ;
    v_cancelled  INTEGER := 0;
    v_truncated  INTEGER := 0;
    v_result     JSONB;
BEGIN
    v_permission := CASE p_action
        WHEN 'suspend' THEN 'platform:subscription:suspend'
        WHEN 'resume'  THEN 'platform:subscription:resume'
        WHEN 'close'   THEN 'platform:subscription:close'
        ELSE NULL
    END;
    IF v_permission IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, v_permission);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'subscription.' || p_action,
        p_idempotency_key, p_request_hash);
    IF NOT (v_idem->>'ok')::BOOLEAN THEN
        RETURN v_idem;
    END IF;
    IF (v_idem->>'replay')::BOOLEAN THEN
        RETURN v_idem->'result';
    END IF;
    v_request_id := (v_idem->>'request_id')::BIGINT;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    PERFORM 1 FROM tenant.organization_guards AS g WHERE g.tenant_id = v_tenant_id FOR UPDATE;

    SELECT s.* INTO v_sub FROM billing.subscriptions AS s
    WHERE s.id = p_subscription_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    IF p_action = 'close' THEN
        IF NOT EXISTS (
            SELECT 1 FROM auth.sessions AS s
            WHERE s.id = (v_auth->>'session_id')::BIGINT
              AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
        ) THEN
            RETURN billing.fail_management_request(v_request_id, 'STALE_CREDENTIAL');
        END IF;
        IF v_sub.status NOT IN ('open', 'suspended') THEN
            RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
        END IF;
        v_target := 'closed';
        v_now := clock_timestamp();
        UPDATE billing.subscription_periods AS sp
        SET status = 'cancelled', cancelled_at = v_now
        WHERE sp.subscription_id = v_sub.id
          AND sp.status = 'valid'
          AND sp.starts_at >= v_now;
        GET DIAGNOSTICS v_cancelled = ROW_COUNT;
        UPDATE billing.subscription_periods AS sp
        SET ends_at = v_now
        WHERE sp.subscription_id = v_sub.id
          AND sp.status = 'valid'
          AND sp.starts_at < v_now
          AND sp.ends_at > v_now;
        GET DIAGNOSTICS v_truncated = ROW_COUNT;
    ELSIF p_action = 'suspend' THEN
        IF v_sub.status <> 'open' THEN
            RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
        END IF;
        v_target := 'suspended';
        v_now := clock_timestamp();
    ELSE
        IF v_sub.status <> 'suspended' THEN
            RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
        END IF;
        v_target := 'open';
        v_now := clock_timestamp();
    END IF;

    UPDATE billing.subscriptions AS s
    SET status = v_target, version = s.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE s.id = v_sub.id;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id,
        'billing.subscription.' || p_action,
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('status', v_sub.status),
        jsonb_build_object('status', v_target,
                           'cancelled_periods', v_cancelled,
                           'truncated_periods', v_truncated),
        p_reason);

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'status', v_target,
        'effective_status', billing.effective_status(v_target, v_sub.id, v_now)
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.change_subscription_status(BYTEA, UUID, BIGINT, TEXT, UUID, BYTEA, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.change_subscription_status(BYTEA, UUID, BIGINT, TEXT, UUID, BYTEA, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.change_subscription_status(BYTEA, UUID, BIGINT, TEXT, UUID, BYTEA, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.cancel_subscription_period(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_period_id         BIGINT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth       JSONB;
    v_idem       JSONB;
    v_request_id BIGINT;
    v_period     billing.subscription_periods%ROWTYPE;
    v_sub        billing.subscriptions%ROWTYPE;
    v_now        TIMESTAMPTZ;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:change');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_period_id IS NULL OR p_period_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT sp.subscription_id, sp.tenant_id INTO v_sub.id, v_sub.tenant_id
    FROM billing.subscription_periods AS sp WHERE sp.id = p_period_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERIOD_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'cancel_subscription_period',
        p_idempotency_key, p_request_hash);
    IF NOT (v_idem->>'ok')::BOOLEAN THEN
        RETURN v_idem;
    END IF;
    IF (v_idem->>'replay')::BOOLEAN THEN
        RETURN v_idem->'result';
    END IF;
    v_request_id := (v_idem->>'request_id')::BIGINT;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    PERFORM 1 FROM tenant.organization_guards AS g WHERE g.tenant_id = v_sub.tenant_id FOR UPDATE;

    SELECT s.* INTO v_sub FROM billing.subscriptions AS s
    WHERE s.id = v_sub.id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'SUBSCRIPTION_NOT_FOUND');
    END IF;
    IF v_sub.status = 'closed' THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    SELECT sp.* INTO v_period
    FROM billing.subscription_periods AS sp
    WHERE sp.id = p_period_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'PERIOD_NOT_FOUND');
    END IF;

    v_now := clock_timestamp();
    IF v_period.status <> 'valid' THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;
    IF v_period.starts_at <= v_now THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    UPDATE billing.subscription_periods AS sp
    SET status = 'cancelled', cancelled_at = v_now
    WHERE sp.id = p_period_id;

    UPDATE billing.subscriptions AS s
    SET version = s.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE s.id = v_sub.id;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id,
        'billing.subscription.cancel_period',
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('period_id', p_period_id::TEXT, 'status', 'valid'),
        jsonb_build_object('period_id', p_period_id::TEXT, 'status', 'cancelled'),
        p_reason);

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'period_id', p_period_id::TEXT, 'status', 'cancelled'
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.cancel_subscription_period(BYTEA, UUID, BIGINT, UUID, BYTEA, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.cancel_subscription_period(BYTEA, UUID, BIGINT, UUID, BYTEA, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.cancel_subscription_period(BYTEA, UUID, BIGINT, UUID, BYTEA, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_tenant_subscriptions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL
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
    v_now   TIMESTAMPTZ;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('open', 'suspended', 'closed') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM tenant.tenants AS t WHERE t.id = p_tenant_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'TENANT_NOT_FOUND');
    END IF;

    v_now := clock_timestamp();

    SELECT count(*) INTO v_total
    FROM billing.subscriptions AS s
    WHERE s.tenant_id = p_tenant_id
      AND (p_status IS NULL OR s.status = p_status);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id::TEXT,
            'tenant_id', s.tenant_id::TEXT,
            'product_id', s.product_id::TEXT,
            'product_code', p.code,
            'product_name', p.name,
            'status', s.status,
            'version', s.version,
            'trial_used_at', s.trial_used_at,
            'created_at', s.created_at,
            'effective_status', billing.effective_status(s.status, s.id, v_now),
            'current_period', (
                SELECT jsonb_build_object(
                    'id', sp.id::TEXT,
                    'plan_version_id', sp.plan_version_id::TEXT,
                    'plan_id', v.plan_id::TEXT,
                    'plan_name', pl.name,
                    'version_no', v.version_no,
                    'period_type', sp.period_type,
                    'status', sp.status,
                    'starts_at', sp.starts_at,
                    'ends_at', sp.ends_at,
                    'quoted_amount', sp.quoted_amount::TEXT,
                    'currency', sp.currency
                )
                FROM billing.subscription_periods AS sp
                JOIN product.plan_versions AS v ON v.id = sp.plan_version_id
                JOIN product.plans AS pl ON pl.id = v.plan_id
                WHERE sp.subscription_id = s.id
                  AND sp.status = 'valid'
                  AND sp.starts_at <= v_now
                  AND v_now < sp.ends_at
                ORDER BY sp.starts_at DESC
                LIMIT 1
            ),
            'next_period_start', (
                SELECT sp.starts_at
                FROM billing.subscription_periods AS sp
                WHERE sp.subscription_id = s.id
                  AND sp.status = 'valid'
                  AND sp.starts_at > v_now
                ORDER BY sp.starts_at
                LIMIT 1
            ),
            'last_period_end', (
                SELECT max(sp.ends_at)
                FROM billing.subscription_periods AS sp
                WHERE sp.subscription_id = s.id AND sp.status = 'valid'
            )
        ) ORDER BY s.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT s0.* FROM billing.subscriptions AS s0
        WHERE s0.tenant_id = p_tenant_id
          AND (p_status IS NULL OR s0.status = p_status)
        ORDER BY s0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS s
    JOIN product.products AS p ON p.id = s.product_id;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_tenant_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_tenant_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_tenant_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.get_subscription(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_sub    billing.subscriptions%ROWTYPE;
    v_product product.products%ROWTYPE;
    v_now    TIMESTAMPTZ;
    v_periods JSONB;
    v_events  JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT s.* INTO v_sub FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_sub.product_id;
    v_now := clock_timestamp();

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', sp.id::TEXT,
            'plan_version_id', sp.plan_version_id::TEXT,
            'plan_id', v.plan_id::TEXT,
            'plan_name', pl.name,
            'version_no', v.version_no,
            'period_type', sp.period_type,
            'status', sp.status,
            'starts_at', sp.starts_at,
            'ends_at', sp.ends_at,
            'quoted_amount', sp.quoted_amount::TEXT,
            'currency', sp.currency,
            'cancelled_at', sp.cancelled_at,
            'created_at', sp.created_at
        ) ORDER BY sp.starts_at, sp.id
    ), '[]'::JSONB) INTO v_periods
    FROM billing.subscription_periods AS sp
    JOIN product.plan_versions AS v ON v.id = sp.plan_version_id
    JOIN product.plans AS pl ON pl.id = v.plan_id
    WHERE sp.subscription_id = p_subscription_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id::TEXT,
            'event_type', e.event_type,
            'actor_user_id', e.actor_user_id::TEXT,
            'actor_kind', e.actor_kind,
            'request_id', e.request_id,
            'before_data', e.before_data,
            'after_data', e.after_data,
            'reason', e.reason,
            'created_at', e.created_at
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB) INTO v_events
    FROM (
        SELECT e0.* FROM billing.subscription_events AS e0
        WHERE e0.subscription_id = p_subscription_id
        ORDER BY e0.created_at DESC, e0.id DESC
        LIMIT 50
    ) AS e;

    RETURN jsonb_build_object(
        'ok', true,
        'subscription', jsonb_build_object(
            'id', v_sub.id::TEXT,
            'tenant_id', v_sub.tenant_id::TEXT,
            'product_id', v_sub.product_id::TEXT,
            'product_code', v_product.code,
            'product_name', v_product.name,
            'status', v_sub.status,
            'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now),
            'version', v_sub.version,
            'trial_used_at', v_sub.trial_used_at,
            'created_at', v_sub.created_at,
            'updated_at', v_sub.updated_at
        ),
        'periods', v_periods,
        'events', v_events
    );
END
$function$;
ALTER FUNCTION api_platform.get_subscription(BYTEA, UUID, BIGINT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_subscription(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_subscription(BYTEA, UUID, BIGINT)
    TO platform_api;
