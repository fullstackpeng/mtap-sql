-- R__042：平台端数据字典对外函数。会话、平台成员与显式权限在函数内校验。
-- 字典项按 sort_order,id 稳定排序；新增选择只返回启用项，管理页可查看全部。

CREATE OR REPLACE FUNCTION api_platform.require_dictionary_permission(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_permission        TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_member_id BIGINT;
    v_allowed   BOOLEAN;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT m.id INTO v_member_id
    FROM platform.members AS m
    WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM platform.member_roles AS mr
        JOIN platform.roles AS r
            ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p
            ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.member_id = v_member_id AND p.code = p_permission
    ) INTO v_allowed;

    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    RETURN jsonb_build_object('ok', true, 'user_id', (v_auth->>'user_id')::TEXT);
END
$function$;
ALTER FUNCTION api_platform.require_dictionary_permission(BYTEA, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.require_dictionary_permission(BYTEA, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.require_dictionary_permission(BYTEA, UUID, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.list_dictionaries(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_include_disabled  BOOLEAN DEFAULT false,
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
BEGIN
    v_auth := api_platform.require_dictionary_permission(p_access_token_hash, p_request_id, 'platform:dictionary:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id::TEXT,
            'code', d.code,
            'name', d.name,
            'description', d.description,
            'is_enabled', d.is_enabled,
            'items', (
                SELECT COALESCE(jsonb_agg(
                    jsonb_build_object(
                        'id', i.id::TEXT,
                        'code', i.code,
                        'label', i.label,
                        'description', i.description,
                        'sort_order', i.sort_order,
                        'is_enabled', i.is_enabled,
                        'version', i.version
                    ) ORDER BY i.sort_order, i.id
                ), '[]'::JSONB)
                FROM system.dictionary_items AS i
                WHERE i.dictionary_id = d.id
                  AND (COALESCE(p_include_disabled, false) OR i.is_enabled)
            )
        ) ORDER BY d.id
    ), '[]'::JSONB) INTO v_items
    FROM (
        SELECT d0.* FROM system.dictionaries AS d0
        WHERE COALESCE(p_include_disabled, false) OR d0.is_enabled
        ORDER BY d0.id LIMIT p_limit OFFSET p_offset
    ) AS d;

    SELECT count(*) INTO v_total
    FROM system.dictionaries AS d0
    WHERE COALESCE(p_include_disabled, false) OR d0.is_enabled;

    RETURN jsonb_build_object('ok', true, 'dictionaries', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_dictionaries(BYTEA, UUID, BOOLEAN, INTEGER, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_dictionaries(BYTEA, UUID, BOOLEAN, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_dictionaries(BYTEA, UUID, BOOLEAN, INTEGER, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.dictionary_items(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_dictionary_code   TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_items JSONB;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_dictionary_code IS NULL OR p_dictionary_code = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object('code', i.code, 'label', i.label)
        ORDER BY i.sort_order, i.id
    ), '[]'::JSONB) INTO v_items
    FROM system.dictionary_items AS i
    JOIN system.dictionaries AS d ON d.id = i.dictionary_id
    WHERE d.code = p_dictionary_code AND d.is_enabled AND i.is_enabled;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_platform.dictionary_items(BYTEA, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.dictionary_items(BYTEA, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.dictionary_items(BYTEA, UUID, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.create_dictionary_item(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_dictionary_code   TEXT,
    p_code              TEXT,
    p_label             TEXT,
    p_description       TEXT DEFAULT NULL,
    p_sort_order        INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth      JSONB;
    v_dict_id   BIGINT;
    v_id        BIGINT;
    v_result    JSONB;
BEGIN
    v_auth := api_platform.require_dictionary_permission(p_access_token_hash, p_request_id, 'platform:dictionary:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT d.id INTO v_dict_id FROM system.dictionaries AS d WHERE d.code = p_dictionary_code;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_code IS NULL OR p_code !~ '^[A-Za-z0-9][A-Za-z0-9._+/-]{1,63}$' OR p_code LIKE 'custom\_%'
       OR p_label IS NULL OR char_length(btrim(p_label)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF EXISTS (SELECT 1 FROM system.dictionary_items AS i WHERE i.dictionary_id = v_dict_id AND i.code = p_code) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO system.dictionary_items
        (dictionary_id, code, label, description, sort_order, updated_by)
    VALUES
        (v_dict_id, p_code, btrim(p_label), p_description, COALESCE(p_sort_order, 0), (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.dictionary.item_create', 'success', 'platform',
         p_request_id, jsonb_build_object('dictionary', p_dictionary_code, 'code', p_code), clock_timestamp());

    SELECT jsonb_build_object(
        'id', i.id::TEXT, 'code', i.code, 'label', i.label, 'description', i.description,
        'sort_order', i.sort_order, 'is_enabled', i.is_enabled, 'version', i.version
    ) INTO v_result FROM system.dictionary_items AS i WHERE i.id = v_id;

    RETURN jsonb_build_object('ok', true, 'item', v_result);
END
$function$;
ALTER FUNCTION api_platform.create_dictionary_item(BYTEA, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_dictionary_item(BYTEA, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_dictionary_item(BYTEA, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_dictionary_item(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_item_id           BIGINT,
    p_label             TEXT,
    p_description       TEXT,
    p_sort_order        INTEGER,
    p_is_enabled        BOOLEAN,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_item   system.dictionary_items%ROWTYPE;
    v_result JSONB;
BEGIN
    v_auth := api_platform.require_dictionary_permission(p_access_token_hash, p_request_id, 'platform:dictionary:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_item_id IS NULL OR p_item_id <= 0 OR p_version IS NULL OR p_version < 1
       OR p_label IS NULL OR char_length(btrim(p_label)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_item FROM system.dictionary_items AS i WHERE i.id = p_item_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ITEM_NOT_FOUND');
    END IF;
    IF v_item.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE system.dictionary_items AS i
    SET label = btrim(p_label), description = p_description,
        sort_order = COALESCE(p_sort_order, i.sort_order),
        is_enabled = COALESCE(p_is_enabled, i.is_enabled),
        version = i.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE i.id = p_item_id;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.dictionary.item_update', 'success', 'platform',
         p_request_id, jsonb_build_object('item_id', p_item_id::TEXT), clock_timestamp());

    SELECT jsonb_build_object(
        'id', i.id::TEXT, 'code', i.code, 'label', i.label, 'description', i.description,
        'sort_order', i.sort_order, 'is_enabled', i.is_enabled, 'version', i.version
    ) INTO v_result FROM system.dictionary_items AS i WHERE i.id = p_item_id;

    RETURN jsonb_build_object('ok', true, 'item', v_result);
END
$function$;
ALTER FUNCTION api_platform.update_dictionary_item(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_dictionary_item(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_dictionary_item(BYTEA, UUID, BIGINT, TEXT, TEXT, INTEGER, BOOLEAN, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.delete_dictionary_item(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_item_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_item   system.dictionary_items%ROWTYPE;
    v_result JSONB;
BEGIN
    v_auth := api_platform.require_dictionary_permission(p_access_token_hash, p_request_id, 'platform:dictionary:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_item_id IS NULL OR p_item_id <= 0 OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_item FROM system.dictionary_items AS i WHERE i.id = p_item_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ITEM_NOT_FOUND');
    END IF;
    IF v_item.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    -- 字典项被引用时停用而非物理删除，历史标签仍可显示。
    UPDATE system.dictionary_items AS i
    SET is_enabled = false, version = i.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE i.id = p_item_id;

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'platform.dictionary.item_disable', 'success', 'platform',
         p_request_id, jsonb_build_object('item_id', p_item_id::TEXT), clock_timestamp());

    SELECT jsonb_build_object(
        'id', i.id::TEXT, 'code', i.code, 'label', i.label, 'description', i.description,
        'sort_order', i.sort_order, 'is_enabled', i.is_enabled, 'version', i.version
    ) INTO v_result FROM system.dictionary_items AS i WHERE i.id = p_item_id;

    RETURN jsonb_build_object('ok', true, 'item', v_result);
END
$function$;
ALTER FUNCTION api_platform.delete_dictionary_item(BYTEA, UUID, BIGINT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.delete_dictionary_item(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.delete_dictionary_item(BYTEA, UUID, BIGINT, INTEGER) TO platform_api;
