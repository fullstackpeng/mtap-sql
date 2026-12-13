-- R__100：公告邮件外发入队与 Worker 校验。

CREATE OR REPLACE FUNCTION system.enqueue_announcement_email_jobs(
    p_announcement_id        BIGINT DEFAULT NULL,
    p_tenant_announcement_id BIGINT DEFAULT NULL,
    p_tenant_id              BIGINT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_row system.announcements%ROWTYPE;
    v_trow system.tenant_announcements%ROWTYPE;
    v_count INTEGER := 0;
    v_inserted INTEGER;
BEGIN
    IF p_announcement_id IS NULL AND p_tenant_announcement_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_announcement_id IS NOT NULL THEN
        SELECT * INTO v_row FROM system.announcements WHERE id = p_announcement_id;
        IF NOT FOUND OR v_row.status <> 'published'
           OR v_row.publish_at > clock_timestamp()
           OR (v_row.expires_at IS NOT NULL AND v_row.expires_at <= clock_timestamp()) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;

        IF v_row.audience = 'platform' AND p_tenant_id IS NULL THEN
            INSERT INTO system.outbox_events
                (event_id, event_type, dedupe_key, payload, max_attempts)
            SELECT gen_random_uuid(), 'email.announcement',
                   'announcement-email:p:' || v_row.id::TEXT || ':' || m.id::TEXT,
                   jsonb_build_object(
                       'announcement_id', v_row.id::TEXT,
                       'tenant_announcement_id', NULL,
                       'tenant_id', NULL,
                       'recipient_member_id', m.id::TEXT,
                       'recipient', i.value,
                       'audience', 'platform'
                   ), 8
            FROM platform.members AS m
            JOIN auth.identities AS i
                ON i.user_id = m.user_id AND i.kind = 'email' AND i.verified_at IS NOT NULL
            WHERE m.status = 'active'
            ON CONFLICT (event_type, dedupe_key) DO NOTHING;
            GET DIAGNOSTICS v_inserted = ROW_COUNT;
            v_count := v_count + v_inserted;
        ELSE
            IF p_tenant_id IS NULL THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            IF v_row.audience = 'selected_tenants' AND NOT EXISTS (
                SELECT 1 FROM system.announcement_targets AS t
                WHERE t.announcement_id = v_row.id AND t.tenant_id = p_tenant_id
            ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
            END IF;

            INSERT INTO system.outbox_events
                (event_id, event_type, dedupe_key, payload, max_attempts)
            SELECT gen_random_uuid(), 'email.announcement',
                   'announcement-email:t:' || v_row.id::TEXT || ':' || m.tenant_id::TEXT
                     || ':' || m.id::TEXT,
                   jsonb_build_object(
                       'announcement_id', v_row.id::TEXT,
                       'tenant_announcement_id', NULL,
                       'tenant_id', m.tenant_id::TEXT,
                       'recipient_member_id', m.id::TEXT,
                       'recipient', i.value,
                       'audience', 'tenant'
                   ), 8
            FROM tenant.members AS m
            JOIN tenant.tenants AS t ON t.id = m.tenant_id AND t.status = 'active'
            JOIN auth.identities AS i
                ON i.user_id = m.user_id AND i.kind = 'email' AND i.verified_at IS NOT NULL
            WHERE m.status = 'active'
              AND m.tenant_id = p_tenant_id
            ON CONFLICT (event_type, dedupe_key) DO NOTHING;
            GET DIAGNOSTICS v_inserted = ROW_COUNT;
            v_count := v_count + v_inserted;
        END IF;
    ELSE
        IF p_tenant_id IS NULL THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        SELECT * INTO v_trow FROM system.tenant_announcements
        WHERE tenant_id = p_tenant_id AND id = p_tenant_announcement_id;
        IF NOT FOUND OR v_trow.status <> 'published'
           OR v_trow.publish_at > clock_timestamp()
           OR (v_trow.expires_at IS NOT NULL AND v_trow.expires_at <= clock_timestamp()) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;

        INSERT INTO system.outbox_events
            (event_id, event_type, dedupe_key, payload, max_attempts)
        SELECT gen_random_uuid(), 'email.announcement',
               'announcement-email:ta:' || v_trow.id::TEXT || ':' || m.tenant_id::TEXT
                 || ':' || m.id::TEXT,
               jsonb_build_object(
                   'announcement_id', NULL,
                   'tenant_announcement_id', v_trow.id::TEXT,
                   'tenant_id', m.tenant_id::TEXT,
                   'recipient_member_id', m.id::TEXT,
                   'recipient', i.value,
                   'audience', 'tenant'
               ), 8
        FROM tenant.members AS m
        JOIN tenant.tenants AS t ON t.id = m.tenant_id AND t.status = 'active'
        JOIN auth.identities AS i
            ON i.user_id = m.user_id AND i.kind = 'email' AND i.verified_at IS NOT NULL
        WHERE m.status = 'active' AND m.tenant_id = p_tenant_id
        ON CONFLICT (event_type, dedupe_key) DO NOTHING;
        GET DIAGNOSTICS v_inserted = ROW_COUNT;
        v_count := v_count + v_inserted;
    END IF;

    RETURN jsonb_build_object('ok', true, 'queued', v_count);
END
$function$;
ALTER FUNCTION system.enqueue_announcement_email_jobs(BIGINT, BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.enqueue_announcement_email_jobs(BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.enqueue_announcement_email_jobs(BIGINT, BIGINT, BIGINT) TO platform_executor, tenant_executor;

CREATE OR REPLACE FUNCTION system.validate_announcement_email(
    p_announcement_id        BIGINT,
    p_tenant_announcement_id BIGINT,
    p_tenant_id              BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_row system.announcements%ROWTYPE;
    v_trow system.tenant_announcements%ROWTYPE;
BEGIN
    IF p_announcement_id IS NOT NULL THEN
        SELECT * INTO v_row FROM system.announcements WHERE id = p_announcement_id;
        IF NOT FOUND OR v_row.status <> 'published'
           OR v_row.publish_at > clock_timestamp()
           OR (v_row.expires_at IS NOT NULL AND v_row.expires_at <= clock_timestamp()) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;
        IF p_tenant_id IS NULL THEN
            IF v_row.audience <> 'platform' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
            END IF;
        ELSE
            IF v_row.audience = 'platform' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
            END IF;
            IF v_row.audience = 'selected_tenants' AND NOT EXISTS (
                SELECT 1 FROM system.announcement_targets AS t
                WHERE t.announcement_id = v_row.id AND t.tenant_id = p_tenant_id
            ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
            END IF;
        END IF;
        RETURN jsonb_build_object(
            'ok', true, 'title', v_row.title, 'body', v_row.body,
            'audience', CASE WHEN p_tenant_id IS NULL THEN 'platform' ELSE 'tenant' END
        );
    END IF;

    IF p_tenant_announcement_id IS NOT NULL AND p_tenant_id IS NOT NULL THEN
        SELECT * INTO v_trow FROM system.tenant_announcements
        WHERE tenant_id = p_tenant_id AND id = p_tenant_announcement_id;
        IF NOT FOUND OR v_trow.status <> 'published'
           OR v_trow.publish_at > clock_timestamp()
           OR (v_trow.expires_at IS NOT NULL AND v_trow.expires_at <= clock_timestamp()) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;
        RETURN jsonb_build_object('ok', true, 'title', v_trow.title, 'body', v_trow.body, 'audience', 'tenant');
    END IF;

    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
END
$function$;
ALTER FUNCTION system.validate_announcement_email(BIGINT, BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.validate_announcement_email(BIGINT, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.validate_announcement_email(BIGINT, BIGINT, BIGINT) TO worker_api;

CREATE OR REPLACE FUNCTION api_platform.send_announcement_email(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_announcement_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_result JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:send_email');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF NOT tenant.session_recently_authenticated((v_auth->>'session_id')::BIGINT, 5) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STALE_CREDENTIAL');
    END IF;

    v_result := system.enqueue_announcement_email_jobs(p_announcement_id, NULL, NULL);
    IF NOT (v_result->>'ok')::BOOLEAN THEN
        RETURN v_result;
    END IF;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.announcement.send_email', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', p_announcement_id::TEXT, v_result);

    RETURN v_result;
END
$function$;
ALTER FUNCTION api_platform.send_announcement_email(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.send_announcement_email(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.send_announcement_email(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.send_tenant_announcement_email(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_result JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:send_email');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    v_result := system.enqueue_announcement_email_jobs(NULL, p_announcement_id, p_tenant_id);
    IF NOT (v_result->>'ok')::BOOLEAN THEN
        RETURN v_result;
    END IF;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'tenant.announcement.send_email', 'tenant', p_announcement_id, NULL,
        NULL, v_result, p_request_id
    );

    RETURN v_result;
END
$function$;
ALTER FUNCTION api_tenant.send_tenant_announcement_email(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.send_tenant_announcement_email(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.send_tenant_announcement_email(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
