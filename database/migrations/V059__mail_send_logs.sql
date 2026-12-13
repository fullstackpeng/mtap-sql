-- V059：邮件发送记录与邀请邮件限流。

CREATE TABLE system.mail_send_logs (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id     BIGINT,
    invitation_id BIGINT,
    recipient     TEXT        NOT NULL,
    template_code TEXT        NOT NULL,
    status        TEXT        NOT NULL,
    error_code    TEXT,
    actor_user_id BIGINT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_mail_send_logs PRIMARY KEY (id),
    CONSTRAINT ck_mail_send_logs_status CHECK (status IN ('sent', 'failed', 'skipped')),
    CONSTRAINT ck_mail_send_logs_template CHECK (template_code ~ '^[a-z][a-z0-9_.-]{1,63}$')
);
CREATE INDEX idx_mail_send_logs_tenant_created
    ON system.mail_send_logs (tenant_id, created_at DESC, id DESC);
CREATE INDEX idx_mail_send_logs_recipient_created
    ON system.mail_send_logs (lower(recipient), created_at DESC);
CREATE INDEX idx_mail_send_logs_invitation
    ON system.mail_send_logs (invitation_id, created_at DESC);

ALTER TABLE system.mail_send_logs OWNER TO db_owner;
GRANT SELECT, INSERT ON system.mail_send_logs TO platform_executor;
GRANT USAGE ON SEQUENCE system.mail_send_logs_id_seq TO platform_executor;
REVOKE ALL ON system.mail_send_logs FROM PUBLIC;

CREATE OR REPLACE FUNCTION system.allow_mail_send(
    p_tenant_id BIGINT,
    p_recipient TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_tenant_count    BIGINT;
    v_recipient_count BIGINT;
    v_recipient       TEXT;
BEGIN
    IF p_recipient IS NULL OR btrim(p_recipient) = '' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'RECIPIENT_REQUIRED');
    END IF;

    v_recipient := lower(btrim(p_recipient));

    IF p_tenant_id IS NOT NULL THEN
        SELECT count(*) INTO v_tenant_count
        FROM system.mail_send_logs AS l
        WHERE l.tenant_id = p_tenant_id
          AND l.created_at >= clock_timestamp() - interval '10 minutes'
          AND l.status <> 'skipped';
        IF v_tenant_count >= 20 THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'TENANT_RATE_LIMITED');
        END IF;
    END IF;

    SELECT count(*) INTO v_recipient_count
    FROM system.mail_send_logs AS l
    WHERE lower(l.recipient) = v_recipient
      AND l.created_at >= clock_timestamp() - interval '1 hour'
      AND l.status <> 'skipped';
    IF v_recipient_count >= 5 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'RECIPIENT_RATE_LIMITED');
    END IF;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION system.allow_mail_send(BIGINT, TEXT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.allow_mail_send(BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.allow_mail_send(BIGINT, TEXT) TO platform_api;

CREATE OR REPLACE FUNCTION system.record_mail_send(
    p_tenant_id     BIGINT,
    p_invitation_id BIGINT,
    p_recipient     TEXT,
    p_template_code TEXT,
    p_status        TEXT,
    p_error_code    TEXT,
    p_actor_user_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF p_recipient IS NULL OR btrim(p_recipient) = ''
       OR p_template_code IS NULL
       OR p_status IS NULL OR p_status NOT IN ('sent', 'failed', 'skipped') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO system.mail_send_logs
        (tenant_id, invitation_id, recipient, template_code, status, error_code, actor_user_id)
    VALUES
        (p_tenant_id, p_invitation_id, btrim(p_recipient), p_template_code, p_status,
         left(p_error_code, 200), p_actor_user_id);

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION system.record_mail_send(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.record_mail_send(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.record_mail_send(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BIGINT) TO platform_api;
