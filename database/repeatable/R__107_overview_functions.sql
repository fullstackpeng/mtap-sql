-- R__107：平台运营概览与租户工作台概览（真实统计数据）。
-- 平台概览要求平台菜单查看权限；租户工作台要求 tenant:overview:view。

CREATE OR REPLACE FUNCTION api_platform.get_platform_overview(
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
    v_now  TIMESTAMPTZ := clock_timestamp();
    v_stats JSONB;
    v_trend JSONB;
    v_recent_tenants JSONB;
    v_recent_events JSONB;
    v_tenants_total BIGINT;
    v_tenants_active BIGINT;
    v_tenants_pending BIGINT;
    v_tenants_new_month BIGINT;
    v_subscriptions_total BIGINT;
    v_subscriptions_active BIGINT;
    v_subscriptions_expiring BIGINT;
    v_outbox_pending BIGINT;
    v_outbox_dead BIGINT;
    v_iot_gateways BIGINT;
    v_iot_gateways_online BIGINT;
    v_iot_devices BIGINT;
    v_iot_endpoints BIGINT;
    v_iot_endpoints_online BIGINT;
    v_iot_points BIGINT;
BEGIN
    v_auth := api_platform.require_member_permission(
        p_access_token_hash, p_request_id, 'platform:menu:list');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;

    SELECT count(*),
           count(*) FILTER (WHERE status = 'active'),
           count(*) FILTER (WHERE status = 'pending'),
           count(*) FILTER (
               WHERE created_at >= (date_trunc('month', v_now AT TIME ZONE 'UTC') AT TIME ZONE 'UTC')
           )
    INTO v_tenants_total, v_tenants_active, v_tenants_pending, v_tenants_new_month
    FROM tenant.tenants;

    SELECT count(*),
           count(*) FILTER (
               WHERE s.status = 'open'
                 AND EXISTS (
                     SELECT 1 FROM billing.subscription_periods AS sp
                     WHERE sp.subscription_id = s.id
                       AND sp.status = 'valid'
                       AND sp.starts_at <= v_now AND v_now < sp.ends_at
                 )
           )
    INTO v_subscriptions_total, v_subscriptions_active
    FROM billing.subscriptions AS s;

    SELECT count(DISTINCT s.id) INTO v_subscriptions_expiring
    FROM billing.subscriptions AS s
    JOIN billing.subscription_periods AS sp
      ON sp.subscription_id = s.id
     AND sp.status = 'valid'
     AND sp.starts_at <= v_now
     AND v_now < sp.ends_at
    WHERE s.status = 'open'
      AND sp.ends_at > v_now
      AND sp.ends_at <= v_now + interval '7 days';

    SELECT count(*) FILTER (WHERE status = 'pending'),
           count(*) FILTER (WHERE status = 'dead')
    INTO v_outbox_pending, v_outbox_dead
    FROM system.outbox_events;

    SELECT count(*),
           count(*) FILTER (
               WHERE is_enabled AND last_seen_at IS NOT NULL
                 AND last_seen_at >= v_now - interval '90 seconds'
           )
    INTO v_iot_gateways, v_iot_gateways_online
    FROM iot.gateways;

    SELECT count(*) INTO v_iot_devices FROM iot.devices;

    SELECT count(*),
           count(*) FILTER (WHERE is_enabled AND runtime_status = 'online')
    INTO v_iot_endpoints, v_iot_endpoints_online
    FROM iot.device_endpoints;

    SELECT count(*) INTO v_iot_points FROM iot.data_points;

    v_stats := jsonb_build_object(
        'tenants_total', v_tenants_total::TEXT,
        'tenants_active', v_tenants_active::TEXT,
        'tenants_pending', v_tenants_pending::TEXT,
        'tenants_new_this_month', v_tenants_new_month::TEXT,
        'subscriptions_total', v_subscriptions_total::TEXT,
        'subscriptions_active', v_subscriptions_active::TEXT,
        'subscriptions_expiring_7d', v_subscriptions_expiring::TEXT,
        'outbox_pending', v_outbox_pending::TEXT,
        'outbox_dead', v_outbox_dead::TEXT,
        'iot_gateways', v_iot_gateways::TEXT,
        'iot_gateways_online', v_iot_gateways_online::TEXT,
        'iot_devices', v_iot_devices::TEXT,
        'iot_endpoints', v_iot_endpoints::TEXT,
        'iot_endpoints_online', v_iot_endpoints_online::TEXT,
        'iot_points', v_iot_points::TEXT
    );

    WITH days AS (
        SELECT (date_trunc('day', v_now AT TIME ZONE 'UTC') - make_interval(days => n)) AS day
        FROM generate_series(6, 0, -1) AS n
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'date', to_char(d.day, 'YYYY-MM-DD'),
            'label', to_char(d.day, 'MM-DD'),
            'new_tenants', (
                SELECT count(*)::TEXT FROM tenant.tenants AS t
                WHERE t.created_at >= (d.day AT TIME ZONE 'UTC')
                  AND t.created_at < ((d.day + interval '1 day') AT TIME ZONE 'UTC')
            ),
            'new_subscriptions', (
                SELECT count(*)::TEXT FROM billing.subscriptions AS s
                WHERE s.created_at >= (d.day AT TIME ZONE 'UTC')
                  AND s.created_at < ((d.day + interval '1 day') AT TIME ZONE 'UTC')
            )
        ) ORDER BY d.day
    ), '[]'::JSONB)
    INTO v_trend
    FROM days AS d;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', x.id::TEXT,
            'code', x.code,
            'name', x.name,
            'status', x.status,
            'plan_name', x.plan_name,
            'created_at', iot.json_ts(x.created_at)
        ) ORDER BY x.created_at DESC, x.id DESC
    ), '[]'::JSONB)
    INTO v_recent_tenants
    FROM (
        SELECT t.id, t.code, t.name, t.status, t.created_at,
               (
                   SELECT pl.name
                   FROM billing.subscriptions AS s
                   JOIN billing.subscription_periods AS sp
                     ON sp.subscription_id = s.id AND sp.status = 'valid'
                   JOIN product.plan_versions AS pv ON pv.id = sp.plan_version_id
                   JOIN product.plans AS pl ON pl.id = pv.plan_id
                   WHERE s.tenant_id = t.id AND s.status = 'open'
                   ORDER BY sp.starts_at DESC
                   LIMIT 1
               ) AS plan_name
        FROM tenant.tenants AS t
        ORDER BY t.created_at DESC, t.id DESC
        LIMIT 6
    ) AS x;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id::TEXT,
            'source_code', e.source_code,
            'created_at', iot.json_ts(e.created_at),
            'event_type', e.event_type,
            'outcome', e.outcome,
            'actor_name', e.actor_name,
            'target_type', e.target_type
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB)
    INTO v_recent_events
    FROM (
        SELECT * FROM (
            SELECT o.id, 'platform_operations'::TEXT AS source_code, o.created_at,
                   o.event_type, o.outcome,
                   COALESCE(u.display_name, '系统') AS actor_name,
                   o.target_type
            FROM audit.platform_operations AS o
            LEFT JOIN auth.users AS u ON u.id = o.actor_user_id
            UNION ALL
            SELECT e.id, 'security_events'::TEXT, e.created_at,
                   e.event_type, e.outcome,
                   COALESCE(u.display_name, '系统'), NULL::TEXT
            FROM audit.security_events AS e
            LEFT JOIN auth.users AS u ON u.id = e.user_id
        ) AS all_events
        ORDER BY created_at DESC, id DESC
        LIMIT 8
    ) AS e;

    RETURN jsonb_build_object(
        'ok', true,
        'stats', v_stats,
        'trend', v_trend,
        'recent_tenants', v_recent_tenants,
        'recent_events', v_recent_events
    );
END
$function$;
ALTER FUNCTION api_platform.get_platform_overview(BYTEA, UUID) OWNER TO platform_executor;
REVOKE ALL ON FUNCTION api_platform.get_platform_overview(BYTEA, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_platform.get_platform_overview(BYTEA, UUID) TO platform_api;


CREATE OR REPLACE FUNCTION api_tenant.get_tenant_overview(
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
    v_auth JSONB;
    v_now  TIMESTAMPTZ := clock_timestamp();
    v_tenant JSONB;
    v_subscriptions JSONB;
    v_stats JSONB;
    v_trend JSONB;
    v_recent_events JSONB;
    v_members_total BIGINT;
    v_members_active BIGINT;
    v_members_suspended BIGINT;
    v_members_pending BIGINT;
    v_departments BIGINT;
    v_depth INTEGER;
    v_quota_unlimited BOOLEAN;
    v_quota_limit BIGINT;
    v_quota_used BIGINT;
    v_iot_enabled BOOLEAN;
    v_iot_gateways BIGINT;
    v_iot_gateways_online BIGINT;
    v_iot_devices BIGINT;
    v_iot_endpoints BIGINT;
    v_iot_endpoints_online BIGINT;
    v_iot_points BIGINT;
    v_iot_points_with_value BIGINT;
    v_active_subscriptions BIGINT;
BEGIN
    v_auth := tenant.require_permission(p_access_token_hash, p_tenant_id, 'tenant:overview:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN
        RETURN v_auth;
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT jsonb_build_object(
        'id', t.id::TEXT,
        'code', t.code,
        'name', t.name,
        'status', t.status,
        'created_at', iot.json_ts(t.created_at)
    )
    INTO v_tenant
    FROM tenant.tenants AS t
    WHERE t.id = p_tenant_id;

    SELECT count(*),
           count(*) FILTER (WHERE status = 'active'),
           count(*) FILTER (WHERE status = 'suspended'),
           count(*) FILTER (WHERE status = 'pending')
    INTO v_members_total, v_members_active, v_members_suspended, v_members_pending
    FROM tenant.members
    WHERE tenant_id = p_tenant_id AND status <> 'removed';

    SELECT count(*) INTO v_departments
    FROM tenant.departments
    WHERE tenant_id = p_tenant_id AND deleted_at IS NULL;

    WITH RECURSIVE tree AS (
        SELECT d.id, 1 AS depth
        FROM tenant.departments AS d
        WHERE d.tenant_id = p_tenant_id AND d.parent_id IS NULL AND d.deleted_at IS NULL
        UNION ALL
        SELECT c.id, t.depth + 1
        FROM tenant.departments AS c
        JOIN tree AS t ON c.parent_id = t.id
        WHERE c.tenant_id = p_tenant_id AND c.deleted_at IS NULL AND t.depth < 20
    )
    SELECT COALESCE(max(depth), 0) INTO v_depth FROM tree;

    SELECT q.is_unlimited, q.limit_value
    INTO v_quota_unlimited, v_quota_limit
    FROM billing.resolve_quota(p_tenant_id, 'core', 'members') AS q;

    SELECT u.used_value INTO v_quota_used
    FROM billing.quota_usage AS u
    JOIN product.products AS p ON p.id = u.product_id
    JOIN product.quotas AS q ON q.id = u.quota_id
    WHERE u.tenant_id = p_tenant_id
      AND p.code = 'core'
      AND q.code = 'members'
      AND u.bucket_start = '1970-01-01'::DATE
    LIMIT 1;
    IF v_quota_used IS NULL THEN
        v_quota_used := v_members_active + v_members_suspended + v_members_pending;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id::TEXT,
            'product_code', p.code,
            'product_name', p.name,
            'status', s.status,
            'effective_status', billing.effective_status(s.status, s.id, v_now),
            'plan_name', pl.name,
            'ends_at', iot.json_ts(sp.ends_at)
        ) ORDER BY p.id
    ), '[]'::JSONB),
    count(*) FILTER (
        WHERE s.status = 'open'
          AND EXISTS (
              SELECT 1 FROM billing.subscription_periods AS sp0
              WHERE sp0.subscription_id = s.id
                AND sp0.status = 'valid'
                AND sp0.starts_at <= v_now AND v_now < sp0.ends_at
          )
    )
    INTO v_subscriptions, v_active_subscriptions
    FROM billing.subscriptions AS s
    JOIN product.products AS p ON p.id = s.product_id
    LEFT JOIN LATERAL (
        SELECT sp.plan_version_id, sp.ends_at
        FROM billing.subscription_periods AS sp
        WHERE sp.subscription_id = s.id
          AND sp.status = 'valid'
          AND sp.starts_at <= v_now AND v_now < sp.ends_at
        ORDER BY sp.starts_at DESC
        LIMIT 1
    ) AS sp ON TRUE
    LEFT JOIN product.plan_versions AS pv ON pv.id = sp.plan_version_id
    LEFT JOIN product.plans AS pl ON pl.id = pv.plan_id
    WHERE s.tenant_id = p_tenant_id AND s.status <> 'closed';

    v_iot_enabled := billing.resolve_feature(p_tenant_id, 'iot', 'iot_management');
    IF v_iot_enabled THEN
        SELECT count(*),
               count(*) FILTER (
                   WHERE is_enabled AND last_seen_at IS NOT NULL
                     AND last_seen_at >= v_now - interval '90 seconds'
               )
        INTO v_iot_gateways, v_iot_gateways_online
        FROM iot.gateways
        WHERE tenant_id = p_tenant_id;

        SELECT count(*) INTO v_iot_devices FROM iot.devices WHERE tenant_id = p_tenant_id;

        SELECT count(*),
               count(*) FILTER (WHERE is_enabled AND runtime_status = 'online')
        INTO v_iot_endpoints, v_iot_endpoints_online
        FROM iot.device_endpoints
        WHERE tenant_id = p_tenant_id;

        SELECT count(*) INTO v_iot_points FROM iot.data_points WHERE tenant_id = p_tenant_id;
        SELECT count(*) INTO v_iot_points_with_value FROM iot.point_latest WHERE tenant_id = p_tenant_id;
    ELSE
        v_iot_gateways := 0;
        v_iot_gateways_online := 0;
        v_iot_devices := 0;
        v_iot_endpoints := 0;
        v_iot_endpoints_online := 0;
        v_iot_points := 0;
        v_iot_points_with_value := 0;
    END IF;

    v_stats := jsonb_build_object(
        'members_total', v_members_total::TEXT,
        'members_active', v_members_active::TEXT,
        'members_suspended', v_members_suspended::TEXT,
        'members_pending', v_members_pending::TEXT,
        'departments_count', v_departments::TEXT,
        'organization_depth', v_depth,
        'member_quota', jsonb_build_object(
            'is_unlimited', COALESCE(v_quota_unlimited, FALSE),
            'limit_value', CASE WHEN COALESCE(v_quota_unlimited, FALSE) THEN NULL ELSE COALESCE(v_quota_limit, 0)::TEXT END,
            'used_value', v_quota_used::TEXT
        ),
        'subscriptions_active', v_active_subscriptions::TEXT,
        'iot', jsonb_build_object(
            'enabled', v_iot_enabled,
            'gateways', v_iot_gateways::TEXT,
            'gateways_online', v_iot_gateways_online::TEXT,
            'devices', v_iot_devices::TEXT,
            'endpoints', v_iot_endpoints::TEXT,
            'endpoints_online', v_iot_endpoints_online::TEXT,
            'points', v_iot_points::TEXT,
            'points_with_value', v_iot_points_with_value::TEXT
        )
    );

    WITH days AS (
        SELECT (date_trunc('day', v_now AT TIME ZONE 'UTC') - make_interval(days => n)) AS day
        FROM generate_series(6, 0, -1) AS n
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'date', to_char(d.day, 'YYYY-MM-DD'),
            'label', to_char(d.day, 'MM-DD'),
            'new_members', (
                SELECT count(*)::TEXT FROM tenant.members AS m
                WHERE m.tenant_id = p_tenant_id
                  AND m.created_at >= (d.day AT TIME ZONE 'UTC')
                  AND m.created_at < ((d.day + interval '1 day') AT TIME ZONE 'UTC')
            ),
            'events', (
                (
                    SELECT count(*) FROM tenant.organization_events AS e
                    WHERE e.tenant_id = p_tenant_id
                      AND e.created_at >= (d.day AT TIME ZONE 'UTC')
                      AND e.created_at < ((d.day + interval '1 day') AT TIME ZONE 'UTC')
                ) + (
                    SELECT count(*) FROM tenant.rbac_events AS r
                    WHERE r.tenant_id = p_tenant_id
                      AND r.created_at >= (d.day AT TIME ZONE 'UTC')
                      AND r.created_at < ((d.day + interval '1 day') AT TIME ZONE 'UTC')
                )
            )::TEXT
        ) ORDER BY d.day
    ), '[]'::JSONB)
    INTO v_trend
    FROM days AS d;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id::TEXT,
            'source_code', e.source_code,
            'created_at', iot.json_ts(e.created_at),
            'event_type', e.event_type,
            'outcome', e.outcome,
            'actor_name', e.actor_name
        ) ORDER BY e.created_at DESC, e.id DESC
    ), '[]'::JSONB)
    INTO v_recent_events
    FROM (
        SELECT * FROM (
            SELECT o.id, 'tenant.organization_events'::TEXT AS source_code, o.created_at,
                   o.event_code AS event_type, 'success'::TEXT AS outcome,
                   COALESCE(m.display_name, '系统') AS actor_name
            FROM tenant.organization_events AS o
            LEFT JOIN tenant.members AS m
              ON m.tenant_id = o.tenant_id AND m.id = o.actor_member_id
            WHERE o.tenant_id = p_tenant_id
            UNION ALL
            SELECT r.id, 'tenant.rbac_events'::TEXT, r.created_at,
                   r.event_type, 'success'::TEXT,
                   COALESCE(m.display_name, '系统')
            FROM tenant.rbac_events AS r
            LEFT JOIN tenant.members AS m
              ON m.tenant_id = r.tenant_id AND m.id = r.actor_member_id
            WHERE r.tenant_id = p_tenant_id
            UNION ALL
            SELECT s.id, 'billing.subscription_events'::TEXT, s.created_at,
                   s.event_type, 'success'::TEXT,
                   COALESCE(u.display_name, '平台操作')
            FROM billing.subscription_events AS s
            LEFT JOIN auth.users AS u ON u.id = s.actor_user_id
            WHERE s.tenant_id = p_tenant_id
        ) AS all_events
        ORDER BY created_at DESC, id DESC
        LIMIT 8
    ) AS e;

    RETURN jsonb_build_object(
        'ok', true,
        'tenant', v_tenant,
        'subscriptions', v_subscriptions,
        'stats', v_stats,
        'trend', v_trend,
        'recent_events', v_recent_events
    );
END
$function$;
ALTER FUNCTION api_tenant.get_tenant_overview(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.get_tenant_overview(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.get_tenant_overview(BYTEA, UUID, BIGINT) TO tenant_api;
