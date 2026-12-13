-- R__071：租户端订阅、权益与配额用量只读接口（文档 05 第 5.6 节）。
-- 所有入口重新验证租户成员身份和 tenant RBAC 权限；不暴露覆盖授权人、原因或平台报价策略。

GRANT EXECUTE ON FUNCTION billing.effective_status(TEXT, BIGINT, TIMESTAMPTZ) TO tenant_executor;

CREATE OR REPLACE FUNCTION api_tenant.list_subscriptions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0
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
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:subscription:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_now := clock_timestamp();

    SELECT count(*) INTO v_total
    FROM billing.subscriptions AS s WHERE s.tenant_id = p_tenant_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id::TEXT,
            'product_id', s.product_id::TEXT,
            'product_code', p.code,
            'product_name', p.name,
            'status', s.status,
            'effective_status', billing.effective_status(s.status, s.id, v_now),
            'trial_used_at', s.trial_used_at,
            'current_period', (
                SELECT jsonb_build_object(
                    'id', sp.id::TEXT,
                    'plan_name', pl.name,
                    'version_no', pv.version_no,
                    'period_type', sp.period_type,
                    'status', sp.status,
                    'starts_at', sp.starts_at,
                    'ends_at', sp.ends_at
                )
                FROM billing.subscription_periods AS sp
                JOIN product.plan_versions AS pv ON pv.id = sp.plan_version_id
                JOIN product.plans AS pl ON pl.id = pv.plan_id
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
        ORDER BY s0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS s
    JOIN product.products AS p ON p.id = s.product_id;

    RETURN jsonb_build_object(
        'ok', true, 'subscriptions', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_tenant.list_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_subscriptions(BYTEA, UUID, BIGINT, INTEGER, INTEGER) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.get_entitlements(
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
    v_auth      JSONB;
    v_sub       billing.subscriptions%ROWTYPE;
    v_product   product.products%ROWTYPE;
    v_period    billing.subscription_periods%ROWTYPE;
    v_version_id BIGINT;
    v_now       TIMESTAMPTZ;
    v_items     JSONB := '[]'::JSONB;
    v_features  JSONB;
    v_quotas    JSONB;
    v_plan      JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:subscription:usage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_now := clock_timestamp();

    FOR v_sub IN
        SELECT s.* FROM billing.subscriptions AS s
        WHERE s.tenant_id = p_tenant_id
        ORDER BY s.id
    LOOP
        SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_sub.product_id;

        SELECT sp.* INTO v_period
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = v_sub.id
          AND sp.status = 'valid'
          AND sp.starts_at <= v_now
          AND v_now < sp.ends_at
        ORDER BY sp.starts_at DESC
        LIMIT 1;
        IF NOT FOUND THEN
            SELECT sp.* INTO v_period
            FROM billing.subscription_periods AS sp
            WHERE sp.subscription_id = v_sub.id AND sp.status = 'valid'
            ORDER BY sp.starts_at DESC
            LIMIT 1;
        END IF;

        v_version_id := NULL;
        v_plan := NULL;
        IF FOUND THEN
            v_version_id := v_period.plan_version_id;
            SELECT jsonb_build_object(
                'id', pv.id::TEXT,
                'plan_name', pl.name,
                'version_no', pv.version_no,
                'status', pv.status,
                'duration_days', pv.duration_days,
                'trial_days', pv.trial_days
            ) INTO v_plan
            FROM product.plan_versions AS pv
            JOIN product.plans AS pl ON pl.id = pv.plan_id
            WHERE pv.id = v_version_id;
        END IF;

        SELECT COALESCE(jsonb_agg(
            jsonb_build_object(
                'feature_id', f.id::TEXT,
                'code', f.code,
                'name', f.name,
                'effective_enabled', COALESCE(fo.is_enabled, pf.is_enabled, FALSE),
                'source', CASE WHEN fo.is_enabled IS NOT NULL THEN 'override'
                               WHEN pf.is_enabled IS NOT NULL THEN 'plan'
                               ELSE 'default' END
            ) ORDER BY f.id
        ), '[]'::JSONB) INTO v_features
        FROM product.features AS f
        LEFT JOIN product.plan_features AS pf
            ON pf.plan_version_id = v_version_id AND pf.feature_id = f.id
        LEFT JOIN LATERAL (
            SELECT fo0.is_enabled
            FROM billing.feature_overrides AS fo0
            WHERE fo0.subscription_id = v_sub.id
              AND fo0.feature_id = f.id
              AND fo0.revoked_at IS NULL
              AND fo0.starts_at <= v_now
              AND v_now < fo0.ends_at
            ORDER BY fo0.starts_at DESC
            LIMIT 1
        ) AS fo ON TRUE
        WHERE f.product_id = v_sub.product_id;

        SELECT COALESCE(jsonb_agg(
            jsonb_build_object(
                'quota_id', q.id::TEXT,
                'code', q.code,
                'name', q.name,
                'unit', q.unit,
                'meter_type', q.meter_type,
                'effective_limit_value',
                    CASE WHEN COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE)
                         THEN NULL
                         ELSE COALESCE(qo.limit_value, pq.limit_value, 0)::TEXT END,
                'effective_is_unlimited', COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE),
                'used_value', COALESCE(u.used_value, 0)::TEXT,
                'bucket_start', u.bucket_start
            ) ORDER BY q.id
        ), '[]'::JSONB) INTO v_quotas
        FROM product.quotas AS q
        LEFT JOIN product.plan_quotas AS pq
            ON pq.plan_version_id = v_version_id AND pq.quota_id = q.id
        LEFT JOIN LATERAL (
            SELECT qo0.is_unlimited, qo0.limit_value
            FROM billing.quota_overrides AS qo0
            WHERE qo0.subscription_id = v_sub.id
              AND qo0.quota_id = q.id
              AND qo0.revoked_at IS NULL
              AND qo0.starts_at <= v_now
              AND v_now < qo0.ends_at
            ORDER BY qo0.starts_at DESC
            LIMIT 1
        ) AS qo ON TRUE
        LEFT JOIN billing.quota_usage AS u
            ON u.tenant_id = v_sub.tenant_id
           AND u.subscription_id = v_sub.id
           AND u.quota_id = q.id
           AND u.bucket_start = CASE q.meter_type
                   WHEN 'gauge' THEN '1970-01-01'::DATE
                   ELSE (date_trunc('month', v_now AT TIME ZONE 'UTC'))::DATE END
        WHERE q.product_id = v_sub.product_id;

        v_items := v_items || jsonb_build_array(jsonb_build_object(
            'subscription', jsonb_build_object(
                'id', v_sub.id::TEXT,
                'product_id', v_sub.product_id::TEXT,
                'product_code', v_product.code,
                'product_name', v_product.name,
                'status', v_sub.status,
                'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now),
                'trial_used_at', v_sub.trial_used_at
            ),
            'plan_version', v_plan,
            'features', v_features,
            'quotas', v_quotas
        ));
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'subscriptions', v_items);
END
$function$;
ALTER FUNCTION api_tenant.get_entitlements(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_entitlements(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_entitlements(BYTEA, UUID, BIGINT) TO tenant_api;


CREATE OR REPLACE FUNCTION api_tenant.get_quota_usage(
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
        p_access_token_hash, p_tenant_id, 'tenant:subscription:usage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'quota_id', q.id::TEXT,
            'product_code', p.code,
            'product_name', p.name,
            'quota_code', q.code,
            'quota_name', q.name,
            'unit', q.unit,
            'meter_type', q.meter_type,
            'bucket_start', u.bucket_start,
            'used_value', u.used_value::TEXT,
            'updated_at', u.updated_at
        ) ORDER BY p.id, q.id, u.bucket_start
    ), '[]'::JSONB) INTO v_items
    FROM billing.quota_usage AS u
    JOIN product.products AS p ON p.id = u.product_id
    JOIN product.quotas AS q ON q.id = u.quota_id
    WHERE u.tenant_id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.get_quota_usage(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_quota_usage(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_quota_usage(BYTEA, UUID, BIGINT) TO tenant_api;
