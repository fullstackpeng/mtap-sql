-- R__049：平台受控创建全局账号（无自助注册）。密码哈希由 Node Argon2id 生成后传入，数据库不接触明文。
-- 仅平台成员权限校验；创建账号与实际邮箱验证/MFA 注册属受控流程，首版记录为未验证邮箱。

CREATE OR REPLACE FUNCTION api_platform.create_global_account(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_display_name      TEXT,
    p_username          TEXT,
    p_password_hash     TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth    JSONB;
    v_user_id BIGINT;
    v_norm    TEXT;
BEGIN
    v_auth := api_platform.require_member_permission(p_access_token_hash, p_request_id, 'platform:member:invite');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF p_display_name IS NULL OR char_length(btrim(p_display_name)) NOT BETWEEN 1 AND 100
       OR p_username IS NULL OR p_username !~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{2,63}$'
       OR p_password_hash IS NULL OR p_password_hash NOT LIKE '$argon2id$%' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    v_norm := lower(btrim(p_username));
    IF EXISTS (
        SELECT 1 FROM auth.identities AS i
        WHERE i.kind = 'username' AND i.normalized_value = v_norm
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'IDENTITY_CONFLICT');
    END IF;

    INSERT INTO auth.users (display_name, status)
    VALUES (btrim(p_display_name), 'active')
    RETURNING id INTO v_user_id;

    INSERT INTO auth.identities (user_id, kind, value, normalized_value)
    VALUES (v_user_id, 'username', v_norm, v_norm);

    INSERT INTO auth.password_credentials (user_id, password_hash)
    VALUES (v_user_id, p_password_hash);

    INSERT INTO audit.security_events
        (user_id, event_type, outcome, audience, request_id, details, created_at)
    VALUES
        ((v_auth->>'user_id')::BIGINT, 'auth.account.create', 'success', 'platform',
         p_request_id, jsonb_build_object('user_id', v_user_id::TEXT, 'username', v_norm), clock_timestamp());

    RETURN jsonb_build_object(
        'ok', true,
        'user', jsonb_build_object('user_id', v_user_id::TEXT, 'display_name', btrim(p_display_name), 'username', v_norm)
    );
END
$function$;
-- 归 auth_executor：按文档 03 只有认证执行角色可写 auth 凭证表。
ALTER FUNCTION api_platform.create_global_account(BYTEA, UUID, TEXT, TEXT, TEXT) OWNER TO auth_executor;
REVOKE ALL ON FUNCTION api_platform.create_global_account(BYTEA, UUID, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_global_account(BYTEA, UUID, TEXT, TEXT, TEXT) TO platform_api;
