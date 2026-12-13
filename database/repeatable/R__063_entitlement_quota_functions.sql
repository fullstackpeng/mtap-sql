-- R__063：权益解析、配额消费/释放、平台覆盖与配额对账（文档 05 第 5.4/5.5 节）。
-- 内部解析/配额函数只接受可信 tenant_id；平台覆盖与对账要求近期认证、原因和幂等键。

CREATE OR REPLACE FUNCTION billing.resolve_feature(
    p_tenant_id   BIGINT,
    p_product_code TEXT,
    p_feature_code TEXT,
    p_at          TIMESTAMPTZ DEFAULT clock_timestamp()
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_result BOOLEAN;
BEGIN
    IF p_tenant_id IS NULL OR common.current_tenant_id() IS DISTINCT FROM p_tenant_id THEN
        RETURN FALSE;
    END IF;

    SELECT COALESCE(fo.is_enabled, pf.is_enabled, FALSE) INTO v_result
    FROM billing.subscriptions AS s
    JOIN tenant.tenants AS t ON t.id = s.tenant_id AND t.status = 'active'
    JOIN product.products AS p ON p.id = s.product_id AND p.code = p_product_code
    JOIN LATERAL (
        SELECT sp.plan_version_id
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = s.id
          AND sp.status = 'valid'
          AND sp.starts_at <= p_at
          AND p_at < sp.ends_at
        ORDER BY sp.starts_at DESC
        LIMIT 1
    ) AS per ON TRUE
    JOIN product.features AS f
        ON f.product_id = s.product_id AND f.code = p_feature_code
    LEFT JOIN product.plan_features AS pf
        ON pf.plan_version_id = per.plan_version_id AND pf.feature_id = f.id
    LEFT JOIN LATERAL (
        SELECT fo0.is_enabled
        FROM billing.feature_overrides AS fo0
        WHERE fo0.subscription_id = s.id
          AND fo0.feature_id = f.id
          AND fo0.revoked_at IS NULL
          AND fo0.starts_at <= p_at
          AND p_at < fo0.ends_at
        ORDER BY fo0.starts_at DESC
        LIMIT 1
    ) AS fo ON TRUE
    WHERE s.tenant_id = p_tenant_id
      AND s.status = 'open'
    LIMIT 1;

    RETURN COALESCE(v_result, FALSE);
END
$function$;
ALTER FUNCTION billing.resolve_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.resolve_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.resolve_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) TO tenant_executor;


CREATE OR REPLACE FUNCTION billing.resolve_quota(
    p_tenant_id    BIGINT,
    p_product_code TEXT,
    p_quota_code   TEXT,
    p_at           TIMESTAMPTZ DEFAULT clock_timestamp()
)
RETURNS TABLE(is_unlimited BOOLEAN, limit_value BIGINT)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_tenant_id IS NULL OR common.current_tenant_id() IS DISTINCT FROM p_tenant_id THEN
        RETURN QUERY SELECT FALSE, 0::BIGINT;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE),
           CASE WHEN COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE)
                THEN NULL
                ELSE COALESCE(qo.limit_value, pq.limit_value, 0) END
    FROM billing.subscriptions AS s
    JOIN tenant.tenants AS t ON t.id = s.tenant_id AND t.status = 'active'
    JOIN product.products AS p ON p.id = s.product_id AND p.code = p_product_code
    JOIN LATERAL (
        SELECT sp.plan_version_id
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = s.id
          AND sp.status = 'valid'
          AND sp.starts_at <= p_at
          AND p_at < sp.ends_at
        ORDER BY sp.starts_at DESC
        LIMIT 1
    ) AS per ON TRUE
    JOIN product.quotas AS q
        ON q.product_id = s.product_id AND q.code = p_quota_code
    LEFT JOIN product.plan_quotas AS pq
        ON pq.plan_version_id = per.plan_version_id AND pq.quota_id = q.id
    LEFT JOIN LATERAL (
        SELECT qo0.is_unlimited, qo0.limit_value
        FROM billing.quota_overrides AS qo0
        WHERE qo0.subscription_id = s.id
          AND qo0.quota_id = q.id
          AND qo0.revoked_at IS NULL
          AND qo0.starts_at <= p_at
          AND p_at < qo0.ends_at
        ORDER BY qo0.starts_at DESC
        LIMIT 1
    ) AS qo ON TRUE
    WHERE s.tenant_id = p_tenant_id
      AND s.status = 'open'
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, 0::BIGINT;
    END IF;
END
$function$;
ALTER FUNCTION billing.resolve_quota(BIGINT, TEXT, TEXT, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.resolve_quota(BIGINT, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.resolve_quota(BIGINT, TEXT, TEXT, TIMESTAMPTZ) TO tenant_executor;


CREATE OR REPLACE FUNCTION billing.require_feature(
    p_tenant_id   BIGINT,
    p_product_code TEXT,
    p_feature_code TEXT,
    p_at          TIMESTAMPTZ DEFAULT clock_timestamp()
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT billing.resolve_feature(p_tenant_id, p_product_code, p_feature_code, p_at)
$function$;
ALTER FUNCTION billing.require_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.require_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.require_feature(BIGINT, TEXT, TEXT, TIMESTAMPTZ) TO tenant_executor;


CREATE OR REPLACE FUNCTION billing.consume_quota(
    p_tenant_id    BIGINT,
    p_product_code TEXT,
    p_quota_code   TEXT,
    p_operation_key UUID,
    p_amount       BIGINT,
    p_request_hash BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_sub        billing.subscriptions%ROWTYPE;
    v_quota      product.quotas%ROWTYPE;
    v_op         billing.quota_operations%ROWTYPE;
    v_op_id      BIGINT;
    v_bucket     DATE;
    v_used       BIGINT;
    v_new_used   BIGINT;
    v_unlimited  BOOLEAN;
    v_limit      BIGINT;
    v_now        TIMESTAMPTZ;
BEGIN
    IF p_tenant_id IS NULL
       OR common.current_tenant_id() IS DISTINCT FROM p_tenant_id
       OR p_operation_key IS NULL
       OR p_amount IS NULL OR p_amount <= 0
       OR p_request_hash IS NULL OR octet_length(p_request_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_now := clock_timestamp();

    SELECT s.* INTO v_sub
    FROM billing.subscriptions AS s
    JOIN tenant.tenants AS t ON t.id = s.tenant_id AND t.status = 'active'
    JOIN product.products AS p ON p.id = s.product_id AND p.code = p_product_code
    WHERE s.tenant_id = p_tenant_id AND s.status = 'open'
    FOR SHARE OF s;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NO_ACTIVE_PERIOD');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = v_sub.id
          AND sp.status = 'valid'
          AND sp.starts_at <= v_now
          AND v_now < sp.ends_at
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NO_ACTIVE_PERIOD');
    END IF;

    SELECT q.* INTO v_quota
    FROM product.quotas AS q
    WHERE q.product_id = v_sub.product_id AND q.code = p_quota_code;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_NOT_FOUND');
    END IF;

    SELECT r.is_unlimited, r.limit_value INTO v_unlimited, v_limit
    FROM billing.resolve_quota(p_tenant_id, p_product_code, p_quota_code, v_now) AS r;

    v_bucket := CASE v_quota.meter_type
        WHEN 'gauge' THEN '1970-01-01'::DATE
        ELSE (date_trunc('month', v_now AT TIME ZONE 'UTC'))::DATE
    END;

    INSERT INTO billing.quota_operations
        (tenant_id, product_id, subscription_id, quota_id, operation_key,
         bucket_start, delta, request_hash, result_used)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, p_operation_key,
         v_bucket, p_amount, p_request_hash, 0)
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
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INTERNAL_ERROR');
        END IF;
        IF v_op.request_hash IS DISTINCT FROM p_request_hash THEN
            RETURN jsonb_build_object('ok', false, 'error', 'IDEMPOTENCY_CONFLICT');
        END IF;
        RETURN jsonb_build_object(
            'ok', true, 'replayed', true, 'used_value', v_op.result_used::TEXT,
            'is_unlimited', v_unlimited, 'limit_value', v_limit::TEXT
        );
    END IF;

    INSERT INTO billing.quota_usage
        (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, v_bucket, 0)
    ON CONFLICT (tenant_id, subscription_id, quota_id, bucket_start) DO NOTHING;

    SELECT u.used_value INTO v_used
    FROM billing.quota_usage AS u
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = v_bucket
    FOR UPDATE;

    IF (v_used::NUMERIC + p_amount::NUMERIC) > 9223372036854775807 THEN
        DELETE FROM billing.quota_operations AS o WHERE o.id = v_op_id;
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_EXCEEDED');
    END IF;
    v_new_used := (v_used::NUMERIC + p_amount::NUMERIC)::BIGINT;

    IF NOT v_unlimited AND v_new_used > v_limit THEN
        DELETE FROM billing.quota_operations AS o WHERE o.id = v_op_id;
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_EXCEEDED');
    END IF;

    UPDATE billing.quota_usage AS u
    SET used_value = v_new_used, updated_at = clock_timestamp()
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = v_bucket;

    UPDATE billing.quota_operations AS o
    SET result_used = v_new_used
    WHERE o.id = v_op_id;

    RETURN jsonb_build_object(
        'ok', true, 'replayed', false, 'used_value', v_new_used::TEXT,
        'is_unlimited', v_unlimited, 'limit_value', v_limit::TEXT,
        'bucket_start', v_bucket::TEXT
    );
END
$function$;
ALTER FUNCTION billing.consume_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.consume_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.consume_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) TO tenant_executor;


CREATE OR REPLACE FUNCTION billing.release_quota(
    p_tenant_id    BIGINT,
    p_product_code TEXT,
    p_quota_code   TEXT,
    p_operation_key UUID,
    p_amount       BIGINT,
    p_request_hash BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_sub        billing.subscriptions%ROWTYPE;
    v_quota      product.quotas%ROWTYPE;
    v_op         billing.quota_operations%ROWTYPE;
    v_op_id      BIGINT;
    v_bucket     DATE;
    v_used       BIGINT;
    v_new_used   BIGINT;
    v_unlimited  BOOLEAN;
    v_limit      BIGINT;
    v_now        TIMESTAMPTZ;
BEGIN
    IF p_tenant_id IS NULL
       OR common.current_tenant_id() IS DISTINCT FROM p_tenant_id
       OR p_operation_key IS NULL
       OR p_amount IS NULL OR p_amount <= 0
       OR p_request_hash IS NULL OR octet_length(p_request_hash) <> 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_now := clock_timestamp();

    SELECT s.* INTO v_sub
    FROM billing.subscriptions AS s
    JOIN tenant.tenants AS t ON t.id = s.tenant_id AND t.status = 'active'
    JOIN product.products AS p ON p.id = s.product_id AND p.code = p_product_code
    WHERE s.tenant_id = p_tenant_id AND s.status = 'open'
    FOR SHARE OF s;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NO_ACTIVE_PERIOD');
    END IF;

    SELECT q.* INTO v_quota
    FROM product.quotas AS q
    WHERE q.product_id = v_sub.product_id AND q.code = p_quota_code;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_NOT_FOUND');
    END IF;
    IF v_quota.meter_type <> 'gauge' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT r.is_unlimited, r.limit_value INTO v_unlimited, v_limit
    FROM billing.resolve_quota(p_tenant_id, p_product_code, p_quota_code, v_now) AS r;

    v_bucket := '1970-01-01'::DATE;

    INSERT INTO billing.quota_operations
        (tenant_id, product_id, subscription_id, quota_id, operation_key,
         bucket_start, delta, request_hash, result_used)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, p_operation_key,
         v_bucket, -p_amount, p_request_hash, 0)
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
        IF NOT FOUND THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INTERNAL_ERROR');
        END IF;
        IF v_op.request_hash IS DISTINCT FROM p_request_hash THEN
            RETURN jsonb_build_object('ok', false, 'error', 'IDEMPOTENCY_CONFLICT');
        END IF;
        RETURN jsonb_build_object(
            'ok', true, 'replayed', true, 'used_value', v_op.result_used::TEXT,
            'is_unlimited', v_unlimited, 'limit_value', v_limit::TEXT
        );
    END IF;

    INSERT INTO billing.quota_usage
        (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id, v_bucket, 0)
    ON CONFLICT (tenant_id, subscription_id, quota_id, bucket_start) DO NOTHING;

    SELECT u.used_value INTO v_used
    FROM billing.quota_usage AS u
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = v_bucket
    FOR UPDATE;

    IF v_used < p_amount THEN
        DELETE FROM billing.quota_operations AS o WHERE o.id = v_op_id;
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_EXCEEDED');
    END IF;
    v_new_used := v_used - p_amount;

    UPDATE billing.quota_usage AS u
    SET used_value = v_new_used, updated_at = clock_timestamp()
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = v_bucket;

    UPDATE billing.quota_operations AS o
    SET result_used = v_new_used
    WHERE o.id = v_op_id;

    RETURN jsonb_build_object(
        'ok', true, 'replayed', false, 'used_value', v_new_used::TEXT,
        'is_unlimited', v_unlimited, 'limit_value', v_limit::TEXT,
        'bucket_start', v_bucket::TEXT
    );
END
$function$;
ALTER FUNCTION billing.release_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION billing.release_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION billing.release_quota(BIGINT, TEXT, TEXT, UUID, BIGINT, BYTEA) TO tenant_executor;
