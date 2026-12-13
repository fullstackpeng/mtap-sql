-- R__078：开户事务内初始化 core 订阅与首个标准周期。
-- 由平台开户函数调用；只接受 product.code = 'core' 的已发布套餐版本。

CREATE OR REPLACE FUNCTION billing.create_initial_subscription(
    p_tenant_id      BIGINT,
    p_plan_version_id BIGINT,
    p_actor_user_id  BIGINT,
    p_request_id     UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_version product.plan_versions%ROWTYPE;
    v_plan    product.plans%ROWTYPE;
    v_product product.products%ROWTYPE;
    v_sub     billing.subscriptions%ROWTYPE;
    v_period_id BIGINT;
    v_now     TIMESTAMPTZ;
    v_end     TIMESTAMPTZ;
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_actor_user_id IS NULL OR p_request_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT v.* INTO v_version
    FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_VERSION_NOT_FOUND');
    END IF;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_version.product_id;

    IF v_version.status <> 'published'
       OR v_plan.status <> 'active'
       OR v_product.status <> 'active'
       OR v_product.code <> 'core' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRECONDITION_FAILED');
    END IF;

    PERFORM 1 FROM tenant.organization_guards AS g
    WHERE g.tenant_id = p_tenant_id FOR UPDATE;

    v_now := clock_timestamp();
    v_end := v_now + make_interval(days => v_version.duration_days);

    INSERT INTO billing.subscriptions
        (tenant_id, product_id, status, created_by, updated_by)
    VALUES
        (p_tenant_id, v_version.product_id, 'open', p_actor_user_id, p_actor_user_id)
    RETURNING * INTO v_sub;

    INSERT INTO billing.subscription_periods
        (tenant_id, product_id, subscription_id, plan_version_id, period_type,
         status, starts_at, ends_at, quoted_amount, currency, created_by)
    VALUES
        (p_tenant_id, v_version.product_id, v_sub.id, v_version.id, 'standard',
         'valid', v_now, v_end, v_version.price_amount, v_version.currency, p_actor_user_id)
    RETURNING id INTO v_period_id;

    PERFORM billing.write_subscription_event(
        p_tenant_id, v_version.product_id, v_sub.id, 'billing.subscription.create',
        p_actor_user_id, p_request_id, NULL,
        jsonb_build_object(
            'period_id', v_period_id::TEXT,
            'plan_version_id', v_version.id::TEXT,
            'period_type', 'standard',
            'starts_at', v_now,
            'ends_at', v_end,
            'quoted_amount', v_version.price_amount::TEXT,
            'currency', v_version.currency,
            'source', 'tenant_onboarding'
        ), NULL);

    RETURN jsonb_build_object(
        'ok', true,
        'subscription_id', v_sub.id::TEXT,
        'period_id', v_period_id::TEXT,
        'starts_at', v_now,
        'ends_at', v_end
    );
END
$function$;
ALTER FUNCTION billing.create_initial_subscription(BIGINT, BIGINT, BIGINT, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION billing.create_initial_subscription(BIGINT, BIGINT, BIGINT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.create_initial_subscription(BIGINT, BIGINT, BIGINT, UUID) TO platform_executor;
