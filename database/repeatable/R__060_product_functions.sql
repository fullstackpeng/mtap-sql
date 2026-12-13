-- R__060：产品目录、功能与配额函数（文档 05 第 5.2/5.6 节）。
-- 所有写操作在 platform.rbac_guard 内串行化；成功变更与平台操作审计同事务提交。

CREATE OR REPLACE FUNCTION audit.write_platform_operation(
    p_request_id      UUID,
    p_event_type      TEXT,
    p_outcome         TEXT,
    p_actor_user_id   BIGINT,
    p_actor_member_id BIGINT,
    p_target_type     TEXT,
    p_target_id       TEXT,
    p_before_data     JSONB DEFAULT NULL,
    p_after_data      JSONB DEFAULT NULL,
    p_details         JSONB DEFAULT '{}'::JSONB
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id,
         actor_member_id, target_type, target_id, before_data, after_data, details)
    VALUES
        (p_request_id, p_event_type, p_outcome, 'user', p_actor_user_id,
         p_actor_member_id, p_target_type, p_target_id, p_before_data, p_after_data, p_details);
$function$;
ALTER FUNCTION audit.write_platform_operation(UUID, TEXT, TEXT, BIGINT, BIGINT, TEXT, TEXT, JSONB, JSONB, JSONB)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION audit.write_platform_operation(UUID, TEXT, TEXT, BIGINT, BIGINT, TEXT, TEXT, JSONB, JSONB, JSONB)
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION audit.write_platform_operation(UUID, TEXT, TEXT, BIGINT, BIGINT, TEXT, TEXT, JSONB, JSONB, JSONB)
    TO platform_executor;


CREATE OR REPLACE FUNCTION api_platform.list_products(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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

    v_keyword := NULLIF(btrim(p_keyword), '');

    SELECT count(*) INTO v_total
    FROM product.products AS p
    WHERE (p_status IS NULL OR p.status = p_status)
      AND (v_keyword IS NULL
           OR p.code ILIKE '%' || v_keyword || '%'
           OR p.name ILIKE '%' || v_keyword || '%');

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id::TEXT,
            'code', p.code,
            'name', p.name,
            'description', p.description,
            'status', p.status,
            'version', p.version,
            'created_at', p.created_at,
            'updated_at', p.updated_at,
            'feature_count', (
                SELECT count(*) FROM product.features AS f WHERE f.product_id = p.id
            ),
            'quota_count', (
                SELECT count(*) FROM product.quotas AS q WHERE q.product_id = p.id
            ),
            'plan_count', (
                SELECT count(*) FROM product.plans AS pl WHERE pl.product_id = p.id
            )
        ) ORDER BY p.id DESC
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT p0.* FROM product.products AS p0
        WHERE (p_status IS NULL OR p0.status = p_status)
          AND (v_keyword IS NULL
               OR p0.code ILIKE '%' || v_keyword || '%'
               OR p0.name ILIKE '%' || v_keyword || '%')
        ORDER BY p0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS p;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_products(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_products(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_products(BYTEA, UUID, INTEGER, INTEGER, TEXT, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.get_product(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_product product.products%ROWTYPE;
    v_features JSONB;
    v_quotas   JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT p.* INTO v_product FROM product.products AS p WHERE p.id = p_product_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRODUCT_NOT_FOUND');
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', f.id::TEXT,
            'product_id', f.product_id::TEXT,
            'code', f.code,
            'name', f.name,
            'description', f.description,
            'status', f.status,
            'version', f.version,
            'created_at', f.created_at,
            'updated_at', f.updated_at
        ) ORDER BY f.id
    ), '[]'::JSONB) INTO v_features
    FROM product.features AS f
    WHERE f.product_id = p_product_id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', q.id::TEXT,
            'product_id', q.product_id::TEXT,
            'code', q.code,
            'name', q.name,
            'unit', q.unit,
            'meter_type', q.meter_type,
            'description', q.description,
            'status', q.status,
            'version', q.version,
            'created_at', q.created_at,
            'updated_at', q.updated_at
        ) ORDER BY q.id
    ), '[]'::JSONB) INTO v_quotas
    FROM product.quotas AS q
    WHERE q.product_id = p_product_id;

    RETURN jsonb_build_object(
        'ok', true,
        'product', jsonb_build_object(
            'id', v_product.id::TEXT,
            'code', v_product.code,
            'name', v_product.name,
            'description', v_product.description,
            'status', v_product.status,
            'version', v_product.version,
            'created_at', v_product.created_at,
            'updated_at', v_product.updated_at
        ),
        'features', v_features,
        'quotas', v_quotas
    );
END
$function$;
ALTER FUNCTION api_platform.get_product(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_product(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_product(BYTEA, UUID, BIGINT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_product(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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
    v_auth    JSONB;
    v_id      BIGINT;
    v_user_id BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{0,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_user_id := (v_auth->>'user_id')::BIGINT;
    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;

    IF EXISTS (SELECT 1 FROM product.products AS p WHERE p.code = p_code) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO product.products (code, name, description, created_by, updated_by)
    VALUES (p_code, btrim(p_name), p_description, v_user_id, v_user_id)
    RETURNING id INTO v_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.product.create', 'success',
        v_user_id, (v_auth->>'member_id')::BIGINT,
        'product', v_id::TEXT, NULL,
        jsonb_build_object('code', p_code, 'name', btrim(p_name), 'status', 'draft'),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'product_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_product(BYTEA, UUID, TEXT, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_product(BYTEA, UUID, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_product(BYTEA, UUID, TEXT, TEXT, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_product(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT,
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
    v_auth    JSONB;
    v_product product.products%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_version IS NULL OR p_version < 1 THEN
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
    IF v_product.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE product.products AS p
    SET name = btrim(p_name),
        description = p_description,
        version = p.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE p.id = p_product_id
    RETURNING p.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.product.update', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'product', p_product_id::TEXT,
        jsonb_build_object('name', v_product.name, 'description', v_product.description),
        jsonb_build_object('name', btrim(p_name), 'description', p_description),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'product_id', p_product_id::TEXT, 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.update_product(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_product(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_product(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.activate_product(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_product product.products%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT p.* INTO v_product FROM product.products AS p
    WHERE p.id = p_product_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRODUCT_NOT_FOUND');
    END IF;
    IF v_product.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_product.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.products AS p
    SET status = 'active', version = p.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE p.id = p_product_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.product.activate', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'product', p_product_id::TEXT,
        jsonb_build_object('status', 'draft'),
        jsonb_build_object('status', 'active'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'product_id', p_product_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.activate_product(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.activate_product(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.activate_product(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.retire_product(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_product product.products%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:retire');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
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
    SELECT p.* INTO v_product FROM product.products AS p
    WHERE p.id = p_product_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PRODUCT_NOT_FOUND');
    END IF;
    IF v_product.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_product.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.products AS p
    SET status = 'retired', version = p.version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT
    WHERE p.id = p_product_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.product.retire', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'product', p_product_id::TEXT,
        jsonb_build_object('status', 'active'),
        jsonb_build_object('status', 'retired'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'product_id', p_product_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.retire_product(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.retire_product(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.retire_product(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_feature(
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
        p_access_token_hash, p_request_id, 'platform:product:update');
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
        SELECT 1 FROM product.features AS f
        WHERE f.product_id = p_product_id AND f.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO product.features (product_id, code, name, description)
    VALUES (p_product_id, p_code, btrim(p_name), p_description)
    RETURNING id INTO v_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.feature.create', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'feature', v_id::TEXT, NULL,
        jsonb_build_object('product_id', p_product_id::TEXT, 'code', p_code,
                           'name', btrim(p_name), 'status', 'active'),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'feature_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_feature(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_feature_id        BIGINT,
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
    v_auth    JSONB;
    v_feature product.features%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_feature_id IS NULL OR p_feature_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT f.* INTO v_feature FROM product.features AS f
    WHERE f.id = p_feature_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_FOUND');
    END IF;
    IF v_feature.status = 'retired' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_feature.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE product.features AS f
    SET name = btrim(p_name), description = p_description, version = f.version + 1
    WHERE f.id = p_feature_id
    RETURNING f.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.feature.update', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'feature', p_feature_id::TEXT,
        jsonb_build_object('name', v_feature.name, 'description', v_feature.description),
        jsonb_build_object('name', btrim(p_name), 'description', p_description),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'feature_id', p_feature_id::TEXT, 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.update_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_feature(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.retire_feature(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_feature_id        BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_feature product.features%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_feature_id IS NULL OR p_feature_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT f.* INTO v_feature FROM product.features AS f
    WHERE f.id = p_feature_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FEATURE_NOT_FOUND');
    END IF;
    IF v_feature.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_feature.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.features AS f
    SET status = 'retired', version = f.version + 1
    WHERE f.id = p_feature_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.feature.retire', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'feature', p_feature_id::TEXT,
        jsonb_build_object('status', 'active'),
        jsonb_build_object('status', 'retired'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'feature_id', p_feature_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.retire_feature(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.retire_feature(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.retire_feature(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_quota(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_product_id        BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_unit              TEXT,
    p_meter_type        TEXT,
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
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0
       OR p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{0,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_unit IS NULL OR p_unit NOT IN ('count', 'bytes', 'requests')
       OR p_meter_type IS NULL OR p_meter_type NOT IN ('gauge', 'monthly_counter') THEN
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
        SELECT 1 FROM product.quotas AS q
        WHERE q.product_id = p_product_id AND q.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO product.quotas (product_id, code, name, unit, meter_type, description)
    VALUES (p_product_id, p_code, btrim(p_name), p_unit, p_meter_type, p_description)
    RETURNING id INTO v_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.quota.create', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'quota', v_id::TEXT, NULL,
        jsonb_build_object('product_id', p_product_id::TEXT, 'code', p_code,
                           'name', btrim(p_name), 'unit', p_unit,
                           'meter_type', p_meter_type, 'status', 'active'),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'quota_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_quota(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_quota_id          BIGINT,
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
    v_auth  JSONB;
    v_quota product.quotas%ROWTYPE;
    v_new_version INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_quota_id IS NULL OR p_quota_id <= 0
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT q.* INTO v_quota FROM product.quotas AS q
    WHERE q.id = p_quota_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_NOT_FOUND');
    END IF;
    IF v_quota.status = 'retired' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_quota.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE product.quotas AS q
    SET name = btrim(p_name), description = p_description, version = q.version + 1
    WHERE q.id = p_quota_id
    RETURNING q.version INTO v_new_version;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.quota.update', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'quota', p_quota_id::TEXT,
        jsonb_build_object('name', v_quota.name, 'description', v_quota.description),
        jsonb_build_object('name', btrim(p_name), 'description', p_description),
        '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'quota_id', p_quota_id::TEXT, 'version', v_new_version);
END
$function$;
ALTER FUNCTION api_platform.update_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_quota(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER)
    TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.retire_quota(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_quota_id          BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_quota product.quotas%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:product:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_quota_id IS NULL OR p_quota_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT q.* INTO v_quota FROM product.quotas AS q
    WHERE q.id = p_quota_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'QUOTA_NOT_FOUND');
    END IF;
    IF v_quota.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_quota.status <> 'active' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    UPDATE product.quotas AS q
    SET status = 'retired', version = q.version + 1
    WHERE q.id = p_quota_id;

    PERFORM audit.write_platform_operation(
        p_request_id, 'platform.quota.retire', 'success',
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        'quota', p_quota_id::TEXT,
        jsonb_build_object('status', 'active'),
        jsonb_build_object('status', 'retired'), '{}'::JSONB
    );

    RETURN jsonb_build_object('ok', true, 'quota_id', p_quota_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.retire_quota(BYTEA, UUID, BIGINT, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.retire_quota(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.retire_quota(BYTEA, UUID, BIGINT, INTEGER)
    TO platform_api;
