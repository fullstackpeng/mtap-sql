-- V064：平台与租户站内通知。

CREATE TABLE system.platform_notifications (
    id                  BIGINT GENERATED ALWAYS AS IDENTITY,
    recipient_member_id BIGINT      NOT NULL REFERENCES platform.members (id) ON DELETE RESTRICT,
    event_key           TEXT        NOT NULL,
    category            TEXT        NOT NULL DEFAULT 'system',
    title               TEXT        NOT NULL,
    body                TEXT        NOT NULL,
    action_type         TEXT,
    action_data         JSONB       NOT NULL DEFAULT '{}'::JSONB,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    read_at             TIMESTAMPTZ,
    archived_at         TIMESTAMPTZ,
    expires_at          TIMESTAMPTZ,
    CONSTRAINT pk_platform_notifications PRIMARY KEY (id),
    CONSTRAINT uq_platform_notifications_event UNIQUE (recipient_member_id, event_key),
    CONSTRAINT ck_platform_notifications_title CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    CONSTRAINT ck_platform_notifications_body CHECK (octet_length(body) <= 65536),
    CONSTRAINT ck_platform_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription'
        )
    ),
    CONSTRAINT ck_platform_notifications_action_data CHECK (
        jsonb_typeof(action_data) = 'object' AND octet_length(action_data::TEXT) <= 8192
    ),
    CONSTRAINT ck_platform_notifications_expiry CHECK (expires_at IS NULL OR expires_at > created_at)
);
CREATE INDEX idx_platform_notifications_recipient
    ON system.platform_notifications (recipient_member_id, created_at DESC, id DESC);
CREATE INDEX idx_platform_notifications_unread
    ON system.platform_notifications (recipient_member_id, created_at DESC, id DESC)
    WHERE read_at IS NULL AND archived_at IS NULL;

CREATE TABLE system.tenant_notifications (
    id                  BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id           BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    recipient_member_id BIGINT      NOT NULL,
    event_key           TEXT        NOT NULL,
    category            TEXT        NOT NULL DEFAULT 'system',
    title               TEXT        NOT NULL,
    body                TEXT        NOT NULL,
    action_type         TEXT,
    action_data         JSONB       NOT NULL DEFAULT '{}'::JSONB,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    read_at             TIMESTAMPTZ,
    archived_at         TIMESTAMPTZ,
    expires_at          TIMESTAMPTZ,
    CONSTRAINT pk_tenant_notifications PRIMARY KEY (id),
    CONSTRAINT uq_tenant_notifications_event UNIQUE (tenant_id, recipient_member_id, event_key),
    CONSTRAINT fk_tenant_notifications_member FOREIGN KEY (tenant_id, recipient_member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_tenant_notifications_title CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    CONSTRAINT ck_tenant_notifications_body CHECK (octet_length(body) <= 65536),
    CONSTRAINT ck_tenant_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription'
        )
    ),
    CONSTRAINT ck_tenant_notifications_action_data CHECK (
        jsonb_typeof(action_data) = 'object' AND octet_length(action_data::TEXT) <= 8192
    ),
    CONSTRAINT ck_tenant_notifications_expiry CHECK (expires_at IS NULL OR expires_at > created_at)
);
CREATE INDEX idx_tenant_notifications_recipient
    ON system.tenant_notifications (tenant_id, recipient_member_id, created_at DESC, id DESC);
CREATE INDEX idx_tenant_notifications_unread
    ON system.tenant_notifications (tenant_id, recipient_member_id, created_at DESC, id DESC)
    WHERE read_at IS NULL AND archived_at IS NULL;

ALTER TABLE system.platform_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.platform_notifications FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_platform_notifications_executor ON system.platform_notifications
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE system.tenant_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.tenant_notifications FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_notifications_isolation ON system.tenant_notifications
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE system.platform_notifications OWNER TO db_owner;
ALTER TABLE system.tenant_notifications OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE ON system.platform_notifications TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON system.tenant_notifications TO tenant_executor;
GRANT USAGE ON SEQUENCE system.platform_notifications_id_seq TO platform_executor;
GRANT USAGE ON SEQUENCE system.tenant_notifications_id_seq TO tenant_executor;
REVOKE ALL ON system.platform_notifications, system.tenant_notifications FROM PUBLIC;

CREATE OR REPLACE FUNCTION system.create_platform_notification(
    p_recipient_member_id BIGINT,
    p_event_key           TEXT,
    p_category            TEXT,
    p_title               TEXT,
    p_body                TEXT,
    p_action_type         TEXT DEFAULT NULL,
    p_action_data         JSONB DEFAULT '{}'::JSONB,
    p_expires_at          TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_id BIGINT;
BEGIN
    IF p_recipient_member_id IS NULL OR p_event_key IS NULL OR btrim(p_event_key) = ''
       OR p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    INSERT INTO system.platform_notifications
        (recipient_member_id, event_key, category, title, body, action_type, action_data, expires_at)
    VALUES
        (p_recipient_member_id, btrim(p_event_key), coalesce(p_category, 'system'),
         btrim(p_title), p_body, p_action_type, coalesce(p_action_data, '{}'::JSONB), p_expires_at)
    ON CONFLICT (recipient_member_id, event_key) DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        SELECT n.id INTO v_id FROM system.platform_notifications AS n
        WHERE n.recipient_member_id = p_recipient_member_id AND n.event_key = btrim(p_event_key);
    END IF;

    RETURN jsonb_build_object('ok', true, 'notification_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION system.create_platform_notification(BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.create_platform_notification(BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.create_platform_notification(BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) TO platform_executor, worker_api;

CREATE OR REPLACE FUNCTION system.create_tenant_notification(
    p_tenant_id           BIGINT,
    p_recipient_member_id BIGINT,
    p_event_key           TEXT,
    p_category            TEXT,
    p_title               TEXT,
    p_body                TEXT,
    p_action_type         TEXT DEFAULT NULL,
    p_action_data         JSONB DEFAULT '{}'::JSONB,
    p_expires_at          TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_id BIGINT;
BEGIN
    IF p_tenant_id IS NULL OR p_recipient_member_id IS NULL
       OR p_event_key IS NULL OR btrim(p_event_key) = ''
       OR p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    INSERT INTO system.tenant_notifications
        (tenant_id, recipient_member_id, event_key, category, title, body,
         action_type, action_data, expires_at)
    VALUES
        (p_tenant_id, p_recipient_member_id, btrim(p_event_key), coalesce(p_category, 'system'),
         btrim(p_title), p_body, p_action_type, coalesce(p_action_data, '{}'::JSONB), p_expires_at)
    ON CONFLICT (tenant_id, recipient_member_id, event_key) DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        SELECT n.id INTO v_id FROM system.tenant_notifications AS n
        WHERE n.tenant_id = p_tenant_id
          AND n.recipient_member_id = p_recipient_member_id
          AND n.event_key = btrim(p_event_key);
    END IF;

    RETURN jsonb_build_object('ok', true, 'notification_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION system.create_tenant_notification(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.create_tenant_notification(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.create_tenant_notification(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ) TO tenant_executor;

CREATE OR REPLACE FUNCTION system.notify_outbox_dead(
    p_event_id     UUID,
    p_event_type   TEXT,
    p_error_code   TEXT,
    p_attempt_count INTEGER
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    INSERT INTO system.platform_notifications
        (recipient_member_id, event_key, category, title, body, action_type, action_data)
    SELECT DISTINCT
        m.id,
        'outbox.dead:' || p_event_id::TEXT || ':' || p_attempt_count::TEXT,
        'outbox',
        'Outbox 死信：' || left(p_event_type, 120),
        '事件进入死信，错误码：' || coalesce(p_error_code, 'UNKNOWN'),
        'platform.outbox',
        jsonb_build_object('event_id', p_event_id::TEXT)
    FROM platform.members AS m
    JOIN platform.member_roles AS mr ON mr.member_id = m.id
    JOIN platform.roles AS r ON r.id = mr.role_id AND r.is_enabled AND r.deleted_at IS NULL
    JOIN platform.role_permissions AS rp ON rp.role_id = r.id
    JOIN platform.permissions AS p ON p.id = rp.permission_id
    WHERE m.status = 'active'
      AND p.code = 'platform:outbox:list'
      AND p.is_enabled
    ON CONFLICT (recipient_member_id, event_key) DO NOTHING;
END
$function$;
ALTER FUNCTION system.notify_outbox_dead(UUID, TEXT, TEXT, INTEGER) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.notify_outbox_dead(UUID, TEXT, TEXT, INTEGER) FROM PUBLIC;
