-- R__097：租户公告读取与管理。

CREATE OR REPLACE FUNCTION api_tenant.list_announcements(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership JSONB;
    v_member     BIGINT;
    v_platform   JSONB;
    v_tenant     JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;
    v_member := (v_membership->>'member_id')::BIGINT;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    v_platform := system.tenant_visible_platform_announcements(
        p_tenant_id, (v_membership->>'user_id')::BIGINT
    );

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT, 'title', a.title, 'body', a.body,
            'published_at', to_char(a.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'expires_at', CASE WHEN a.expires_at IS NULL THEN NULL
                               ELSE to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'read_at', CASE WHEN r.member_id IS NULL THEN NULL
                            ELSE to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'attachments', system.tenant_announcement_attachments_json(a.tenant_id, a.id)
        ) ORDER BY a.publish_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_tenant
    FROM system.tenant_announcements AS a
    LEFT JOIN system.tenant_announcement_receipts AS r
        ON r.tenant_id = a.tenant_id AND r.announcement_id = a.id AND r.member_id = v_member
    WHERE a.tenant_id = p_tenant_id
      AND a.status = 'published'
      AND a.publish_at <= clock_timestamp()
      AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp());

    RETURN jsonb_build_object(
        'ok', true,
        'platform_items', v_platform,
        'tenant_items', v_tenant,
        'member_id', v_member::TEXT
    );
END
$function$;
ALTER FUNCTION api_tenant.list_announcements(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_announcements(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_announcements(BYTEA, UUID, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.mark_announcement_read(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_source_type       TEXT,
    p_announcement_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_membership JSONB;
    v_member     BIGINT;
    v_platform   JSONB;
BEGIN
    v_membership := tenant.resolve_membership(p_access_token_hash, p_tenant_id);
    IF NOT (v_membership->>'ok')::BOOLEAN THEN
        RETURN v_membership;
    END IF;
    v_member := (v_membership->>'member_id')::BIGINT;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    IF p_source_type = 'platform' THEN
        v_platform := system.tenant_visible_platform_announcements(
            p_tenant_id, (v_membership->>'user_id')::BIGINT
        );
        IF NOT EXISTS (
            SELECT 1 FROM jsonb_array_elements(v_platform) AS e
            WHERE (e.value->>'id')::BIGINT = p_announcement_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;

        INSERT INTO system.announcement_receipts
            (announcement_id, user_id, context_type, tenant_id)
        VALUES
            (p_announcement_id, (v_membership->>'user_id')::BIGINT, 'tenant', p_tenant_id)
        ON CONFLICT DO NOTHING;
    ELSIF p_source_type = 'tenant' THEN
        IF NOT EXISTS (
            SELECT 1 FROM system.tenant_announcements AS a
            WHERE a.id = p_announcement_id AND a.tenant_id = p_tenant_id
              AND a.status = 'published'
              AND a.publish_at <= clock_timestamp()
              AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
        END IF;

        INSERT INTO system.tenant_announcement_receipts
            (tenant_id, announcement_id, member_id)
        VALUES
            (p_tenant_id, p_announcement_id, v_member)
        ON CONFLICT DO NOTHING;
    ELSE
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION api_tenant.mark_announcement_read(BYTEA, UUID, BIGINT, TEXT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.mark_announcement_read(BYTEA, UUID, BIGINT, TEXT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.mark_announcement_read(BYTEA, UUID, BIGINT, TEXT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.list_tenant_announcements(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL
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
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset < 0
       OR (p_status IS NOT NULL AND p_status NOT IN ('draft', 'published', 'withdrawn')) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT count(*) INTO v_total FROM system.tenant_announcements AS a
    WHERE a.tenant_id = p_tenant_id AND (p_status IS NULL OR a.status = p_status);

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT, 'title', a.title, 'body', a.body, 'status', a.status,
            'publish_at', CASE WHEN a.publish_at IS NULL THEN NULL
                               ELSE to_char(a.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'expires_at', CASE WHEN a.expires_at IS NULL THEN NULL
                               ELSE to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'version', a.version,
            'attachments', system.tenant_announcement_attachments_json(a.tenant_id, a.id),
            'read_count', (
                SELECT count(*) FROM system.tenant_announcement_receipts AS r
                WHERE r.tenant_id = a.tenant_id AND r.announcement_id = a.id
            ),
            'member_count', (
                SELECT count(*) FROM tenant.members AS m
                WHERE m.tenant_id = a.tenant_id AND m.status = 'active'
            ),
            'created_at', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ) ORDER BY a.created_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT a0.* FROM system.tenant_announcements AS a0
        WHERE a0.tenant_id = p_tenant_id AND (p_status IS NULL OR a0.status = p_status)
        ORDER BY a0.created_at DESC, a0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS a;

    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_tenant.list_tenant_announcements(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_tenant_announcements(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_tenant_announcements(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_tenant_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_title             TEXT,
    p_body              TEXT,
    p_publish_at        TIMESTAMPTZ DEFAULT NULL,
    p_expires_at        TIMESTAMPTZ DEFAULT NULL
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
    IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536
       OR (p_expires_at IS NOT NULL AND p_publish_at IS NOT NULL AND p_expires_at <= p_publish_at) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    INSERT INTO system.tenant_announcements
        (tenant_id, title, body, status, publish_at, expires_at, created_by)
    VALUES
        (p_tenant_id, btrim(p_title), p_body, 'draft', p_publish_at, p_expires_at,
         (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'tenant.announcement.create', 'tenant', v_id, NULL, NULL,
        jsonb_build_object('title', btrim(p_title)), p_request_id
    );

    RETURN jsonb_build_object('ok', true, 'announcement_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_tenant_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_tenant_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_tenant_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_tenant_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT,
    p_title             TEXT,
    p_body              TEXT,
    p_publish_at        TIMESTAMPTZ,
    p_expires_at        TIMESTAMPTZ,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row  system.tenant_announcements%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536
       OR p_version IS NULL OR p_version < 1 THEN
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
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE system.tenant_announcements
    SET title = btrim(p_title), body = p_body, publish_at = p_publish_at,
        expires_at = p_expires_at, version = version + 1, updated_at = clock_timestamp()
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.publish_tenant_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row  system.tenant_announcements%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:publish');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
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
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF v_row.expires_at IS NOT NULL
       AND (v_row.expires_at <= clock_timestamp()
            OR (v_row.publish_at IS NOT NULL AND v_row.expires_at <= v_row.publish_at)) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE system.tenant_announcements
    SET status = 'published',
        publish_at = coalesce(publish_at, clock_timestamp()),
        published_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1, updated_at = clock_timestamp()
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'tenant.announcement.publish', 'tenant', p_announcement_id, NULL,
        jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'published'),
        p_request_id
    );

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'status', 'published', 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.publish_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.publish_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.publish_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.withdraw_tenant_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_announcement_id   BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row  system.tenant_announcements%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:withdraw');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_row FROM system.tenant_announcements
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'published' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE system.tenant_announcements
    SET status = 'withdrawn', version = version + 1, updated_at = clock_timestamp()
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;

    PERFORM tenant.record_organization_event(
        p_tenant_id, (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
        NULL, 'tenant.announcement.withdraw', 'tenant', p_announcement_id, NULL,
        jsonb_build_object('status', 'published'), jsonb_build_object('status', 'withdrawn'),
        p_request_id
    );

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'status', 'withdrawn', 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.withdraw_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.withdraw_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.withdraw_tenant_announcement(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;
