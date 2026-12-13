-- R__089：邮件设置读取、更新、测试记录与内部发送配置。
-- 授权码只保存 AES-GCM 密文，任何 HTTP 读取都不返回密文或明文。

CREATE OR REPLACE FUNCTION system.get_mail_settings()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    r system.mail_settings%ROWTYPE;
BEGIN
    SELECT * INTO r FROM system.mail_settings WHERE id = 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MAIL_NOT_CONFIGURED');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'enabled', r.enabled,
        'smtp_host', r.smtp_host,
        'smtp_port', r.smtp_port,
        'smtp_secure', r.smtp_secure,
        'smtp_user', r.smtp_user,
        'smtp_secret_ciphertext', encode(r.smtp_secret_ciphertext, 'hex'),
        'from_name', r.from_name,
        'from_address', r.from_address,
        'reply_to', r.reply_to,
        'tenant_app_url', r.tenant_app_url
    );
END
$function$;
ALTER FUNCTION system.get_mail_settings() OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.get_mail_settings() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.get_mail_settings() TO platform_api, worker_api;


CREATE OR REPLACE FUNCTION api_platform.get_mail_settings(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    r      system.mail_settings%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:mail:read');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO r FROM system.mail_settings WHERE id = 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MAIL_NOT_CONFIGURED');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'enabled', r.enabled,
        'smtp_host', r.smtp_host,
        'smtp_port', r.smtp_port,
        'smtp_secure', r.smtp_secure,
        'smtp_user', r.smtp_user,
        'has_secret', r.smtp_secret_ciphertext IS NOT NULL,
        'from_name', r.from_name,
        'from_address', r.from_address,
        'reply_to', r.reply_to,
        'tenant_app_url', r.tenant_app_url,
        'last_test_at', CASE WHEN r.last_test_at IS NULL THEN NULL
                             ELSE to_char(r.last_test_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'last_test_status', r.last_test_status,
        'last_test_error', r.last_test_error,
        'version', r.version,
        'updated_at', to_char(r.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END
$function$;
ALTER FUNCTION api_platform.get_mail_settings(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_mail_settings(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_mail_settings(BYTEA, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.update_mail_settings(
    p_access_token_hash   BYTEA,
    p_request_id          UUID,
    p_enabled             BOOLEAN,
    p_smtp_host           TEXT,
    p_smtp_port           INTEGER,
    p_smtp_secure         BOOLEAN,
    p_smtp_user           TEXT,
    p_from_name           TEXT,
    p_from_address        TEXT,
    p_reply_to            TEXT,
    p_tenant_app_url      TEXT,
    p_secret_ciphertext   BYTEA,
    p_clear_secret        BOOLEAN,
    p_version             INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_old    system.mail_settings%ROWTYPE;
    v_secret BYTEA;
    v_now    TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:mail:update');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    IF p_smtp_host IS NULL OR char_length(btrim(p_smtp_host)) NOT BETWEEN 1 AND 255
       OR p_smtp_port IS NULL OR p_smtp_port NOT BETWEEN 1 AND 65535
       OR p_smtp_user IS NULL OR char_length(btrim(p_smtp_user)) NOT BETWEEN 1 AND 254
       OR p_from_name IS NULL OR char_length(btrim(p_from_name)) NOT BETWEEN 1 AND 100
       OR p_from_address IS NULL
       OR p_from_address !~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
       OR (p_reply_to IS NOT NULL AND btrim(p_reply_to) <> ''
           AND p_reply_to !~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
       OR p_tenant_app_url IS NULL OR p_tenant_app_url !~* '^https?://'
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_old FROM system.mail_settings WHERE id = 1 FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MAIL_NOT_CONFIGURED');
    END IF;
    IF v_old.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    v_secret := CASE
        WHEN p_clear_secret THEN NULL
        WHEN p_secret_ciphertext IS NOT NULL THEN p_secret_ciphertext
        ELSE v_old.smtp_secret_ciphertext
    END;

    IF p_enabled AND v_secret IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'MAIL_SECRET_REQUIRED');
    END IF;

    UPDATE system.mail_settings
    SET enabled = p_enabled,
        smtp_host = btrim(p_smtp_host),
        smtp_port = p_smtp_port,
        smtp_secure = p_smtp_secure,
        smtp_user = btrim(p_smtp_user),
        smtp_secret_ciphertext = v_secret,
        from_name = btrim(p_from_name),
        from_address = btrim(p_from_address),
        reply_to = nullif(btrim(p_reply_to), ''),
        tenant_app_url = rtrim(btrim(p_tenant_app_url), '/'),
        version = version + 1,
        updated_by = (v_auth->>'user_id')::BIGINT,
        last_test_status = NULL,
        last_test_error = NULL,
        updated_at = v_now
    WHERE id = 1;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data, created_at)
    VALUES
        (p_request_id, 'platform.mail.update', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'mail_settings', '1',
         jsonb_build_object('enabled', p_enabled, 'smtp_host', btrim(p_smtp_host),
                            'smtp_port', p_smtp_port, 'smtp_secure', p_smtp_secure,
                            'smtp_user', btrim(p_smtp_user), 'from_address', btrim(p_from_address),
                            'secret_changed', p_clear_secret OR p_secret_ciphertext IS NOT NULL),
         v_now);

    RETURN jsonb_build_object('ok', true, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.update_mail_settings(BYTEA, UUID, BOOLEAN, TEXT, INTEGER, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, BYTEA, BOOLEAN, INTEGER)
    OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_mail_settings(BYTEA, UUID, BOOLEAN, TEXT, INTEGER, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, BYTEA, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_mail_settings(BYTEA, UUID, BOOLEAN, TEXT, INTEGER, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, BYTEA, BOOLEAN, INTEGER) TO platform_api;


CREATE OR REPLACE FUNCTION api_platform.record_mail_test(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_status            TEXT,
    p_error_code        TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_now  TIMESTAMPTZ := clock_timestamp();
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:mail:test');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_status IS NULL OR p_status NOT IN ('success', 'failure') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE system.mail_settings
    SET last_test_at = v_now,
        last_test_status = p_status,
        last_test_error = CASE WHEN p_status = 'failure' THEN left(p_error_code, 200) ELSE NULL END
    WHERE id = 1;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, reason_code, created_at)
    VALUES
        (p_request_id, 'platform.mail.test', p_status, 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'mail_settings', '1', CASE WHEN p_status = 'failure' THEN left(p_error_code, 200) END, v_now);

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION api_platform.record_mail_test(BYTEA, UUID, TEXT, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.record_mail_test(BYTEA, UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.record_mail_test(BYTEA, UUID, TEXT, TEXT) TO platform_api;


GRANT EXECUTE ON FUNCTION system.allow_mail_send(BIGINT, TEXT) TO worker_api;
GRANT EXECUTE ON FUNCTION system.record_mail_send(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BIGINT) TO worker_api;
