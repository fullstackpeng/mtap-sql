-- V016.1：为全新安装补齐版本迁移依赖。
-- V017 在表级 DDL 同一事务内 GRANT EXECUTE api_platform.require_member_permission，
-- 而该函数的完整实现位于 Repeatable R__047。全新安装时 Repeatable 晚于 Versioned 执行，
-- 会导致 V017 因函数不存在而失败。这里先创建同一签名的函数作为引导，
-- 后续 R__047 会用 CREATE OR REPLACE 覆盖为最终实现。
-- 已应用 V017 的历史环境若使用 Flyway，需要显式允许 out-of-order 才能纳入本版本。

CREATE OR REPLACE FUNCTION api_platform.require_member_permission(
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
    v_session   BIGINT;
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
        SELECT 1 FROM platform.member_roles AS mr
        JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
        JOIN platform.role_permissions AS rp ON rp.role_id = r.id
        JOIN platform.permissions AS p ON p.id = rp.permission_id AND p.is_enabled
        WHERE mr.member_id = v_member_id AND p.code = p_permission
    ) INTO v_allowed;
    IF NOT v_allowed THEN
        RETURN jsonb_build_object('ok', false, 'error', 'PERMISSION_DENIED');
    END IF;

    SELECT s.id INTO v_session
    FROM auth.sessions AS s
    WHERE s.access_token_hash = p_access_token_hash;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'SESSION_INVALID');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'user_id', (v_auth->>'user_id')::TEXT,
        'member_id', v_member_id::TEXT,
        'session_id', v_session::TEXT
    );
END
$function$;
ALTER FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT)
    TO platform_api, auth_executor;
