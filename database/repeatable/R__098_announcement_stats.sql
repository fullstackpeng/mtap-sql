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
        'audience', v_row.audience,
        'status', v_row.status,
        'platform_read_count', v_platform_reads::TEXT,
        'tenant_read_count', v_tenant_reads::TEXT,
        'tenant_stats', v_tenants
    );
END
$function$;
ALTER FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_announcement_stats(BYTEA, UUID, BIGINT) TO platform_api;
