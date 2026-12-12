-- R__050：角色 CRUD 与授权管理。防提权：内置角色保护、权限可委派校验、禁止改自身角色、owner 保护。

CREATE OR REPLACE FUNCTION api_platform.create_role(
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
    v_auth JSONB;
    v_id   BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:role:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_code IS NULL OR p_code !~ '^[a-z][a-z0-9_]{2,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF EXISTS (SELECT 1 FROM platform.roles AS r WHERE r.code = p_code) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    INSERT INTO platform.roles (code, name, description, created_by, updated_by)
    VALUES (p_code, btrim(p_name), p_description, (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role.create', 'role', v_id, 'success', NULL,
        jsonb_build_object('code', p_code, 'name', btrim(p_name)), NULL
    );
    RETURN jsonb_build_object('ok', true, 'role_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.create_role(BYTEA, UUID, TEXT, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_role(BYTEA, UUID, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_role(BYTEA, UUID, TEXT, TEXT, TEXT) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_role_id           BIGINT,
    p_name              TEXT,
    p_description       TEXT,
    p_is_enabled        BOOLEAN,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_role platform.roles%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:role:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_role_id IS NULL OR p_version IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT r.* INTO v_role FROM platform.roles AS r WHERE r.id = p_role_id AND r.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE platform.roles AS r
    SET name = btrim(p_name), description = p_description,
        is_enabled = COALESCE(p_is_enabled, r.is_enabled),
        version = r.version + 1, updated_by = (v_auth->>'user_id')::BIGINT
    WHERE r.id = p_role_id;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role.update', 'role', p_role_id, 'success',
        jsonb_build_object('name', v_role.name, 'is_enabled', v_role.is_enabled),
        jsonb_build_object('name', btrim(p_name), 'is_enabled', COALESCE(p_is_enabled, v_role.is_enabled)), NULL
    );
    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.update_role(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_role(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_role(BYTEA, UUID, BIGINT, TEXT, TEXT, BOOLEAN, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.delete_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_role_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_role platform.roles%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:role:delete');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT r.* INTO v_role FROM platform.roles AS r WHERE r.id = p_role_id AND r.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF EXISTS (SELECT 1 FROM platform.member_roles AS mr WHERE mr.role_id = p_role_id) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_IN_USE');
    END IF;

    DELETE FROM platform.role_permissions AS rp WHERE rp.role_id = p_role_id;
    UPDATE platform.roles AS r
    SET deleted_at = clock_timestamp(), deleted_by = (v_auth->>'user_id')::BIGINT,
        is_enabled = false, version = r.version + 1
    WHERE r.id = p_role_id;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role.delete', 'role', p_role_id, 'success', NULL, NULL, NULL
    );
    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.delete_role(BYTEA, UUID, BIGINT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.delete_role(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.delete_role(BYTEA, UUID, BIGINT, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.replace_role_permissions(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_role_id           BIGINT,
    p_permission_ids    BIGINT[],
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth        JSONB;
    v_role        platform.roles%ROWTYPE;
    v_has_non_del  BOOLEAN;
    v_bad          BOOLEAN;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:role:grant_permission');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT r.* INTO v_role FROM platform.roles AS r WHERE r.id = p_role_id AND r.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    IF v_role.is_builtin THEN
        RETURN jsonb_build_object('ok', false, 'error', 'BUILTIN_ROLE_PROTECTED');
    END IF;
    IF v_role.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    -- 非 owner 授权者只能授予自身有效且可委派的权限。
    IF NOT EXISTS (
        SELECT 1 FROM platform.member_roles AS mr
        JOIN platform.roles AS r ON r.id = mr.role_id AND r.code = 'platform_owner'
        WHERE mr.member_id = (v_auth->>'member_id')::BIGINT
    ) THEN
        SELECT EXISTS (
            SELECT 1 FROM unnest(p_permission_ids) AS pid
            WHERE NOT EXISTS (
                SELECT 1 FROM platform.permissions AS p
                WHERE p.id = pid AND p.is_enabled AND p.is_delegable
                  AND EXISTS (
                      SELECT 1 FROM platform.member_roles AS mr
                      JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
                      JOIN platform.role_permissions AS rp ON rp.role_id = r.id
                      WHERE mr.member_id = (v_auth->>'member_id')::BIGINT AND rp.permission_id = p.id
                  )
            )
        ) INTO v_bad;
        IF v_bad THEN
            RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_ESCALATION');
        END IF;
    END IF;

    DELETE FROM platform.role_permissions AS rp WHERE rp.role_id = p_role_id;
    INSERT INTO platform.role_permissions (role_id, permission_id, created_by)
    SELECT p_role_id, pid, (v_auth->>'user_id')::BIGINT
    FROM unnest(p_permission_ids) AS pid
    JOIN platform.permissions AS p ON p.id = pid AND p.is_enabled
    ON CONFLICT DO NOTHING;

    UPDATE platform.roles AS r SET version = r.version + 1 WHERE r.id = p_role_id;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        'role.permissions_replace', 'role', p_role_id, 'success', NULL, NULL, NULL
    );
    RETURN jsonb_build_object('ok', true, 'role_id', p_role_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT[], INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT[], INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.replace_role_permissions(BYTEA, UUID, BIGINT, BIGINT[], INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.change_member_role(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_member_id         BIGINT,
    p_role_id           BIGINT,
    p_grant             BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth        JSONB;
    v_role        platform.roles%ROWTYPE;
    v_is_owner    BOOLEAN;
    v_owner_count INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id,
        CASE WHEN p_grant THEN 'platform:role:assign' ELSE 'platform:role:revoke' END
    );
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_member_id IS NULL OR p_role_id IS NULL OR p_grant IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    -- 禁止修改自身角色关系。
    IF p_member_id = (v_auth->>'member_id')::BIGINT THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SELF_ROLE_CHANGE');
    END IF;

    PERFORM 1 FROM platform.rbac_guard WHERE id = 1 FOR UPDATE;
    SELECT r.* INTO v_role FROM platform.roles AS r WHERE r.id = p_role_id AND r.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ROLE_NOT_FOUND');
    END IF;
    v_is_owner := v_role.code = 'platform_owner';

    -- 内置角色变更要求 owner:manage，且当前授权者需有该权限。
    IF v_is_owner THEN
        IF NOT EXISTS (
            SELECT 1 FROM platform.member_roles AS mr
            JOIN platform.roles AS r ON r.id = mr.role_id AND r.code = 'platform_owner'
            WHERE mr.member_id = (v_auth->>'member_id')::BIGINT
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'OWNER_MANAGE_REQUIRED');
        END IF;
    END IF;

    IF p_grant THEN
        INSERT INTO platform.member_roles (member_id, role_id, created_by)
        VALUES (p_member_id, p_role_id, (v_auth->>'user_id')::BIGINT)
        ON CONFLICT DO NOTHING;
    ELSE
        IF v_is_owner THEN
            SELECT count(*) INTO v_owner_count
            FROM platform.member_roles AS mr
            JOIN platform.roles AS r ON r.id = mr.role_id AND r.code = 'platform_owner'
            JOIN platform.members AS m ON m.id = mr.member_id AND m.status = 'active'
            WHERE mr.member_id <> p_member_id;
            IF v_owner_count = 0 THEN
                RETURN jsonb_build_object('ok', false, 'error', 'LAST_OWNER_PROTECTED');
            END IF;
        END IF;
        DELETE FROM platform.member_roles WHERE member_id = p_member_id AND role_id = p_role_id;
    END IF;

    PERFORM api_platform.write_rbac_event(
        (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        (v_auth->>'session_id')::BIGINT, p_request_id,
        CASE WHEN p_grant THEN 'role.assign' ELSE 'role.revoke' END,
        'member', p_member_id, 'success',
        NULL, jsonb_build_object('role_id', p_role_id::TEXT, 'grant', p_grant), NULL
    );
    RETURN jsonb_build_object('ok', true, 'member_id', p_member_id::TEXT, 'role_id', p_role_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.change_member_role(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.change_member_role(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.change_member_role(BYTEA, UUID, BIGINT, BIGINT, BOOLEAN) TO platform_api;
