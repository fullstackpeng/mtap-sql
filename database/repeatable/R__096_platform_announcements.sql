-- R__096：平台公告管理与平台成员阅读。

CREATE OR REPLACE FUNCTION system.tenant_visible_platform_announcements(
    p_tenant_id BIGINT,
    p_user_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_items JSONB;
BEGIN
    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT,
            'title', a.title,
            'body', a.body,
            'published_at', to_char(a.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'expires_at', CASE WHEN a.expires_at IS NULL THEN NULL
                               ELSE to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'read_at', CASE WHEN r.id IS NULL THEN NULL
                            ELSE to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'attachments', system.platform_announcement_attachments_json(a.id)
        ) ORDER BY a.publish_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM system.announcements AS a
    LEFT JOIN system.announcement_receipts AS r
        ON r.announcement_id = a.id
       AND r.context_type = 'tenant'
       AND r.tenant_id = p_tenant_id
       AND r.user_id = p_user_id
    WHERE a.status = 'published'
      AND a.publish_at <= clock_timestamp()
      AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())
      AND (
          a.audience = 'all_tenants'
          OR (a.audience = 'selected_tenants' AND EXISTS (
              SELECT 1 FROM system.announcement_targets AS t
              WHERE t.announcement_id = a.id AND t.tenant_id = p_tenant_id
          ))
      );

    RETURN v_items;
END
$function$;
ALTER FUNCTION system.tenant_visible_platform_announcements(BIGINT, BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.tenant_visible_platform_announcements(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.tenant_visible_platform_announcements(BIGINT, BIGINT) TO tenant_executor;

CREATE OR REPLACE FUNCTION api_platform.list_announcements(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset < 0
       OR (p_status IS NOT NULL AND p_status NOT IN ('draft', 'published', 'withdrawn')) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM system.announcements AS a
    WHERE p_status IS NULL OR a.status = p_status;

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT, 'title', a.title, 'body', a.body,
            'audience', a.audience, 'status', a.status,
            'publish_at', CASE WHEN a.publish_at IS NULL THEN NULL
                               ELSE to_char(a.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'expires_at', CASE WHEN a.expires_at IS NULL THEN NULL
                               ELSE to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'version', a.version,
            'target_tenant_ids', (
                SELECT coalesce(jsonb_agg(t.tenant_id::TEXT ORDER BY t.tenant_id), '[]'::JSONB)
                FROM system.announcement_targets AS t WHERE t.announcement_id = a.id
            ),
            'attachments', system.platform_announcement_attachments_json(a.id),
            'platform_read_count', (
                SELECT count(DISTINCT r.user_id) FROM system.announcement_receipts AS r
                WHERE r.announcement_id = a.id AND r.context_type = 'platform'
            ),
            'tenant_read_count', (
                SELECT count(*) FROM (
                    SELECT DISTINCT r.tenant_id, r.user_id
                    FROM system.announcement_receipts AS r
                    WHERE r.announcement_id = a.id AND r.context_type = 'tenant'
                ) AS tr
            ),
            'read_count', (
                SELECT count(DISTINCT r.user_id) FROM system.announcement_receipts AS r
                WHERE r.announcement_id = a.id AND r.context_type = 'platform'
            ) + (
                SELECT count(*) FROM (
                    SELECT DISTINCT r.tenant_id, r.user_id
                    FROM system.announcement_receipts AS r
                    WHERE r.announcement_id = a.id AND r.context_type = 'tenant'
                ) AS tr
            ),
            'created_at', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ) ORDER BY a.created_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT a0.* FROM system.announcements AS a0
        WHERE p_status IS NULL OR a0.status = p_status
        ORDER BY a0.created_at DESC, a0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS a;

    RETURN jsonb_build_object('ok', true, 'items', v_items, 'total', v_total::TEXT,
                              'limit', p_limit, 'offset', p_offset);
END
$function$;
ALTER FUNCTION api_platform.list_announcements(BYTEA, UUID, INTEGER, INTEGER, TEXT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_announcements(BYTEA, UUID, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_announcements(BYTEA, UUID, INTEGER, INTEGER, TEXT) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.create_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_title             TEXT,
    p_body              TEXT,
    p_audience          TEXT,
    p_publish_at        TIMESTAMPTZ DEFAULT NULL,
    p_expires_at        TIMESTAMPTZ DEFAULT NULL,
    p_tenant_ids        JSONB DEFAULT '[]'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_id   BIGINT;
    v_item JSONB;
    v_ids  BIGINT[] := '{}'::BIGINT[];
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536
       OR p_audience IS NULL OR p_audience NOT IN ('platform', 'all_tenants', 'selected_tenants')
       OR p_tenant_ids IS NULL OR jsonb_typeof(p_tenant_ids) <> 'array'
       OR (p_expires_at IS NOT NULL AND p_publish_at IS NOT NULL AND p_expires_at <= p_publish_at) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    IF p_audience = 'selected_tenants' THEN
        IF jsonb_array_length(p_tenant_ids) = 0 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_tenant_ids) AS e LOOP
            IF (v_item #>> '{}') !~ '^[1-9][0-9]*$'
               OR (v_item #>> '{}')::BIGINT = ANY(v_ids)
               OR NOT EXISTS (
                   SELECT 1 FROM tenant.tenants AS t
                   WHERE t.id = (v_item #>> '{}')::BIGINT AND t.status = 'active'
               ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            v_ids := array_append(v_ids, (v_item #>> '{}')::BIGINT);
        END LOOP;
    END IF;

    INSERT INTO system.announcements
        (title, body, audience, status, publish_at, expires_at, created_by)
    VALUES
        (btrim(p_title), p_body, p_audience, 'draft', p_publish_at, p_expires_at,
         (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    IF cardinality(v_ids) > 0 THEN
        INSERT INTO system.announcement_targets (announcement_id, tenant_id)
        SELECT v_id, unnest(v_ids);
    END IF;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.announcement.create', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', v_id::TEXT,
         jsonb_build_object('title', btrim(p_title), 'audience', p_audience));

    RETURN jsonb_build_object('ok', true, 'announcement_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_platform.create_announcement(BYTEA, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.create_announcement(BYTEA, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.create_announcement(BYTEA, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.update_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_announcement_id   BIGINT,
    p_title             TEXT,
    p_body              TEXT,
    p_audience          TEXT,
    p_publish_at        TIMESTAMPTZ,
    p_expires_at        TIMESTAMPTZ,
    p_tenant_ids        JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row  system.announcements%ROWTYPE;
    v_item JSONB;
    v_ids  BIGINT[] := '{}'::BIGINT[];
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:create');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 200
       OR p_body IS NULL OR octet_length(p_body) > 65536
       OR p_audience IS NULL OR p_audience NOT IN ('platform', 'all_tenants', 'selected_tenants')
       OR p_tenant_ids IS NULL OR jsonb_typeof(p_tenant_ids) <> 'array'
       OR (p_expires_at IS NOT NULL AND p_publish_at IS NOT NULL AND p_expires_at <= p_publish_at)
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT * INTO v_row FROM system.announcements
    WHERE id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;
    IF p_audience = 'selected_tenants' THEN
        IF jsonb_array_length(p_tenant_ids) = 0 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        FOR v_item IN SELECT e.value FROM jsonb_array_elements(p_tenant_ids) AS e LOOP
            IF (v_item #>> '{}') !~ '^[1-9][0-9]*$'
               OR (v_item #>> '{}')::BIGINT = ANY(v_ids)
               OR NOT EXISTS (
                   SELECT 1 FROM tenant.tenants AS t
                   WHERE t.id = (v_item #>> '{}')::BIGINT AND t.status = 'active'
               ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            v_ids := array_append(v_ids, (v_item #>> '{}')::BIGINT);
        END LOOP;
    END IF;

    UPDATE system.announcements
    SET title = btrim(p_title), body = p_body, audience = p_audience,
        publish_at = p_publish_at, expires_at = p_expires_at,
        version = version + 1, updated_at = clock_timestamp()
    WHERE id = p_announcement_id;

    DELETE FROM system.announcement_targets WHERE announcement_id = p_announcement_id;
    IF cardinality(v_ids) > 0 THEN
        INSERT INTO system.announcement_targets (announcement_id, tenant_id)
        SELECT p_announcement_id, unnest(v_ids);
    END IF;

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.update_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.update_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.update_announcement(BYTEA, UUID, BIGINT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, JSONB, INTEGER) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.publish_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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
    v_row  system.announcements%ROWTYPE;
    v_targets INTEGER;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:publish');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO v_row FROM system.announcements
    WHERE id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'draft' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    SELECT count(*) INTO v_targets FROM system.announcement_targets
    WHERE announcement_id = p_announcement_id;
    IF v_row.audience = 'selected_tenants' AND v_targets = 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF v_row.expires_at IS NOT NULL
       AND (v_row.expires_at <= clock_timestamp()
            OR (v_row.publish_at IS NOT NULL AND v_row.expires_at <= v_row.publish_at)) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    UPDATE system.announcements
    SET status = 'published',
        publish_at = coalesce(publish_at, clock_timestamp()),
        published_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1,
        updated_at = clock_timestamp()
    WHERE id = p_announcement_id;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, after_data)
    VALUES
        (p_request_id, 'platform.announcement.publish', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', p_announcement_id::TEXT,
         jsonb_build_object('title', v_row.title, 'audience', v_row.audience));

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'status', 'published', 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.publish_announcement(BYTEA, UUID, BIGINT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.publish_announcement(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.publish_announcement(BYTEA, UUID, BIGINT, INTEGER) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.withdraw_announcement(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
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
    v_row  system.announcements%ROWTYPE;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:withdraw');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO v_row FROM system.announcements
    WHERE id = p_announcement_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;
    IF v_row.status <> 'published' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'STATE_CONFLICT');
    END IF;
    IF v_row.version <> p_version THEN
        RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT');
    END IF;

    UPDATE system.announcements
    SET status = 'withdrawn', version = version + 1, updated_at = clock_timestamp()
    WHERE id = p_announcement_id;

    INSERT INTO audit.platform_operations
        (request_id, event_type, outcome, actor_type, actor_user_id, actor_member_id,
         target_type, target_id, before_data, after_data)
    VALUES
        (p_request_id, 'platform.announcement.withdraw', 'success', 'user',
         (v_auth->>'user_id')::BIGINT, (v_auth->>'member_id')::BIGINT,
         'announcement', p_announcement_id::TEXT,
         jsonb_build_object('status', 'published'), jsonb_build_object('status', 'withdrawn'));

    RETURN jsonb_build_object('ok', true, 'announcement_id', p_announcement_id::TEXT,
                              'status', 'withdrawn', 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_platform.withdraw_announcement(BYTEA, UUID, BIGINT, INTEGER) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.withdraw_announcement(BYTEA, UUID, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.withdraw_announcement(BYTEA, UUID, BIGINT, INTEGER) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.list_platform_announcements(
    p_access_token_hash BYTEA,
    p_request_id        UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member BIGINT;
    v_items  JSONB;
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    SELECT m.id INTO v_member FROM platform.members AS m
    WHERE m.user_id = (v_auth->>'user_id')::BIGINT AND m.status = 'active';
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOT_PLATFORM_MEMBER');
    END IF;

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT, 'title', a.title, 'body', a.body,
            'published_at', to_char(a.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'expires_at', CASE WHEN a.expires_at IS NULL THEN NULL
                               ELSE to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'read_at', CASE WHEN r.id IS NULL THEN NULL
                            ELSE to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'attachments', system.platform_announcement_attachments_json(a.id)
        ) ORDER BY a.publish_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM system.announcements AS a
    LEFT JOIN system.announcement_receipts AS r
        ON r.announcement_id = a.id AND r.context_type = 'platform'
       AND r.user_id = (v_auth->>'user_id')::BIGINT
    WHERE a.status = 'published'
      AND a.audience = 'platform'
      AND a.publish_at <= clock_timestamp()
      AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp());

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_platform.list_platform_announcements(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_platform_announcements(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_platform_announcements(BYTEA, UUID) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.mark_announcement_read(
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
BEGIN
    v_auth := auth.verify_access_token(p_access_token_hash, 'platform', p_request_id);
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM system.announcements AS a
        WHERE a.id = p_announcement_id AND a.status = 'published'
          AND a.audience = 'platform'
          AND a.publish_at <= clock_timestamp()
          AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    INSERT INTO system.announcement_receipts (announcement_id, user_id, context_type)
    VALUES (p_announcement_id, (v_auth->>'user_id')::BIGINT, 'platform')
    ON CONFLICT DO NOTHING;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION api_platform.mark_announcement_read(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.mark_announcement_read(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.mark_announcement_read(BYTEA, UUID, BIGINT) TO platform_api;
