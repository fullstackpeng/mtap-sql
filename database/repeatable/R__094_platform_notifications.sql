-- R__094：平台站内通知 API。

CREATE OR REPLACE FUNCTION api_platform.list_notifications(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_limit             INTEGER DEFAULT 20,
    p_offset            INTEGER DEFAULT 0,
    p_unread_only       BOOLEAN DEFAULT FALSE,
    p_include_archived  BOOLEAN DEFAULT FALSE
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
    v_total  BIGINT;
    v_unread BIGINT;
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
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_offset IS NULL OR p_offset < 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    SELECT count(*) INTO v_total
    FROM system.platform_notifications AS n
    WHERE n.recipient_member_id = v_member
      AND (n.expires_at IS NULL OR n.expires_at > clock_timestamp())
      AND (NOT p_unread_only OR (n.read_at IS NULL AND n.archived_at IS NULL))
      AND (p_include_archived OR n.archived_at IS NULL);

    SELECT count(*) INTO v_unread
    FROM system.platform_notifications AS n
    WHERE n.recipient_member_id = v_member
      AND n.read_at IS NULL AND n.archived_at IS NULL
      AND (n.expires_at IS NULL OR n.expires_at > clock_timestamp());

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'id', n.id::TEXT, 'event_key', n.event_key, 'category', n.category,
            'title', n.title, 'body', n.body,
            'action_type', n.action_type, 'action_data', n.action_data,
            'created_at', to_char(n.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'read_at', CASE WHEN n.read_at IS NULL THEN NULL
                            ELSE to_char(n.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
            'archived_at', CASE WHEN n.archived_at IS NULL THEN NULL
                                ELSE to_char(n.archived_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
        ) ORDER BY n.created_at DESC, n.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT n0.* FROM system.platform_notifications AS n0
        WHERE n0.recipient_member_id = v_member
          AND (n0.expires_at IS NULL OR n0.expires_at > clock_timestamp())
          AND (NOT p_unread_only OR (n0.read_at IS NULL AND n0.archived_at IS NULL))
          AND (p_include_archived OR n0.archived_at IS NULL)
        ORDER BY n0.created_at DESC, n0.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS n;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'unread', v_unread::TEXT, 'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_platform.list_notifications(BYTEA, UUID, INTEGER, INTEGER, BOOLEAN, BOOLEAN) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.list_notifications(BYTEA, UUID, INTEGER, INTEGER, BOOLEAN, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.list_notifications(BYTEA, UUID, INTEGER, INTEGER, BOOLEAN, BOOLEAN) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.count_unread_notifications(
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
    v_unread BIGINT;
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

    SELECT count(*) INTO v_unread
    FROM system.platform_notifications AS n
    WHERE n.recipient_member_id = v_member
      AND n.read_at IS NULL AND n.archived_at IS NULL
      AND (n.expires_at IS NULL OR n.expires_at > clock_timestamp());

    RETURN jsonb_build_object('ok', true, 'unread', v_unread::TEXT);
END
$function$;
ALTER FUNCTION api_platform.count_unread_notifications(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.count_unread_notifications(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.count_unread_notifications(BYTEA, UUID) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.mark_notification_read(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_notification_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member BIGINT;
    v_id     BIGINT;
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

    UPDATE system.platform_notifications
    SET read_at = coalesce(read_at, clock_timestamp())
    WHERE id = p_notification_id AND recipient_member_id = v_member
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOTIFICATION_NOT_FOUND');
    END IF;
    RETURN jsonb_build_object('ok', true, 'notification_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.mark_notification_read(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.mark_notification_read(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.mark_notification_read(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.mark_notifications_read_all(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_until_id          BIGINT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member BIGINT;
    v_count  INTEGER;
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

    UPDATE system.platform_notifications
    SET read_at = clock_timestamp()
    WHERE recipient_member_id = v_member AND read_at IS NULL
      AND (p_until_id IS NULL OR id <= p_until_id);
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN jsonb_build_object('ok', true, 'marked', v_count);
END
$function$;
ALTER FUNCTION api_platform.mark_notifications_read_all(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.mark_notifications_read_all(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.mark_notifications_read_all(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_platform.archive_notification(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_notification_id   BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth   JSONB;
    v_member BIGINT;
    v_id     BIGINT;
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

    UPDATE system.platform_notifications
    SET archived_at = coalesce(archived_at, clock_timestamp()),
        read_at = coalesce(read_at, clock_timestamp())
    WHERE id = p_notification_id AND recipient_member_id = v_member
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'NOTIFICATION_NOT_FOUND');
    END IF;
    RETURN jsonb_build_object('ok', true, 'notification_id', v_id::TEXT);
END
$function$;
ALTER FUNCTION api_platform.archive_notification(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.archive_notification(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.archive_notification(BYTEA, UUID, BIGINT) TO platform_api;
