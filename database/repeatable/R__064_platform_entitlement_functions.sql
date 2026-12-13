-- R__064：平台端订阅权益视图、覆盖签发/撤销与配额对账。
-- 覆盖与对账均要求近期认证、原因和幂等键；覆盖范围最长 90 天，禁止时间重叠。

CREATE OR REPLACE FUNCTION api_platform.get_subscription_entitlements(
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
    v_auth       JSONB;
    v_sub        billing.subscriptions%ROWTYPE;
    v_product    product.products%ROWTYPE;
    v_period     billing.subscription_periods%ROWTYPE;
    v_version_id BIGINT;
    v_now        TIMESTAMPTZ;
    v_features   JSONB;
    v_quotas     JSONB;
    v_overrides  JSONB;
    v_plan       JSONB;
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
    IF FOUND THEN
        v_version_id := v_period.plan_version_id;
        SELECT jsonb_build_object(
            'id', pv.id::TEXT, 'plan_id', pv.plan_id::TEXT,
            'plan_name', pl.name, 'version_no', pv.version_no,
            'status', pv.status, 'currency', pv.currency,
            'price_amount', pv.price_amount::TEXT,
            'duration_days', pv.duration_days, 'trial_days', pv.trial_days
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
            'description', f.description,
            'feature_status', f.status,
            'plan_enabled', COALESCE(pf.is_enabled, FALSE),
            'override_enabled', fo.is_enabled,
            'effective_enabled', COALESCE(fo.is_enabled, pf.is_enabled, FALSE),
            'source', CASE WHEN fo.is_enabled IS NOT NULL THEN 'override'
                           WHEN pf.is_enabled IS NOT NULL THEN 'plan'
                           ELSE 'default' END,
            'override_starts_at', fo.starts_at,
            'override_ends_at', fo.ends_at
        ) ORDER BY f.id
    ), '[]'::JSONB) INTO v_features
    FROM product.features AS f
    LEFT JOIN product.plan_features AS pf
        ON pf.plan_version_id = v_version_id AND pf.feature_id = f.id
    LEFT JOIN LATERAL (
        SELECT fo0.is_enabled, fo0.starts_at, fo0.ends_at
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
            'description', q.description,
            'unit', q.unit,
            'meter_type', q.meter_type,
            'quota_status', q.status,
            'plan_limit_value', pq.limit_value::TEXT,
            'plan_is_unlimited', pq.is_unlimited,
            'override_limit_value', qo.limit_value::TEXT,
            'override_is_unlimited', qo.is_unlimited,
            'effective_limit_value',
                CASE WHEN COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE)
                     THEN NULL
                     ELSE COALESCE(qo.limit_value, pq.limit_value, 0)::TEXT END,
            'effective_is_unlimited', COALESCE(qo.is_unlimited, pq.is_unlimited, FALSE),
            'source', CASE WHEN qo.is_unlimited IS NOT NULL THEN 'override'
                           WHEN pq.is_unlimited IS NOT NULL THEN 'plan'
                           ELSE 'default' END,
            'override_starts_at', qo.starts_at,
            'override_ends_at', qo.ends_at,
            'used_value', COALESCE(u.used_value, 0)::TEXT,
            'bucket_start', u.bucket_start
        ) ORDER BY q.id
    ), '[]'::JSONB) INTO v_quotas
    FROM product.quotas AS q
    LEFT JOIN product.plan_quotas AS pq
        ON pq.plan_version_id = v_version_id AND pq.quota_id = q.id
    LEFT JOIN LATERAL (
        SELECT qo0.is_unlimited, qo0.limit_value, qo0.starts_at, qo0.ends_at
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

    SELECT COALESCE(jsonb_agg(item ORDER BY starts_at DESC, id DESC), '[]'::JSONB)
    INTO v_overrides
    FROM (
        SELECT fo.id::TEXT AS id, 'feature'::TEXT AS kind,
               fo.feature_id::TEXT AS target_id, f.code, f.name,
               fo.is_enabled, NULL::BIGINT AS limit_value, FALSE AS is_unlimited,
               fo.starts_at, fo.ends_at, fo.reason, fo.revoked_at, fo.created_at
        FROM billing.feature_overrides AS fo
        JOIN product.features AS f ON f.id = fo.feature_id
        WHERE fo.subscription_id = v_sub.id
        UNION ALL
        SELECT qo.id::TEXT, 'quota'::TEXT, qo.quota_id::TEXT, q.code, q.name,
               NULL::BOOLEAN, qo.limit_value, qo.is_unlimited,
               qo.starts_at, qo.ends_at, qo.reason, qo.revoked_at, qo.created_at
        FROM billing.quota_overrides AS qo
        JOIN product.quotas AS q ON q.id = qo.quota_id
        WHERE qo.subscription_id = v_sub.id
    ) AS item;

    RETURN jsonb_build_object(
        'ok', true,
        'subscription', jsonb_build_object(
            'id', v_sub.id::TEXT, 'tenant_id', v_sub.tenant_id::TEXT,
            'product_id', v_sub.product_id::TEXT,
            'product_code', v_product.code, 'product_name', v_product.name,
            'status', v_sub.status,
            'effective_status', billing.effective_status(v_sub.status, v_sub.id, v_now),
            'version', v_sub.version
        ),
        'plan_version', v_plan,
        'features', v_features,
        'quotas', v_quotas,
        'overrides', v_overrides
    );
END
$function$;
ALTER FUNCTION api_platform.get_subscription_entitlements(BYTEA, UUID, BIGINT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_subscription_entitlements(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_subscription_entitlements(BYTEA, UUID, BIGINT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_entitlement_override(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_kind              TEXT,
    p_target_id         BIGINT,
    p_is_enabled        BOOLEAN,
    p_limit_value       BIGINT,
    p_is_unlimited      BOOLEAN,
    p_starts_at         TIMESTAMPTZ,
    p_ends_at           TIMESTAMPTZ,
    p_reason            TEXT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA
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
    v_feature    product.features%ROWTYPE;
    v_quota      product.quotas%ROWTYPE;
    v_override_id BIGINT;
    v_tenant_id  BIGINT;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:override');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0
       OR p_kind IS NULL OR p_kind NOT IN ('feature', 'quota')
       OR p_target_id IS NULL OR p_target_id <= 0
       OR p_starts_at IS NULL OR p_ends_at IS NULL OR p_ends_at <= p_starts_at
       OR p_ends_at > p_starts_at + interval '90 days'
       OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 300 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'create_entitlement_override',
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

    IF p_kind = 'feature' THEN
        IF p_is_enabled IS NULL THEN
            RETURN billing.fail_management_request(v_request_id, 'INVALID_ARGUMENT');
        END IF;
        SELECT f.* INTO v_feature FROM product.features AS f
        WHERE f.id = p_target_id AND f.product_id = v_sub.product_id;
        IF NOT FOUND THEN
            RETURN billing.fail_management_request(v_request_id, 'FEATURE_NOT_FOUND');
        END IF;
        BEGIN
            INSERT INTO billing.feature_overrides
                (tenant_id, product_id, subscription_id, feature_id, is_enabled,
                 starts_at, ends_at, reason, created_by)
            VALUES
                (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_feature.id,
                 p_is_enabled, p_starts_at, p_ends_at, btrim(p_reason),
                 (v_auth->>'user_id')::BIGINT)
            RETURNING id INTO v_override_id;
        EXCEPTION
            WHEN exclusion_violation THEN
                RETURN billing.fail_management_request(v_request_id, 'OVERRIDE_OVERLAP');
        END;
    ELSE
        IF p_is_unlimited IS NULL
           OR (p_is_unlimited AND p_limit_value IS NOT NULL)
           OR (NOT p_is_unlimited AND (p_limit_value IS NULL OR p_limit_value < 0)) THEN
            RETURN billing.fail_management_request(v_request_id, 'INVALID_ARGUMENT');
        END IF;
        SELECT q.* INTO v_quota FROM product.quotas AS q
        WHERE q.id = p_target_id AND q.product_id = v_sub.product_id;
        IF NOT FOUND THEN
            RETURN billing.fail_management_request(v_request_id, 'QUOTA_NOT_FOUND');
        END IF;
        BEGIN
            INSERT INTO billing.quota_overrides
                (tenant_id, product_id, subscription_id, quota_id, limit_value,
                 is_unlimited, starts_at, ends_at, reason, created_by)
            VALUES
                (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id,
                 p_limit_value, p_is_unlimited, p_starts_at, p_ends_at,
                 btrim(p_reason), (v_auth->>'user_id')::BIGINT)
            RETURNING id INTO v_override_id;
        EXCEPTION
            WHEN exclusion_violation THEN
                RETURN billing.fail_management_request(v_request_id, 'OVERRIDE_OVERLAP');
        END;
    END IF;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id,
        'billing.subscription.override_create',
        (v_auth->>'user_id')::BIGINT, p_request_id, NULL,
        jsonb_build_object(
            'kind', p_kind, 'target_id', p_target_id::TEXT,
            'is_enabled', p_is_enabled, 'limit_value', p_limit_value,
            'is_unlimited', p_is_unlimited, 'starts_at', p_starts_at,
            'ends_at', p_ends_at, 'reason', btrim(p_reason)
        ), btrim(p_reason));

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'kind', p_kind, 'override_id', v_override_id::TEXT
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.create_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, BOOLEAN, BIGINT, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, UUID, BYTEA)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, BOOLEAN, BIGINT, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, UUID, BYTEA)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, BOOLEAN, BIGINT, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, UUID, BYTEA)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.revoke_entitlement_override(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_kind              TEXT,
    p_override_id       BIGINT,
    p_reason            TEXT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA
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
    v_result     JSONB;
    v_revoked    TIMESTAMPTZ;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:override');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0
       OR p_override_id IS NULL OR p_override_id <= 0
       OR p_kind IS NULL OR p_kind NOT IN ('feature', 'quota') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'revoke_entitlement_override',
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

    IF p_kind = 'feature' THEN
        UPDATE billing.feature_overrides AS fo
        SET revoked_at = clock_timestamp(), revoked_by = (v_auth->>'user_id')::BIGINT
        WHERE fo.id = p_override_id AND fo.subscription_id = p_subscription_id
          AND fo.revoked_at IS NULL
        RETURNING fo.revoked_at INTO v_revoked;
    ELSE
        UPDATE billing.quota_overrides AS qo
        SET revoked_at = clock_timestamp(), revoked_by = (v_auth->>'user_id')::BIGINT
        WHERE qo.id = p_override_id AND qo.subscription_id = p_subscription_id
          AND qo.revoked_at IS NULL
        RETURNING qo.revoked_at INTO v_revoked;
    END IF;
    IF v_revoked IS NULL THEN
        RETURN billing.fail_management_request(v_request_id, 'STATE_CONFLICT');
    END IF;

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id,
        'billing.subscription.override_revoke',
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('kind', p_kind, 'override_id', p_override_id::TEXT),
        jsonb_build_object('revoked_at', v_revoked), p_reason);

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'kind', p_kind, 'override_id', p_override_id::TEXT
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.revoke_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, TEXT, UUID, BYTEA)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.revoke_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, TEXT, UUID, BYTEA)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.revoke_entitlement_override(BYTEA, UUID, BIGINT, TEXT, BIGINT, TEXT, UUID, BYTEA)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.reconcile_quota_usage(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_subscription_id   BIGINT,
    p_quota_id          BIGINT,
    p_used_value        BIGINT,
    p_reason            TEXT,
    p_idempotency_key   UUID,
    p_request_hash      BYTEA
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
    v_quota      product.quotas%ROWTYPE;
    v_tenant_id  BIGINT;
    v_before     BIGINT;
    v_result     JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:subscription:reconcile');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_subscription_id IS NULL OR p_subscription_id <= 0
       OR p_quota_id IS NULL OR p_quota_id <= 0
       OR p_used_value IS NULL OR p_used_value < 0
       OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 300 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    SELECT s.tenant_id INTO v_tenant_id
    FROM billing.subscriptions AS s WHERE s.id = p_subscription_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SUBSCRIPTION_NOT_FOUND');
    END IF;

    v_idem := billing.begin_management_request(
        (v_auth->>'user_id')::BIGINT, 'reconcile_quota_usage',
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

    SELECT q.* INTO v_quota FROM product.quotas AS q
    WHERE q.id = p_quota_id AND q.product_id = v_sub.product_id;
    IF NOT FOUND THEN
        RETURN billing.fail_management_request(v_request_id, 'QUOTA_NOT_FOUND');
    END IF;
    IF v_quota.meter_type <> 'gauge' THEN
        RETURN billing.fail_management_request(v_request_id, 'INVALID_ARGUMENT');
    END IF;

    SELECT u.used_value INTO v_before
    FROM billing.quota_usage AS u
    WHERE u.tenant_id = v_sub.tenant_id
      AND u.subscription_id = v_sub.id
      AND u.quota_id = v_quota.id
      AND u.bucket_start = '1970-01-01'::DATE;

    INSERT INTO billing.quota_usage
        (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
    VALUES
        (v_sub.tenant_id, v_sub.product_id, v_sub.id, v_quota.id,
         '1970-01-01'::DATE, p_used_value)
    ON CONFLICT (tenant_id, subscription_id, quota_id, bucket_start)
    DO UPDATE SET used_value = EXCLUDED.used_value, updated_at = clock_timestamp();

    PERFORM billing.write_subscription_event(
        v_sub.tenant_id, v_sub.product_id, v_sub.id,
        'billing.subscription.quota_reconcile',
        (v_auth->>'user_id')::BIGINT, p_request_id,
        jsonb_build_object('quota_id', v_quota.id::TEXT, 'used_value', v_before),
        jsonb_build_object('quota_id', v_quota.id::TEXT, 'used_value', p_used_value),
        btrim(p_reason));

    v_result := jsonb_build_object(
        'ok', true, 'subscription_id', v_sub.id::TEXT,
        'quota_id', v_quota.id::TEXT, 'used_value', p_used_value::TEXT
    );
    PERFORM billing.finish_management_request(v_request_id, v_result);
    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.reconcile_quota_usage(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.reconcile_quota_usage(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.reconcile_quota_usage(BYTEA, UUID, BIGINT, BIGINT, BIGINT, TEXT, UUID, BYTEA)
    TO platform_api;
