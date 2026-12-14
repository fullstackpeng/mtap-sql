CREATE OR REPLACE FUNCTION system.announcement_tenant_read_stats(p_announcement_id BIGINT)
RETURNS TABLE (tenant_id BIGINT, read_count BIGINT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
    SELECT r.tenant_id, count(DISTINCT r.user_id)::BIGINT
    FROM system.announcement_receipts AS r
    WHERE r.announcement_id = p_announcement_id AND r.context_type = 'tenant'
    GROUP BY r.tenant_id;
$function$;
ALTER FUNCTION system.announcement_tenant_read_stats(BIGINT) OWNER TO db_owner;
REVOKE ALL ON FUNCTION system.announcement_tenant_read_stats(BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION system.announcement_tenant_read_stats(BIGINT) TO platform_executor;

-- R__098：平台公告阅读统计。

CREATE OR REPLACE FUNCTION api_platform.get_announcement_stats(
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
    v_auth   JSONB;
    v_row    system.announcements%ROWTYPE;
    v_platform_reads BIGINT;
    v_tenant_reads   BIGINT;
    v_tenants JSONB;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT * INTO v_row FROM system.announcements WHERE id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    SELECT count(DISTINCT r.user_id) INTO v_platform_reads
    FROM system.announcement_receipts AS r
    WHERE r.announcement_id = p_announcement_id AND r.context_type = 'platform';

    SELECT coalesce(sum(s.read_count), 0) INTO v_tenant_reads
    FROM system.announcement_tenant_read_stats(p_announcement_id) AS s;

    IF v_row.audience = 'platform' THEN
        v_tenants := '[]'::JSONB;
    ELSE
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'tenant_id', t.id::TEXT,
            'code', t.code,
            'name', t.name,
            'member_count', (
                SELECT count(*) FROM tenant.members AS m
                WHERE m.tenant_id = t.id AND m.status = 'active'
            ),
            'read_count', coalesce((
                SELECT s.read_count FROM system.announcement_tenant_read_stats(p_announcement_id) AS s
                WHERE s.tenant_id = t.id
            ), 0)
        ) ORDER BY t.id), '[]'::JSONB)
        INTO v_tenants
        FROM tenant.tenants AS t
        WHERE t.status = 'active'
          AND (
              v_row.audience = 'all_tenants'
              OR (v_row.audience = 'selected_tenants' AND EXISTS (
                  SELECT 1 FROM system.announcement_targets AS target
                  WHERE target.announcement_id = p_announcement_id
                    AND target.tenant_id = t.id
              ))
          );
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'announcement_id', v_row.id::TEXT,
        'title', v_row.title,
        'body', v_row.body,
        'audience', v_row.audience,
        'status', v_row.status,
        'publish_at', CASE WHEN v_row.publish_at IS NULL THEN NULL
                           ELSE to_char(v_row.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'expires_at', CASE WHEN v_row.expires_at IS NULL THEN NULL
                           ELSE to_char(v_row.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'target_tenant_count', CASE WHEN v_row.audience = 'platform' THEN 0
            ELSE (
                SELECT count(*) FROM tenant.tenants AS t
                WHERE t.status = 'active'
                  AND (
                      v_row.audience = 'all_tenants'
                      OR (v_row.audience = 'selected_tenants' AND EXISTS (
                          SELECT 1 FROM system.announcement_targets AS target
                          WHERE target.announcement_id = p_announcement_id
                            AND target.tenant_id = t.id
                      ))
                  )
            )
        END,
        'attachments', system.platform_announcement_attachments_json(p_announcement_id),
        'platform_read_count', v_platform_reads::TEXT,
        'tenant_read_count', v_tenant_reads::TEXT,
        'tenant_stats', v_tenants,
        'recent_reads', system.announcement_read_details(p_announcement_id, 100)
    );
END
$function$;
ALTER FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) TO platform_api;

CREATE OR REPLACE FUNCTION api_tenant.get_tenant_announcement_stats(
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
    v_auth   JSONB;
    v_row    system.tenant_announcements%ROWTYPE;
    v_reads  BIGINT;
    v_members BIGINT;
    v_recent JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:announcement:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_row FROM system.tenant_announcements
    WHERE tenant_id = p_tenant_id AND id = p_announcement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'ANNOUNCEMENT_NOT_FOUND');
    END IF;

    SELECT count(*) INTO v_reads
    FROM system.tenant_announcement_receipts
    WHERE tenant_id = p_tenant_id AND announcement_id = p_announcement_id;

    SELECT count(*) INTO v_members
    FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id AND m.status = 'active';

    SELECT coalesce(jsonb_agg(
        jsonb_build_object(
            'member_id', r.member_id::TEXT,
            'username', (
                SELECT i.value FROM auth.identities AS i
                WHERE i.user_id = m.user_id AND i.kind = 'username' LIMIT 1
            ),
            'display_name', coalesce(m.display_name, u.display_name),
            'read_at', to_char(r.read_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ) ORDER BY r.read_at DESC
    ), '[]'::JSONB)
    INTO v_recent
    FROM (
        SELECT * FROM system.tenant_announcement_receipts
        WHERE tenant_id = p_tenant_id AND announcement_id = p_announcement_id
        ORDER BY read_at DESC
        LIMIT 100
    ) AS r
    JOIN tenant.members AS m ON m.tenant_id = r.tenant_id AND m.id = r.member_id
    JOIN auth.users AS u ON u.id = m.user_id;

    RETURN jsonb_build_object(
        'ok', true,
        'announcement_id', v_row.id::TEXT,
        'title', v_row.title,
        'body', v_row.body,
        'status', v_row.status,
        'publish_at', CASE WHEN v_row.publish_at IS NULL THEN NULL
                           ELSE to_char(v_row.publish_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'expires_at', CASE WHEN v_row.expires_at IS NULL THEN NULL
                           ELSE to_char(v_row.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'read_count', v_reads::TEXT,
        'member_count', v_members::TEXT,
        'attachments', system.tenant_announcement_attachments_json(p_tenant_id, p_announcement_id),
        'recent_reads', v_recent
    );
END
$function$;
ALTER FUNCTION api_tenant.get_tenant_announcement_stats(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_tenant_announcement_stats(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_tenant_announcement_stats(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
