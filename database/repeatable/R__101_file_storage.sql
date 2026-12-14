-- R__101：文件存储、公告附件与下载授权。
-- 对象写入由 Node 完成；本文件负责配置、文件元数据、绑定关系和资源级授权。
-- 存储密钥由 Node 使用部署密钥加密后写入 secret_ciphertext，数据库不保存明文。

CREATE OR REPLACE FUNCTION system.file_storage_public_json(
    p_row system.file_storages
)
RETURNS JSONB
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT jsonb_build_object(
        'id', p_row.id::TEXT,
        'name', p_row.name,
        'provider', p_row.provider,
        'is_default', p_row.is_default,
        'is_enabled', p_row.is_enabled,
        'config', p_row.config,
        'has_secret', p_row.secret_ciphertext IS NOT NULL,
        'secret_hint', p_row.secret_hint,
        'version', p_row.version,
        'created_at', to_char(p_row.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'updated_at', to_char(p_row.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
$function$;
ALTER FUNCTION system.file_storage_public_json(system.file_storages) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.file_storage_public_json(system.file_storages) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.file_storage_public_json(system.file_storages) TO platform_executor;

CREATE OR REPLACE FUNCTION api_platform.list_file_storages(
    p_access_token_hash BYTEA,
    p_request_id        UUID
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
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:storage:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT coalesce(jsonb_agg(system.file_storage_public_json(s) ORDER BY s.is_default DESC, s.id), '[]'::JSONB)
    INTO v_items
    FROM system.file_storages AS s;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_platform.list_file_storages(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_file_storages(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_file_storages(BYTEA, UUID) TO platform_api;

CREATE OR REPLACE FUNCTION system.validate_file_storage_input(
    p_name     TEXT,
    p_provider TEXT,
    p_config   JSONB
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN 'INVALID_ARGUMENT';
    END IF;
    IF p_provider IS NULL OR p_provider NOT IN ('local', 's3') THEN
        RETURN 'INVALID_ARGUMENT';
    END IF;
    IF p_config IS NULL OR jsonb_typeof(p_config) <> 'object' THEN
        RETURN 'INVALID_ARGUMENT';
    END IF;
    IF p_provider = 'local' THEN
        IF coalesce(btrim(p_config->>'root_path'), '') = '' THEN
            RETURN 'INVALID_ARGUMENT';
        END IF;
    ELSE
        IF coalesce(btrim(p_config->>'endpoint'), '') = ''
           OR coalesce(btrim(p_config->>'bucket'), '') = ''
           OR coalesce(btrim(p_config->>'access_key_id'), '') = '' THEN
            RETURN 'INVALID_ARGUMENT';
        END IF;
    END IF;
    RETURN NULL;
END
$function$;
ALTER FUNCTION system.validate_file_storage_input(TEXT, TEXT, JSONB) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.validate_file_storage_input(TEXT, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.validate_file_storage_input(TEXT, TEXT, JSONB) TO platform_executor;

CREATE OR REPLACE FUNCTION api_platform.create_file_storage(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_name              TEXT,
    p_provider          TEXT,
    p_config            JSONB,
    p_secret_ciphertext BYTEA,
    p_secret_hint       TEXT,
    p_is_default        BOOLEAN,
    p_is_enabled        BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_error   TEXT;
    v_id      BIGINT;
    v_default BOOLEAN;
    v_count   INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:storage:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_error := system.validate_file_storage_input(p_name, p_provider, p_config);
    IF v_error IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', v_error);
    END IF;

    SELECT count(*) INTO v_count FROM system.file_storages;
    v_default := coalesce(p_is_default, false) OR v_count = 0;
    IF v_default THEN
        UPDATE system.file_storages SET is_default = false WHERE is_default;
    END IF;

    INSERT INTO system.file_storages
        (name, provider, is_default, is_enabled, config, secret_ciphertext, secret_hint, created_by)
    VALUES
        (btrim(p_name), p_provider, v_default, coalesce(p_is_enabled, true), p_config,
         p_secret_ciphertext, p_secret_hint, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    IF NOT EXISTS (SELECT 1 FROM system.file_storages WHERE is_default AND is_enabled) THEN
        UPDATE system.file_storages SET is_default = true WHERE id = v_id AND is_enabled;
    END IF;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.storage.create', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'file_storage', v_id::TEXT,
         jsonb_build_object('name', btrim(p_name), 'provider', p_provider, 'is_default', v_default));

    RETURN jsonb_build_object('ok', true, 'storage_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_file_storage(BYTEA, UUID, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_file_storage(BYTEA, UUID, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_file_storage(BYTEA, UUID, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.update_file_storage(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_storage_id        BIGINT,
    p_name              TEXT,
    p_provider          TEXT,
    p_config            JSONB,
    p_secret_ciphertext BYTEA,
    p_secret_hint       TEXT,
    p_clear_secret      BOOLEAN,
    p_is_default        BOOLEAN,
    p_is_enabled        BOOLEAN,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_error TEXT;
    v_row   system.file_storages%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:storage:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_error := system.validate_file_storage_input(p_name, p_provider, p_config);
    IF v_error IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', v_error);
    END IF;

    SELECT * INTO v_row FROM system.file_storages WHERE id = p_storage_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STORAGE_NOT_FOUND');
    END IF;
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    IF coalesce(p_is_default, false) THEN
        UPDATE system.file_storages SET is_default = false
        WHERE is_default AND id <> p_storage_id;
    END IF;

    UPDATE system.file_storages
    SET name = btrim(p_name),
        provider = p_provider,
        config = p_config,
        is_default = coalesce(p_is_default, false),
        is_enabled = coalesce(p_is_enabled, true),
        secret_ciphertext = CASE
            WHEN coalesce(p_clear_secret, false) THEN NULL
            WHEN p_secret_ciphertext IS NOT NULL THEN p_secret_ciphertext
            ELSE secret_ciphertext
        END,
        secret_hint = CASE
            WHEN coalesce(p_clear_secret, false) THEN NULL
            WHEN p_secret_ciphertext IS NOT NULL THEN p_secret_hint
            ELSE secret_hint
        END,
        version = version + 1
    WHERE id = p_storage_id;

    IF NOT EXISTS (SELECT 1 FROM system.file_storages WHERE is_default AND is_enabled) THEN
        UPDATE system.file_storages SET is_default = true
        WHERE id = (
            SELECT id FROM system.file_storages WHERE is_enabled ORDER BY id LIMIT 1
        );
    END IF;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, before_data, after_data)
    VALUES
        (p_request_id, 'platform.storage.update', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'file_storage', p_storage_id::TEXT,
         jsonb_build_object('name', v_row.name, 'provider', v_row.provider, 'version', v_row.version),
         jsonb_build_object('name', btrim(p_name), 'provider', p_provider,
                            'is_default', coalesce(p_is_default, false),
                            'is_enabled', coalesce(p_is_enabled, true)));

    RETURN jsonb_build_object('ok', true, 'storage_id', p_storage_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.update_file_storage(BYTEA, UUID, BIGINT, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_file_storage(BYTEA, UUID, BIGINT, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_file_storage(BYTEA, UUID, BIGINT, TEXT, TEXT, JSONB, BYTEA, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, INTEGER) TO platform_api;

-- 供 Node 上传服务解析目标存储；返回密文而不是明文，明文只在 Node 内存中出现。
CREATE OR REPLACE FUNCTION system.resolve_file_storage(
    p_storage_id BIGINT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_row system.file_storages%ROWTYPE;
BEGIN
    IF p_storage_id IS NULL THEN
        SELECT * INTO v_row FROM system.file_storages
        WHERE is_enabled AND is_default
        ORDER BY id LIMIT 1;
    ELSE
        SELECT * INTO v_row FROM system.file_storages
        WHERE id = p_storage_id;
    END IF;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STORAGE_NOT_CONFIGURED');
    END IF;
    RETURN jsonb_build_object(
        'ok', true,
        'id', v_row.id::TEXT,
        'name', v_row.name,
        'provider', v_row.provider,
        'config', v_row.config,
        'secret_ciphertext', CASE WHEN v_row.secret_ciphertext IS NULL THEN NULL
                                 ELSE encode(v_row.secret_ciphertext, 'hex') END,
        'version', v_row.version
    );
END
$function$;
ALTER FUNCTION system.resolve_file_storage(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.resolve_file_storage(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.resolve_file_storage(BIGINT) TO platform_executor, tenant_executor, platform_api;

CREATE OR REPLACE FUNCTION api_platform.register_file(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_storage_id        BIGINT,
    p_object_key        TEXT,
    p_original_name     TEXT,
    p_content_type      TEXT,
    p_size_bytes        BIGINT,
    p_sha256            BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_storage_id IS NULL OR p_object_key IS NULL OR btrim(p_object_key) = ''
       OR p_original_name IS NULL OR btrim(p_original_name) = ''
       OR p_content_type IS NULL OR btrim(p_content_type) = ''
       OR p_size_bytes IS NULL OR p_size_bytes NOT BETWEEN 1 AND 52428800
       OR p_sha256 IS NULL OR octet_length(p_sha256) <> 32
       OR NOT EXISTS (SELECT 1 FROM system.file_storages WHERE id = p_storage_id AND is_enabled) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO system.platform_files
        (storage_id, object_key, original_name, content_type, size_bytes, sha256, uploaded_by)
    VALUES
        (p_storage_id, p_object_key, btrim(p_original_name), p_content_type,
         p_size_bytes, p_sha256, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object(
        'ok', true, 'file_id', v_id::TEXT, 'storage_id', p_storage_id::TEXT,
        'original_name', btrim(p_original_name), 'content_type', p_content_type,
        'size_bytes', p_size_bytes::TEXT
    );
END
$function$;
ALTER FUNCTION api_platform.register_file(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.register_file(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.register_file(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) TO platform_api;

CREATE OR REPLACE FUNCTION system.file_storage_enabled(
    p_storage_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM system.file_storages
        WHERE id = p_storage_id AND is_enabled
    );
$function$;
ALTER FUNCTION system.file_storage_enabled(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.file_storage_enabled(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.file_storage_enabled(BIGINT) TO tenant_executor, platform_executor;

CREATE OR REPLACE FUNCTION api_tenant.register_tenant_file(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_storage_id        BIGINT,
    p_object_key        TEXT,
    p_original_name     TEXT,
    p_content_type      TEXT,
    p_size_bytes        BIGINT,
    p_sha256            BYTEA
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_storage_id IS NULL OR p_object_key IS NULL OR btrim(p_object_key) = ''
       OR p_original_name IS NULL OR btrim(p_original_name) = ''
       OR p_content_type IS NULL OR btrim(p_content_type) = ''
       OR p_size_bytes IS NULL OR p_size_bytes NOT BETWEEN 1 AND 52428800
       OR p_sha256 IS NULL OR octet_length(p_sha256) <> 32
       OR NOT system.file_storage_enabled(p_storage_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    INSERT INTO system.tenant_files
        (tenant_id, storage_id, object_key, original_name, content_type, size_bytes, sha256, uploaded_by)
    VALUES
        (p_tenant_id, p_storage_id, p_object_key, btrim(p_original_name), p_content_type,
         p_size_bytes, p_sha256, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object(
        'ok', true, 'file_id', v_id::TEXT, 'storage_id', p_storage_id::TEXT,
        'original_name', btrim(p_original_name), 'content_type', p_content_type,
        'size_bytes', p_size_bytes::TEXT
    );
END
$function$;
ALTER FUNCTION api_tenant.register_tenant_file(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.register_tenant_file(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.register_tenant_file(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, BIGINT, BYTEA) TO tenant_api;

CREATE OR REPLACE FUNCTION system.platform_announcement_attachments_json(
    p_announcement_id BIGINT
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'file_id', f.id::TEXT,
        'name', f.original_name,
        'content_type', f.content_type,
        'size_bytes', f.size_bytes::TEXT,
        'sort_order', af.sort_order
    ) ORDER BY af.sort_order, f.id), '[]'::JSONB)
    FROM system.platform_announcement_files AS af
    JOIN system.platform_files AS f ON f.id = af.file_id
    WHERE af.announcement_id = p_announcement_id AND f.status = 'ready';
$function$;
ALTER FUNCTION system.platform_announcement_attachments_json(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.platform_announcement_attachments_json(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.platform_announcement_attachments_json(BIGINT) TO platform_executor, tenant_executor;

CREATE OR REPLACE FUNCTION system.tenant_announcement_attachments_json(
    p_tenant_id       BIGINT,
    p_announcement_id BIGINT
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'file_id', f.id::TEXT,
        'name', f.original_name,
        'content_type', f.content_type,
        'size_bytes', f.size_bytes::TEXT,
        'sort_order', af.sort_order
    ) ORDER BY af.sort_order, f.id), '[]'::JSONB)
    FROM system.tenant_announcement_files AS af
    JOIN system.tenant_files AS f ON f.tenant_id = af.tenant_id AND f.id = af.file_id
    WHERE af.tenant_id = p_tenant_id AND af.announcement_id = p_announcement_id
      AND f.status = 'ready';
$function$;
ALTER FUNCTION system.tenant_announcement_attachments_json(BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.tenant_announcement_attachments_json(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.tenant_announcement_attachments_json(BIGINT, BIGINT) TO platform_executor, tenant_executor;

CREATE OR REPLACE FUNCTION api_platform.set_announcement_attachments(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_announcement_id   BIGINT,
    p_file_ids          JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_row   system.announcements%ROWTYPE;
    v_item  JSONB;
    v_ids   BIGINT[] := '{}'::BIGINT[];
    v_index INTEGER := 0;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_file_ids IS NULL OR jsonb_typeof(p_file_ids) <> 'array'
       OR jsonb_array_length(p_file_ids) > 10 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_row FROM system.announcements WHERE id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_file_ids) AS e LOOP
        IF (v_item #>> '{}') !~ '^[1-9][0-9]*$'
           OR (v_item #>> '{}')::BIGINT = ANY(v_ids) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM system.platform_files AS f
            WHERE f.id = (v_item #>> '{}')::BIGINT
              AND f.status = 'ready'
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
        END IF;
        v_ids := array_append(v_ids, (v_item #>> '{}')::BIGINT);
    END LOOP;

    DELETE FROM system.platform_announcement_files WHERE announcement_id = p_announcement_id;
    INSERT INTO system.platform_announcement_files (announcement_id, file_id, sort_order)
    SELECT p_announcement_id, f.file_id, (f.ord - 1)::INTEGER
    FROM unnest(v_ids) WITH ORDINALITY AS f(file_id, ord);

    RETURN jsonb_build_object('ok', true,
        'attachments', system.platform_announcement_attachments_json(p_announcement_id));
END
$function$;
ALTER FUNCTION api_platform.set_announcement_attachments(BYTEA, UUID, BIGINT, JSONB) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.set_announcement_attachments(BYTEA, UUID, BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.set_announcement_attachments(BYTEA, UUID, BIGINT, JSONB) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.set_tenant_announcement_attachments(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT,
    p_file_ids          JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row  system.tenant_announcements%ROWTYPE;
    v_item JSONB;
    v_ids  BIGINT[] := '{}'::BIGINT[];
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_file_ids IS NULL OR jsonb_typeof(p_file_ids) <> 'array'
       OR jsonb_array_length(p_file_ids) > 10 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_row FROM system.tenant_announcements
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;

    FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_file_ids) AS e LOOP
        IF (v_item #>> '{}') !~ '^[1-9][0-9]*$'
           OR (v_item #>> '{}')::BIGINT = ANY(v_ids) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM system.tenant_files AS f
            WHERE f.tenant_id = p_tenant_id
              AND f.id = (v_item #>> '{}')::BIGINT
              AND f.status = 'ready'
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
        END IF;
        v_ids := array_append(v_ids, (v_item #>> '{}')::BIGINT);
    END LOOP;

    DELETE FROM system.tenant_announcement_files
    WHERE tenant_id = p_tenant_id AND announcement_id = p_announcement_id;
    INSERT INTO system.tenant_announcement_files (tenant_id, announcement_id, file_id, sort_order)
    SELECT p_tenant_id, p_announcement_id, f.file_id, (f.ord - 1)::INTEGER
    FROM unnest(v_ids) WITH ORDINALITY AS f(file_id, ord);

    RETURN jsonb_build_object('ok', true,
        'attachments', system.tenant_announcement_attachments_json(p_tenant_id, p_announcement_id));
END
$function$;
ALTER FUNCTION api_tenant.set_tenant_announcement_attachments(BYTEA, UUID, BIGINT, BIGINT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.set_tenant_announcement_attachments(BYTEA, UUID, BIGINT, BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.set_tenant_announcement_attachments(BYTEA, UUID, BIGINT, BIGINT, JSONB) TO tenant_api;

CREATE OR REPLACE FUNCTION api_platform.authorize_file_download(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_file_id           BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_file system.platform_files%ROWTYPE;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM platform.members AS m
        WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT * INTO v_file FROM system.platform_files
    WHERE id = p_file_id AND status = 'ready';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    IF v_file.uploaded_by <> (v_auth->>'user_id')::BIGINT
       AND NOT EXISTS (
           SELECT 1
           FROM system.platform_announcement_files AS af
           JOIN system.announcements AS a ON a.id = af.announcement_id
           WHERE af.file_id = p_file_id
             AND a.audience = 'platform'
             AND a.status IN ('published', 'withdrawn')
       ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'file_id', v_file.id::TEXT,
        'storage_id', v_file.storage_id::TEXT,
        'object_key', v_file.object_key,
        'original_name', v_file.original_name,
        'content_type', v_file.content_type,
        'size_bytes', v_file.size_bytes::TEXT
    );
END
$function$;
ALTER FUNCTION api_platform.authorize_file_download(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.authorize_file_download(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.authorize_file_download(BYTEA, UUID, BIGINT) TO platform_api;

-- 供租户受控读取平台文件元数据与可见性，避免直接授予 tenant_executor 平台文件表权限。
CREATE OR REPLACE FUNCTION system.platform_file_meta(
    p_file_id BIGINT
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT coalesce((
        SELECT jsonb_build_object(
            'id', f.id::TEXT,
            'storage_id', f.storage_id::TEXT,
            'object_key', f.object_key,
            'original_name', f.original_name,
            'content_type', f.content_type,
            'size_bytes', f.size_bytes::TEXT
        )
        FROM system.platform_files AS f
        WHERE f.id = p_file_id AND f.status = 'ready'
    ), '{}'::JSONB);
$function$;
ALTER FUNCTION system.platform_file_meta(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.platform_file_meta(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.platform_file_meta(BIGINT) TO tenant_executor, platform_executor;

CREATE OR REPLACE FUNCTION system.platform_file_visible_to_tenant(
    p_tenant_id BIGINT,
    p_file_id   BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM system.platform_announcement_files AS af
        JOIN system.announcements AS a ON a.id = af.announcement_id
        WHERE af.file_id = p_file_id
          AND a.status = 'published'
          AND a.publish_at <= clock_timestamp()
          AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())
          AND (
              a.audience = 'all_tenants'
              OR (a.audience = 'selected_tenants' AND EXISTS (
                  SELECT 1 FROM system.announcement_targets AS t
                  WHERE t.announcement_id = a.id AND t.tenant_id = p_tenant_id
              ))
          )
    );
$function$;
ALTER FUNCTION system.platform_file_visible_to_tenant(BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.platform_file_visible_to_tenant(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.platform_file_visible_to_tenant(BIGINT, BIGINT) TO tenant_executor;

CREATE OR REPLACE FUNCTION api_tenant.authorize_platform_file_download(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_file_id           BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership JSONB;
    v_file       JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF NOT system.platform_file_visible_to_tenant(p_tenant_id, p_file_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    v_file := system.platform_file_meta(p_file_id);
    IF v_file = '{}'::JSONB THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'file_id', v_file->>'id',
        'storage_id', v_file->>'storage_id',
        'object_key', v_file->>'object_key',
        'original_name', v_file->>'original_name',
        'content_type', v_file->>'content_type',
        'size_bytes', v_file->>'size_bytes'
    );
END
$function$;
ALTER FUNCTION api_tenant.authorize_platform_file_download(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.authorize_platform_file_download(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.authorize_platform_file_download(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.authorize_tenant_file_download(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_file_id           BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership JSONB;
    v_file       system.tenant_files%ROWTYPE;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_file FROM system.tenant_files
    WHERE tenant_id = p_tenant_id AND id = p_file_id AND status = 'ready';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    IF v_file.uploaded_by <> (v_membership->>'user_id')::BIGINT
       AND NOT EXISTS (
           SELECT 1
           FROM system.tenant_announcement_files AS af
           JOIN system.tenant_announcements AS a
             ON a.tenant_id = af.tenant_id AND a.id = af.announcement_id
           WHERE af.tenant_id = p_tenant_id AND af.file_id = p_file_id
             AND a.status = 'published'
             AND a.publish_at <= clock_timestamp()
             AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())
       ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'FILE_NOT_FOUND');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'file_id', v_file.id::TEXT,
        'storage_id', v_file.storage_id::TEXT,
        'object_key', v_file.object_key,
        'original_name', v_file.original_name,
        'content_type', v_file.content_type,
        'size_bytes', v_file.size_bytes::TEXT
    );
END
$function$;
ALTER FUNCTION api_tenant.authorize_tenant_file_download(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.authorize_tenant_file_download(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.authorize_tenant_file_download(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
