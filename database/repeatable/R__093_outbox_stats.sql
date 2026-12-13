-- R__093：Outbox 状态统计与死信告警数据。

CREATE OR REPLACE FUNCTION api_platform.get_outbox_stats(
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
    r      RECORD;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:outbox:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT
        count(*) FILTER (WHERE status = 'pending')::BIGINT AS pending_count,
        count(*) FILTER (WHERE status = 'processing')::BIGINT AS processing_count,
        count(*) FILTER (WHERE status = 'succeeded')::BIGINT AS succeeded_count,
        count(*) FILTER (WHERE status = 'dead')::BIGINT AS dead_count,
        min(finished_at) FILTER (WHERE status = 'dead') AS oldest_dead_at,
        max(finished_at) FILTER (WHERE status = 'dead') AS latest_dead_at
    INTO r
    FROM system.outbox_events;

    RETURN jsonb_build_object(
        'ok', true,
        'pending', r.pending_count::TEXT,
        'processing', r.processing_count::TEXT,
        'succeeded', r.succeeded_count::TEXT,
        'dead', r.dead_count::TEXT,
        'oldest_dead_at', CASE WHEN r.oldest_dead_at IS NULL THEN NULL
                                ELSE to_char(r.oldest_dead_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
        'latest_dead_at', CASE WHEN r.latest_dead_at IS NULL THEN NULL
                                ELSE to_char(r.latest_dead_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END
    );
END
$function$;
ALTER FUNCTION api_platform.get_outbox_stats(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_outbox_stats(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_outbox_stats(BYTEA, UUID) TO platform_api;
