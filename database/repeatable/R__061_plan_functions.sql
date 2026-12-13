-- R__061：套餐、不可变套餐版本与版本权益函数（文档 05 第 5.2/5.6 节）。
-- 草稿版本可编辑权益；发布后价格、周期和权益行不可修改，只能退休。

CREATE OR REPLACE FUNCTION api_platform.list_plans(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT DEFAULT NULL,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL,
    p_keyword           TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_items   JSONB;
    v_total   BIGINT;
    v_keyword TEXT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('draft', 'active', 'retired') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF p_product_id IS NOT NULL AND p_product_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_keyword := NULLIF(btrim(p_keyword), '');

    SELECT count(*) INTO v_total
    FROM product.plans AS pl
    WHERE (p_product_id IS NULL OR pl.product_id = p_product_id)
      AND (p_status IS NULL OR pl.status = p_status)
      AND (v_keyword IS NULL
           OR pl.code ILIKE '%' || v_keyword || '%'
           OR pl.name ILIKE '%' || v_keyword || '%');

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', pl.id::TEXT,
            'product_id', pl.product_id::TEXT,
            'product_code', p.code,
            'product_name', p.name,
            'code', pl.code,
            'name', pl.name,
            'description', pl.description,
            'status', pl.status,
            'version', pl.version,
            'created_at', pl.created_at,
            'updated_at', pl.updated_at,
            'version_count', (
                SELECT count(*) FROM product.plan_versions AS v WHERE v.plan_id = pl.id
            ),
            'published_version_no', (
                SELECT max(v.version_no) FROM product.plan_versions AS v
                WHERE v.plan_id = pl.id AND v.status IN ('published', 'retired')
            )
        ) ORDER BY pl.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT pl0.* FROM product.plans AS pl0
        WHERE (p_product_id IS NULL OR pl0.product_id = p_product_id)
          AND (p_status IS NULL OR pl0.status = p_status)
          AND (v_keyword IS NULL
               OR pl0.code ILIKE '%' || v_keyword || '%'
               OR pl0.name ILIKE '%' || v_keyword || '%')
        ORDER BY pl0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS pl
    JOIN product.products AS p ON p.id = pl.product_id;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_plans(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_plans(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_plans(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_plan(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_description       TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_product product.products%ROWTYPE;
    v_id   BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0
       OR p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{0,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT p.* INTO v_product FROM product.products AS p
    WHERE p.id = p_product_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRODUCT_NOT_FOUND');
    END IF;
    IF v_product.status = 'retired' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM product.plans AS pl
        WHERE pl.product_id = p_product_id AND pl.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO product.plans (product_id, code, name, description, created_by, updated_by)
    VALUES (p_product_id, p_code, btrim(p_name), p_description,
            (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.create', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan', v_id::TEXT, NULL,
        jsonb_build_object('product_id', p_product_id::TEXT, 'code', p_code,
                           'name', btrim(p_name), 'status', 'draft'),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_plan(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_id           BIGINT,
    p_name              TEXT,
    p_description       TEXT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_plan product.plans%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_id IS NULL OR p_plan_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = p_plan_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_NOT_FOUND');
    END IF;
    IF v_plan.status = 'retired' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_plan.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE product.plans AS pl
    SET name = btrim(p_name), description = p_description,
        version = pl.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE pl.id = p_plan_id
    RETURNING pl.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.update', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan', p_plan_id::TEXT,
        jsonb_build_object('name', v_plan.name, 'description', v_plan.description),
        jsonb_build_object('name', btrim(p_name), 'description', p_description),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_id', p_plan_id::TEXT, 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.update_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_plan(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.activate_plan(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_plan product.plans%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_id IS NULL OR p_plan_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = p_plan_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_NOT_FOUND');
    END IF;
    IF v_plan.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_plan.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.plans AS pl
    SET status = 'active', version = pl.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE pl.id = p_plan_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.activate', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan', p_plan_id::TEXT,
        jsonb_build_object('status', 'draft'),
        jsonb_build_object('status', 'active'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_id', p_plan_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.activate_plan(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.activate_plan(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.activate_plan(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.retire_plan(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_plan product.plans%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:retire');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_id IS NULL OR p_plan_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = p_plan_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_NOT_FOUND');
    END IF;
    IF v_plan.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_plan.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.plans AS pl
    SET status = 'retired', version = pl.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE pl.id = p_plan_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.retire', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan', p_plan_id::TEXT,
        jsonb_build_object('status', 'active'),
        jsonb_build_object('status', 'retired'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_id', p_plan_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.retire_plan(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.retire_plan(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.retire_plan(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_plan_versions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_id           BIGINT,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_plan product.plans%ROWTYPE;
    v_items JSONB;
    v_total BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_id IS NULL OR p_plan_id <= 0
       OR p_limit IS NULL OR p_limit < 1 OR p_limit > 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = p_plan_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_NOT_FOUND');
    END IF;

    SELECT count(*) INTO v_total
    FROM product.plan_versions AS v WHERE v.plan_id = p_plan_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', v.id::TEXT,
            'product_id', v.product_id::TEXT,
            'plan_id', v.plan_id::TEXT,
            'version_no', v.version_no,
            'status', v.status,
            'currency', v.currency,
            'price_amount', v.price_amount::TEXT,
            'duration_days', v.duration_days,
            'trial_days', v.trial_days,
            'published_at', v.published_at,
            'version', v.version,
            'created_at', v.created_at,
            'updated_at', v.updated_at
        ) ORDER BY v.version_no DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT v0.* FROM product.plan_versions AS v0
        WHERE v0.plan_id = p_plan_id
        ORDER BY v0.version_no DESC
        LIMIT p_limit OFFSET p_offset
    ) AS v;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_plan_versions(BYTEA, UUID, BIGINT, INTEGER, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_plan_versions(BYTEA, UUID, BIGINT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_plan_versions(BYTEA, UUID, BIGINT, INTEGER, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_plan_version(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_id           BIGINT,
    p_currency          TEXT,
    p_price_amount      TEXT,
    p_duration_days     INTEGER,
    p_trial_days        INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_plan    product.plans%ROWTYPE;
    v_product product.products%ROWTYPE;
    v_id      BIGINT;
    v_no      INTEGER;
    v_price   NUMERIC(18, 4);
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_id IS NULL OR p_plan_id <= 0
       OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$'
       OR p_price_amount IS NULL OR p_price_amount !~ '^[0-9]{1,14}(\.[0-9]{1,4})?$'
       OR p_duration_days IS NULL OR p_duration_days NOT BETWEEN 1 AND 3660
       OR p_trial_days IS NULL OR p_trial_days NOT BETWEEN 0 AND 90 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_price := p_price_amount::NUMERIC(18, 4);

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = p_plan_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_NOT_FOUND');
    END IF;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_plan.product_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRODUCT_NOT_FOUND');
    END IF;
    IF v_plan.status = 'retired' OR v_product.status = 'retired' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    SELECT COALESCE(max(v.version_no), 0) + 1 INTO v_no
    FROM product.plan_versions AS v WHERE v.plan_id = p_plan_id;

    INSERT INTO product.plan_versions
        (product_id, plan_id, version_no, currency, price_amount, duration_days,
         trial_days, created_by)
    VALUES
        (v_plan.product_id, p_plan_id, v_no, p_currency, v_price, p_duration_days,
         p_trial_days, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.version_create', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan_version', v_id::TEXT, NULL,
        jsonb_build_object('plan_id', p_plan_id::TEXT, 'version_no', v_no,
                           'currency', p_currency, 'price_amount', p_price_amount,
                           'duration_days', p_duration_days, 'trial_days', p_trial_days,
                           'status', 'draft'),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_version_id', v_id::TEXT,
                              'version_no', v_no, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_plan_version(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_plan_version(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_plan_version(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.get_plan_version(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_version_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_version product.plan_versions%ROWTYPE;
    v_plan    product.plans%ROWTYPE;
    v_product product.products%ROWTYPE;
    v_features JSONB;
    v_quotas   JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_version_id IS NULL OR p_plan_version_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT v.* INTO v_version FROM product.plan_versions AS v WHERE v.id = p_plan_version_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_VERSION_NOT_FOUND');
    END IF;
    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_version.product_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'feature_id', pf.feature_id::TEXT,
            'code', f.code,
            'name', f.name,
            'description', f.description,
            'is_enabled', pf.is_enabled,
            'feature_status', f.status
        ) ORDER BY f.id
    ), '[]'::JSONB) INTO v_features
    FROM product.plan_features AS pf
    JOIN product.features AS f ON f.id = pf.feature_id
    WHERE pf.plan_version_id = p_plan_version_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'quota_id', pq.quota_id::TEXT,
            'code', q.code,
            'name', q.name,
            'unit', q.unit,
            'meter_type', q.meter_type,
            'description', q.description,
            'limit_value', pq.limit_value::TEXT,
            'is_unlimited', pq.is_unlimited,
            'quota_status', q.status
        ) ORDER BY q.id
    ), '[]'::JSONB) INTO v_quotas
    FROM product.plan_quotas AS pq
    JOIN product.quotas AS q ON q.id = pq.quota_id
    WHERE pq.plan_version_id = p_plan_version_id;

    RETURN jsonb_build_object(
        'ok', true,
        'version', jsonb_build_object(
            'id', v_version.id::TEXT,
            'product_id', v_version.product_id::TEXT,
            'plan_id', v_version.plan_id::TEXT,
            'version_no', v_version.version_no,
            'status', v_version.status,
            'currency', v_version.currency,
            'price_amount', v_version.price_amount::TEXT,
            'duration_days', v_version.duration_days,
            'trial_days', v_version.trial_days,
            'published_at', v_version.published_at,
            'version', v_version.version,
            'created_at', v_version.created_at,
            'updated_at', v_version.updated_at
        ),
        'plan', jsonb_build_object('id', v_plan.id::TEXT, 'code', v_plan.code, 'name', v_plan.name),
        'product', jsonb_build_object('id', v_product.id::TEXT, 'code', v_product.code, 'name', v_product.name),
        'features', v_features,
        'quotas', v_quotas
    );
END
$function$;
ALTER FUNCTION api_platform.get_plan_version(BYTEA, UUID, BIGINT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_plan_version(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_plan_version(BYTEA, UUID, BIGINT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.replace_plan_entitlements(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_version_id   BIGINT,
    p_features          JSONB,
    p_quotas            JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_version   product.plan_versions%ROWTYPE;
    v_features  JSONB := COALESCE(p_features, '[]'::JSONB);
    v_quotas    JSONB := COALESCE(p_quotas, '[]'::JSONB);
    v_item      JSONB;
    v_text      TEXT;
    v_feature_id BIGINT;
    v_quota_id  BIGINT;
    v_limit     BIGINT;
    v_unlimited BOOLEAN;
    v_new_version INTEGER;
    v_feature_count INTEGER;
    v_quota_count INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_version IS NULL OR p_version < 1
       OR jsonb_typeof(v_features) <> 'array'
       OR jsonb_typeof(v_quotas) <> 'array' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT v.* INTO v_version FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_VERSION_NOT_FOUND');
    END IF;
    IF v_version.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_version.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_IMMUTABLE');
    END IF;

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_features) AS e
        GROUP BY e.value->>'feature_id' HAVING count(*) > 1
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_quotas) AS e
        GROUP BY e.value->>'quota_id' HAVING count(*) > 1
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(v_features) AS e LOOP
        IF jsonb_typeof(v_item) <> 'object' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_text := v_item->>'feature_id';
        IF v_text IS NULL OR v_text !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_feature_id := v_text::BIGINT;
        IF NOT EXISTS (
            SELECT 1 FROM product.features AS f
            WHERE f.id = v_feature_id AND f.product_id = v_version.product_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF v_item ? 'is_enabled' AND jsonb_typeof(v_item->'is_enabled') <> 'boolean' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    END LOOP;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(v_quotas) AS e LOOP
        IF jsonb_typeof(v_item) <> 'object' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_text := v_item->>'quota_id';
        IF v_text IS NULL OR v_text !~ '^[1-9][0-9]*$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_quota_id := v_text::BIGINT;
        IF NOT EXISTS (
            SELECT 1 FROM product.quotas AS q
            WHERE q.id = v_quota_id AND q.product_id = v_version.product_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF v_item ? 'is_unlimited' AND jsonb_typeof(v_item->'is_unlimited') <> 'boolean' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_unlimited := COALESCE((v_item->>'is_unlimited')::BOOLEAN, FALSE);
        IF v_unlimited THEN
            IF v_item ? 'limit_value' AND v_item->>'limit_value' IS NOT NULL THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
        ELSE
            v_text := v_item->>'limit_value';
            IF v_text IS NULL OR v_text !~ '^[0-9]{1,18}$' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            v_limit := v_text::BIGINT;
        END IF;
    END LOOP;

    DELETE FROM product.plan_features AS pf WHERE pf.plan_version_id = p_plan_version_id;
    INSERT INTO product.plan_features (product_id, plan_version_id, feature_id, is_enabled)
    SELECT v_version.product_id, p_plan_version_id,
           (e.value->>'feature_id')::BIGINT,
           COALESCE((e.value->>'is_enabled')::BOOLEAN, TRUE)
    FROM jsonb_array_elements(v_features) AS e;

    DELETE FROM product.plan_quotas AS pq WHERE pq.plan_version_id = p_plan_version_id;
    INSERT INTO product.plan_quotas (product_id, plan_version_id, quota_id, limit_value, is_unlimited)
    SELECT v_version.product_id, p_plan_version_id,
           (e.value->>'quota_id')::BIGINT,
           CASE WHEN COALESCE((e.value->>'is_unlimited')::BOOLEAN, FALSE)
                THEN NULL ELSE (e.value->>'limit_value')::BIGINT END,
           COALESCE((e.value->>'is_unlimited')::BOOLEAN, FALSE)
    FROM jsonb_array_elements(v_quotas) AS e;

    SELECT count(*) INTO v_feature_count
    FROM product.plan_features AS pf WHERE pf.plan_version_id = p_plan_version_id;
    SELECT count(*) INTO v_quota_count
    FROM product.plan_quotas AS pq WHERE pq.plan_version_id = p_plan_version_id;

    UPDATE product.plan_versions AS v
    SET version = v.version + 1
    WHERE v.id = p_plan_version_id
    RETURNING v.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.entitlements_update', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan_version', p_plan_version_id::TEXT,
        NULL,
        jsonb_build_object('feature_count', v_feature_count, 'quota_count', v_quota_count),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'plan_version_id', p_plan_version_id::TEXT,
                              'version', v_new_version,
                              'feature_count', v_feature_count,
                              'quota_count', v_quota_count);
END
$function$;
ALTER FUNCTION api_platform.replace_plan_entitlements(BYTEA, UUID, BIGINT, JSONB, JSONB, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.replace_plan_entitlements(BYTEA, UUID, BIGINT, JSONB, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.replace_plan_entitlements(BYTEA, UUID, BIGINT, JSONB, JSONB, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.publish_plan_version(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_version_id   BIGINT,
    p_version           INTEGER,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_version product.plan_versions%ROWTYPE;
    v_plan    product.plans%ROWTYPE;
    v_product product.products%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:publish');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT v.* INTO v_version FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_VERSION_NOT_FOUND');
    END IF;
    IF v_version.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_version.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_IMMUTABLE');
    END IF;

    SELECT pl.* INTO v_plan FROM product.plans AS pl WHERE pl.id = v_version.plan_id;
    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = v_version.product_id;
    IF v_plan.status <> 'active' OR v_product.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRECONDITION_FAILED');
    END IF;
    IF EXISTS (
        SELECT 1 FROM product.plan_features AS pf
        JOIN product.features AS f ON f.id = pf.feature_id
        WHERE pf.plan_version_id = p_plan_version_id AND f.status <> 'active'
    ) OR EXISTS (
        SELECT 1 FROM product.plan_quotas AS pq
        JOIN product.quotas AS q ON q.id = pq.quota_id
        WHERE pq.plan_version_id = p_plan_version_id AND q.status <> 'active'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRECONDITION_FAILED');
    END IF;

    UPDATE product.plan_versions AS v
    SET status = 'published',
        published_at = clock_timestamp(),
        version = v.version + 1
    WHERE v.id = p_plan_version_id
    RETURNING v.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.publish', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan_version', p_plan_version_id::TEXT,
        jsonb_build_object('status', 'draft'),
        jsonb_build_object('status', 'published', 'version_no', v_version.version_no,
                           'price_amount', v_version.price_amount::TEXT,
                           'duration_days', v_version.duration_days,
                           'trial_days', v_version.trial_days),
        jsonb_build_object('reason', p_reason)
    );

    RETURN jsonb_build_object('ok', true, 'plan_version_id', p_plan_version_id::TEXT,
                              'status', 'published', 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.publish_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.publish_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.publish_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.retire_plan_version(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_plan_version_id   BIGINT,
    p_version           INTEGER,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_version product.plan_versions%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:plan:retire');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_plan_version_id IS NULL OR p_plan_version_id <= 0
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM auth.sessions AS s
        WHERE s.id = (v_auth->>'session_id')::BIGINT
          AND s.authenticated_at >= clock_timestamp() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT v.* INTO v_version FROM product.plan_versions AS v
    WHERE v.id = p_plan_version_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PLAN_VERSION_NOT_FOUND');
    END IF;
    IF v_version.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_version.status <> 'published' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.plan_versions AS v
    SET status = 'retired', version = v.version + 1
    WHERE v.id = p_plan_version_id
    RETURNING v.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.plan.retire_version', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'plan_version', p_plan_version_id::TEXT,
        jsonb_build_object('status', 'published'),
        jsonb_build_object('status', 'retired', 'version_no', v_version.version_no),
        jsonb_build_object('reason', p_reason)
    );

    RETURN jsonb_build_object('ok', true, 'plan_version_id', p_plan_version_id::TEXT,
                              'status', 'retired', 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.retire_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.retire_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.retire_plan_version(BYTEA, UUID, BIGINT, INTEGER, TEXT)
    TO platform_api;
