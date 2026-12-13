-- R__080：开户阶段消费 core 成员配额。
-- pending 租户允许初始所有者计入配额；普通业务仍使用 billing.consume_quota。

CREATE OR REPLACE FUNCTION billing.consume_onboarding_member_quota(
    p_tenant_id     BIGINT,
    p_operation_key UUID,
    p_request_hash  BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_sub      billing.subscriptions%ROWTYPE;
    v_period   billing.subscription_periods%ROWTYPE;
    v_quota    product.quotas%ROWTYPE;
    v_op       billing.quota_operations%ROWTYPE;
    v_op_id    BIGINT;
    v_used     BIGINT;
    v_limit    BIGINT;
    v_unlimited BOOLEAN;
    v_new      BIGINT;
    v_now      TIMESTAMPTZ;
BEGIN
    IF p_tenant_id IS NULL OR p_tenant_id <= 0
       OR p_operation_key IS NULL
       OR p_request_hash IS NULL OR octet_length(p_request_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF common.current_tenant_id() IS DISTINCT FROM p_tenant_id THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_now := clock_timestamp();

    SELECT s.* INTO v_sub
    FROM billing.subscriptions AS s
    JOIN tenant.tenants AS t ON t.id = s.tenant_id AND t.status IN ('pending', 'active')
    JOIN product.products AS p ON p.id = s.product_id AND p.code = 'core'
    WHERE s.tenant_id = p_tenant_id AND s.status = 'open'
    FOR SHARE OF s;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NO_ACTIVE_PERIOD');
    END IF;

    SELECT sp.* INTO v_period
    FROM billing.subscription_periods AS sp
    WHERE sp.subscription_id = v_sub.id
      AND sp.status = 'valid'
      AND sp.starts_at <= v_now
      AND v_now < sp.ends_at
    ORDER BY sp.starts_at DESC
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NO_ACTIVE_PERIOD');
    END IF;

    SELECT q.* INTO v_quota
    FROM product.quotas AS q
    WHERE q.product_id = v_sub.product_id AND q.code = 'members';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_NOT_FOUND');
    END IF;

    SELECT pq.is_unlimited, pq.limit_value INTO v_unlimited, v_limit
    FROM product.plan_quotas AS pq
    WHERE pq.plan_version_id = v_period.plan_version_id AND pq.quota_id = v_quota.id;
    IF NOT FOUND THEN
        v_unlimited := FALSE;
        v_limit := 0;
    END IF;

    INSERT INTO billing.quota_operations
        (tenant_id, product_id, subscription_id, quota_id, operation_key,
         bucket_start, delta, request_hash, result_used)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, p_operation_key,
         '1970-01-01'::DATE, 1, p_request_hash, 0)
    ON CONFLICT (tenant_id, subscription_id, quota_id, operation_key) DO NOTHING
    RETURNING id INTO v_op_id;

    IF v_op_id IS NULL THEN
        SELECT o.* INTO v_op
        FROM billing.quota_operations AS o
        WHERE o.tenant_id = v_sub.tenant_id
          AND o.subscription_id = v_sub.id
          AND o.quota_id = v_quota.id
          AND o.operation_key = p_operation_key
        FOR UPDATE;
        IF v_op.request_hash IS DISTINCT FROM p_request_hash THEN
            RETURN jsonb_build_object('ok', false, 'error', 'IDEMPOTENCY_CONFLICT');
        END IF;
        RETURN jsonb_build_object('ok', true, 'replayed', true, 'used_value', v_op.result_used::TEXT);
    END IF;

    INSERT INTO billing.quota_usage
        (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, '1970-01-01'::DATE, 0)
    ON CONFLICT (tenant_id, subscription_id, quota_id, bucket_start) DO NOTHING;

    SELECT u.used_value INTO v_used
    FROM billing.quota_usage AS u
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = '1970-01-01'::DATE
    FOR UPDATE;

    v_new := v_used + 1;
    IF NOT v_unlimited AND v_new > v_limit THEN
        DELETE FROM billing.quota_operations AS o WHERE o.id = v_op_id;
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_EXCEEDED');
    END IF;

    UPDATE billing.quota_usage AS u
    SET used_value = v_new, updated_at = clock_timestamp()
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = '1970-01-01'::DATE;

    UPDATE billing.quota_operations AS o
    SET result_used = v_new
    WHERE o.id = v_op_id;

    RETURN jsonb_build_object('ok', true, 'replayed', false, 'used_value', v_new::TEXT);
END
$function$;
ALTER FUNCTION billing.consume_onboarding_member_quota(BIGINT, UUID, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.consume_onboarding_member_quota(BIGINT, UUID, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.consume_onboarding_member_quota(BIGINT, UUID, BYTEA) TO platform_executor;
