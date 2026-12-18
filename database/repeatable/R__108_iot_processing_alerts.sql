-- R__108：IoT 数据加工（表达式/窗口聚合）、数据告警规则执行、告警通知与查询 API。

-- ============ 表达式 AST 辅助函数 ============

CREATE OR REPLACE FUNCTION iot.ast_refs(p_ast JSONB)
RETURNS TEXT[]
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_type TEXT;
    v_refs TEXT[] := ARRAY[]::TEXT[];
    v_child JSONB;
BEGIN
    IF p_ast IS NULL OR jsonb_typeof(p_ast) <> 'object' THEN
        RETURN v_refs;
    END IF;
    v_type := p_ast->>'t';
    IF v_type = 'ref' THEN
        IF p_ast ? 'v' AND p_ast->>'v' IS NOT NULL THEN
            RETURN ARRAY[p_ast->>'v'];
        END IF;
        RETURN v_refs;
    ELSIF v_type = 'un' THEN
        RETURN iot.ast_refs(p_ast->'e');
    ELSIF v_type = 'bin' THEN
        RETURN array_cat(iot.ast_refs(p_ast->'l'), iot.ast_refs(p_ast->'r'));
    ELSIF v_type = 'call' THEN
        IF jsonb_typeof(p_ast->'args') = 'array' THEN
            FOR v_child IN SELECT value FROM jsonb_array_elements(p_ast->'args') LOOP
                v_refs := array_cat(v_refs, iot.ast_refs(v_child));
            END LOOP;
        END IF;
        RETURN v_refs;
    END IF;
    RETURN v_refs;
END
$function$;
ALTER FUNCTION iot.ast_refs(JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.ast_refs(JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.ast_refs(JSONB) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.ast_valid(p_ast JSONB, p_depth INTEGER DEFAULT 0)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_type TEXT;
    v_ref TEXT;
    v_child JSONB;
    v_count INTEGER := 0;
    v_args_len INTEGER;
BEGIN
    IF p_depth > 30 OR p_ast IS NULL OR jsonb_typeof(p_ast) <> 'object' THEN
        RETURN FALSE;
    END IF;
    v_type := p_ast->>'t';
    IF v_type = 'num' THEN
        RETURN COALESCE(p_ast->>'v', '') ~ '^-?[0-9]+(\.[0-9]+)?$';
    ELSIF v_type = 'ref' THEN
        v_ref := p_ast->>'v';
        IF v_ref IS NULL OR char_length(v_ref) NOT BETWEEN 1 AND 200 THEN
            RETURN FALSE;
        END IF;
        RETURN v_ref ~ '^[a-z0-9][a-z0-9_-]{0,63}\.[a-z0-9][a-z0-9_-]{0,63}$'
            OR v_ref ~ '^calc:[a-z0-9][a-z0-9_-]{1,63}$';
    ELSIF v_type = 'un' THEN
        RETURN COALESCE(p_ast->>'op', '') IN ('+', '-')
           AND iot.ast_valid(p_ast->'e', p_depth + 1);
    ELSIF v_type = 'bin' THEN
        RETURN COALESCE(p_ast->>'op', '') IN ('+', '-', '*', '/', '%')
           AND iot.ast_valid(p_ast->'l', p_depth + 1)
           AND iot.ast_valid(p_ast->'r', p_depth + 1);
    ELSIF v_type = 'call' THEN
        IF lower(COALESCE(p_ast->>'fn', '')) NOT IN (
            'abs', 'round', 'ceil', 'floor', 'sqrt', 'pow', 'min', 'max'
        ) THEN
            RETURN FALSE;
        END IF;
        IF jsonb_typeof(p_ast->'args') <> 'array' THEN
            RETURN FALSE;
        END IF;
        v_args_len := jsonb_array_length(p_ast->'args');
        IF v_args_len < 1 OR v_args_len > 8 THEN
            RETURN FALSE;
        END IF;
        FOR v_child IN SELECT value FROM jsonb_array_elements(p_ast->'args') LOOP
            IF NOT iot.ast_valid(v_child, p_depth + 1) THEN
                RETURN FALSE;
            END IF;
        END LOOP;
        RETURN TRUE;
    END IF;
    RETURN FALSE;
END
$function$;
ALTER FUNCTION iot.ast_valid(JSONB, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.ast_valid(JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.ast_valid(JSONB, INTEGER) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.eval_expression(p_ast JSONB, p_ctx JSONB)
RETURNS NUMERIC
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_type TEXT;
    v_left NUMERIC;
    v_right NUMERIC;
    v_val NUMERIC;
    v_args NUMERIC[] := ARRAY[]::NUMERIC[];
    v_ref JSONB;
    v_fn TEXT;
    v_child JSONB;
BEGIN
    IF p_ast IS NULL OR jsonb_typeof(p_ast) <> 'object' THEN
        RETURN NULL;
    END IF;
    v_type := p_ast->>'t';
    IF v_type = 'num' THEN
        RETURN (p_ast->>'v')::NUMERIC;
    ELSIF v_type = 'ref' THEN
        v_ref := p_ctx -> (p_ast->>'v');
        IF v_ref IS NULL OR jsonb_typeof(v_ref) <> 'number' THEN
            RETURN NULL;
        END IF;
        RETURN (v_ref #>> '{}')::NUMERIC;
    ELSIF v_type = 'un' THEN
        v_left := iot.eval_expression(p_ast->'e', p_ctx);
        IF v_left IS NULL THEN RETURN NULL; END IF;
        IF p_ast->>'op' = '-' THEN RETURN -v_left; END IF;
        RETURN v_left;
    ELSIF v_type = 'bin' THEN
        v_left := iot.eval_expression(p_ast->'l', p_ctx);
        v_right := iot.eval_expression(p_ast->'r', p_ctx);
        IF v_left IS NULL OR v_right IS NULL THEN RETURN NULL; END IF;
        IF p_ast->>'op' = '+' THEN RETURN v_left + v_right; END IF;
        IF p_ast->>'op' = '-' THEN RETURN v_left - v_right; END IF;
        IF p_ast->>'op' = '*' THEN RETURN v_left * v_right; END IF;
        IF p_ast->>'op' = '/' THEN
            IF v_right = 0 THEN RETURN NULL; END IF;
            RETURN v_left / v_right;
        END IF;
        IF p_ast->>'op' = '%' THEN
            IF v_right = 0 THEN RETURN NULL; END IF;
            RETURN mod(v_left, v_right);
        END IF;
        RETURN NULL;
    ELSIF v_type = 'call' THEN
        v_fn := lower(COALESCE(p_ast->>'fn', ''));
        FOR v_child IN SELECT value FROM jsonb_array_elements(p_ast->'args') LOOP
            v_val := iot.eval_expression(v_child, p_ctx);
            IF v_val IS NULL THEN RETURN NULL; END IF;
            v_args := array_append(v_args, v_val);
        END LOOP;
        IF v_fn = 'abs' AND array_length(v_args, 1) >= 1 THEN RETURN abs(v_args[1]); END IF;
        IF v_fn = 'round' AND array_length(v_args, 1) >= 1 THEN RETURN round(v_args[1]); END IF;
        IF v_fn = 'ceil' AND array_length(v_args, 1) >= 1 THEN RETURN ceil(v_args[1]); END IF;
        IF v_fn = 'floor' AND array_length(v_args, 1) >= 1 THEN RETURN floor(v_args[1]); END IF;
        IF v_fn = 'sqrt' AND array_length(v_args, 1) >= 1 THEN
            IF v_args[1] < 0 THEN RETURN NULL; END IF;
            RETURN sqrt(v_args[1]);
        END IF;
        IF v_fn = 'pow' AND array_length(v_args, 1) >= 2 THEN RETURN power(v_args[1], v_args[2]); END IF;
        IF v_fn = 'min' AND array_length(v_args, 1) >= 2 THEN
            SELECT min(x) INTO v_val FROM unnest(v_args) AS x;
            RETURN v_val;
        END IF;
        IF v_fn = 'max' AND array_length(v_args, 1) >= 2 THEN
            SELECT max(x) INTO v_val FROM unnest(v_args) AS x;
            RETURN v_val;
        END IF;
        RETURN NULL;
    END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$function$;
ALTER FUNCTION iot.eval_expression(JSONB, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.eval_expression(JSONB, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.eval_expression(JSONB, JSONB) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.validate_virtual_point(
    p_tenant_id    BIGINT,
    p_device_id    BIGINT,
    p_code         TEXT,
    p_rule_type    TEXT,
    p_ast          JSONB,
    p_window_source TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_refs TEXT[];
    v_ref TEXT;
    v_vcode TEXT;
    v_ep TEXT;
    v_pc TEXT;
    v_cycle BOOLEAN := FALSE;
BEGIN
    IF p_rule_type = 'expression' THEN
        IF p_ast IS NULL OR NOT iot.ast_valid(p_ast, 0) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_refs := iot.ast_refs(p_ast);
    ELSIF p_rule_type = 'window_aggregate' THEN
        IF p_window_source IS NULL
           OR p_window_source !~ '^[a-z0-9][a-z0-9_-]{0,63}\.[a-z0-9][a-z0-9_-]{0,63}$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_refs := ARRAY[p_window_source];
    ELSE
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOREACH v_ref IN ARRAY COALESCE(v_refs, ARRAY[]::TEXT[]) LOOP
        IF v_ref LIKE 'calc:%' THEN
            IF p_rule_type <> 'expression' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            v_vcode := substring(v_ref from 6);
            IF v_vcode = p_code THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            IF NOT EXISTS (
                SELECT 1 FROM iot.data_points AS dp
                WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
                  AND dp.point_kind = 'virtual' AND dp.code = v_vcode
            ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
        ELSE
            v_ep := split_part(v_ref, '.', 1);
            v_pc := split_part(v_ref, '.', 2);
            IF v_ref !~ '^[a-z0-9][a-z0-9_-]{0,63}\.[a-z0-9][a-z0-9_-]{0,63}$'
               OR v_ep = '' OR v_pc = '' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            IF NOT EXISTS (
                SELECT 1
                FROM iot.data_points AS dp
                JOIN iot.device_endpoints AS e
                  ON e.tenant_id = dp.tenant_id AND e.id = dp.endpoint_id
                WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
                  AND dp.point_kind = 'raw'
                  AND e.code = v_ep AND dp.code = v_pc
            ) THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
        END IF;
    END LOOP;

    IF p_rule_type = 'expression' THEN
        WITH RECURSIVE edges AS (
            SELECT dp.code AS src, substring(r.ref from 6) AS dst
            FROM iot.data_points AS dp
            CROSS JOIN LATERAL unnest(iot.ast_refs(dp.expression_ast)) AS r(ref)
            WHERE dp.tenant_id = p_tenant_id
              AND dp.device_id = p_device_id
              AND dp.point_kind = 'virtual'
              AND dp.code <> p_code
              AND r.ref LIKE 'calc:%'
            UNION ALL
            SELECT p_code, substring(r.ref from 6)
            FROM unnest(iot.ast_refs(p_ast)) AS r(ref)
            WHERE r.ref LIKE 'calc:%'
        ), chain AS (
            SELECT dst FROM edges WHERE src = p_code
            UNION
            SELECT e.dst FROM edges AS e JOIN chain AS c ON e.src = c.dst
        )
        SELECT EXISTS (SELECT 1 FROM chain WHERE dst = p_code) INTO v_cycle;
        IF v_cycle THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    END IF;

    RETURN jsonb_build_object('ok', true);
END
$function$;
ALTER FUNCTION iot.validate_virtual_point(BIGINT, BIGINT, TEXT, TEXT, JSONB, TEXT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.validate_virtual_point(BIGINT, BIGINT, TEXT, TEXT, JSONB, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.validate_virtual_point(BIGINT, BIGINT, TEXT, TEXT, JSONB, TEXT) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.refresh_virtual_points(p_tenant_id BIGINT, p_device_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_now TIMESTAMPTZ := clock_timestamp();
    v_original JSONB;
    v_final JSONB := '{}'::JSONB;
    v_ctx JSONB;
    v_vp RECORD;
    v_pass INTEGER;
    v_changed_flag BOOLEAN;
    v_val NUMERIC;
    v_new JSONB;
    v_quality TEXT;
    v_prev JSONB;
    v_changed JSONB := '[]'::JSONB;
    v_source_id BIGINT;
    v_ep TEXT;
    v_pc TEXT;
    v_old_value JSONB;
    v_old_quality TEXT;
    v_old_has BOOLEAN;
BEGIN
    IF p_tenant_id IS NULL OR p_device_id IS NULL
       OR NOT billing.resolve_feature(p_tenant_id, 'iot', 'iot_processing') THEN
        RETURN '[]'::JSONB;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM iot.data_points AS dp
        WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
          AND dp.point_kind = 'virtual' AND dp.is_enabled
    ) THEN
        RETURN '[]'::JSONB;
    END IF;

    SELECT COALESCE(jsonb_object_agg(
        dp.code,
        jsonb_build_object(
            'value', COALESCE(l.value, 'null'::JSONB),
            'quality', COALESCE(l.quality, 'unknown'),
            'has', l.point_id IS NOT NULL
        )
    ), '{}'::JSONB)
    INTO v_original
    FROM iot.data_points AS dp
    LEFT JOIN iot.point_latest AS l
      ON l.tenant_id = dp.tenant_id AND l.point_id = dp.id
    WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
      AND dp.point_kind = 'virtual' AND dp.is_enabled;

    SELECT COALESCE(jsonb_object_agg(
        e.code || '.' || dp.code,
        COALESCE(l.value, 'null'::JSONB)
    ), '{}'::JSONB)
    INTO v_ctx
    FROM iot.data_points AS dp
    JOIN iot.device_endpoints AS e
      ON e.tenant_id = dp.tenant_id AND e.id = dp.endpoint_id
    LEFT JOIN iot.point_latest AS l
      ON l.tenant_id = dp.tenant_id AND l.point_id = dp.id
    WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
      AND dp.point_kind = 'raw' AND dp.is_enabled;

    SELECT v_ctx || COALESCE(jsonb_object_agg(
        'calc:' || dp.code,
        COALESCE(l.value, 'null'::JSONB)
    ), '{}'::JSONB)
    INTO v_ctx
    FROM iot.data_points AS dp
    LEFT JOIN iot.point_latest AS l
      ON l.tenant_id = dp.tenant_id AND l.point_id = dp.id
    WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
      AND dp.point_kind = 'virtual' AND dp.is_enabled;

    -- 先计算窗口聚合点位（来源为原始点位历史）
    FOR v_vp IN
        SELECT * FROM iot.data_points AS dp
        WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
          AND dp.point_kind = 'virtual' AND dp.is_enabled
          AND dp.rule_type = 'window_aggregate'
        ORDER BY dp.id
    LOOP
        v_ep := split_part(v_vp.window_source, '.', 1);
        v_pc := split_part(v_vp.window_source, '.', 2);
        SELECT dp.id INTO v_source_id
        FROM iot.data_points AS dp
        JOIN iot.device_endpoints AS e
          ON e.tenant_id = dp.tenant_id AND e.id = dp.endpoint_id
        WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
          AND dp.point_kind = 'raw' AND e.code = v_ep AND dp.code = v_pc
        LIMIT 1;

        v_val := NULL;
        IF v_source_id IS NOT NULL THEN
            SELECT CASE v_vp.aggregate_func
                WHEN 'avg' THEN avg((h.value #>> '{}')::NUMERIC)
                WHEN 'min' THEN min((h.value #>> '{}')::NUMERIC)
                WHEN 'max' THEN max((h.value #>> '{}')::NUMERIC)
                WHEN 'sum' THEN sum((h.value #>> '{}')::NUMERIC)
                WHEN 'count' THEN count(*)
                WHEN 'last' THEN (array_agg((h.value #>> '{}')::NUMERIC ORDER BY h.collected_at DESC, h.id DESC))[1]
                WHEN 'first' THEN (array_agg((h.value #>> '{}')::NUMERIC ORDER BY h.collected_at ASC, h.id ASC))[1]
                ELSE NULL
            END
            INTO v_val
            FROM iot.point_history AS h
            WHERE h.tenant_id = p_tenant_id AND h.point_id = v_source_id
              AND h.collected_at >= v_now - make_interval(secs => v_vp.window_seconds)
              AND h.collected_at <= v_now
              AND jsonb_typeof(h.value) = 'number';
            IF v_vp.aggregate_func = 'count' AND v_val IS NULL THEN
                v_val := 0;
            END IF;
        END IF;

        v_new := CASE WHEN v_val IS NULL THEN 'null'::JSONB ELSE to_jsonb(v_val) END;
        v_quality := CASE WHEN v_val IS NULL THEN 'bad' ELSE 'good' END;
        v_final := jsonb_set(
            v_final,
            ARRAY[v_vp.code],
            jsonb_build_object('value', v_new, 'quality', v_quality),
            true
        );
        v_ctx := jsonb_set(v_ctx, ARRAY['calc:' || v_vp.code], v_new, true);
    END LOOP;

    -- 表达式点位最多 6 轮，兼容点位间引用
    FOR v_pass IN 1..6 LOOP
        v_changed_flag := FALSE;
        FOR v_vp IN
            SELECT * FROM iot.data_points AS dp
            WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
              AND dp.point_kind = 'virtual' AND dp.is_enabled
              AND dp.rule_type = 'expression'
            ORDER BY dp.id
        LOOP
            v_val := iot.eval_expression(v_vp.expression_ast, v_ctx);
            v_new := CASE WHEN v_val IS NULL THEN 'null'::JSONB ELSE to_jsonb(v_val) END;
            v_quality := CASE WHEN v_val IS NULL THEN 'bad' ELSE 'good' END;
            v_prev := v_final -> v_vp.code;
            IF v_prev IS DISTINCT FROM jsonb_build_object('value', v_new, 'quality', v_quality) THEN
                v_changed_flag := TRUE;
            END IF;
            v_final := jsonb_set(
                v_final,
                ARRAY[v_vp.code],
                jsonb_build_object('value', v_new, 'quality', v_quality),
                true
            );
            v_ctx := jsonb_set(v_ctx, ARRAY['calc:' || v_vp.code], v_new, true);
        END LOOP;
        IF NOT v_changed_flag AND v_pass > 1 THEN
            EXIT;
        END IF;
    END LOOP;

    FOR v_vp IN
        SELECT dp.id, dp.code
        FROM iot.data_points AS dp
        WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
          AND dp.point_kind = 'virtual' AND dp.is_enabled
        ORDER BY dp.id
    LOOP
        IF v_final ? v_vp.code THEN
            v_new := v_final -> v_vp.code -> 'value';
            v_quality := v_final -> v_vp.code ->> 'quality';
            v_old_value := v_original -> v_vp.code -> 'value';
            v_old_quality := v_original -> v_vp.code ->> 'quality';
            v_old_has := COALESCE((v_original -> v_vp.code ->> 'has')::BOOLEAN, FALSE);
            IF NOT v_old_has OR v_old_value IS DISTINCT FROM v_new
               OR v_old_quality IS DISTINCT FROM v_quality THEN
                INSERT INTO iot.point_latest
                    (tenant_id, point_id, device_id, endpoint_id, value, quality,
                     collected_at, received_at)
                SELECT p_tenant_id, dp.id, dp.device_id, dp.endpoint_id,
                       v_new, v_quality, v_now, v_now
                FROM iot.data_points AS dp
                WHERE dp.tenant_id = p_tenant_id AND dp.id = v_vp.id
                ON CONFLICT (tenant_id, point_id) DO UPDATE
                SET value = EXCLUDED.value,
                    quality = EXCLUDED.quality,
                    collected_at = EXCLUDED.collected_at,
                    received_at = EXCLUDED.received_at,
                    updated_at = clock_timestamp();
                v_changed := v_changed || to_jsonb(v_vp.id::TEXT);
            END IF;
        END IF;
    END LOOP;

    RETURN v_changed;
END
$function$;
ALTER FUNCTION iot.refresh_virtual_points(BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.refresh_virtual_points(BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.refresh_virtual_points(BIGINT, BIGINT) TO tenant_executor;

-- ============ 告警规则执行与通知 ============

CREATE OR REPLACE FUNCTION iot.notify_alert_event(
    p_tenant_id BIGINT,
    p_rule      iot.alert_rules,
    p_alert     iot.alerts,
    p_event     TEXT,
    p_value     JSONB
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_recipient RECORD;
    v_title TEXT;
    v_body TEXT;
    v_severity_label TEXT;
    v_target TEXT;
    v_value_text TEXT;
    v_event_key TEXT;
    v_email_key TEXT;
    v_now_text TEXT;
BEGIN
    v_severity_label := CASE p_rule.severity
        WHEN 'critical' THEN '严重'
        WHEN 'warning' THEN '警告'
        ELSE '提醒'
    END;
    v_target := COALESCE(
        p_alert.point_name || '（' || p_alert.point_code || '）',
        p_alert.endpoint_name || '（' || p_alert.endpoint_code || '）',
        p_alert.endpoint_code,
        p_alert.point_code,
        '-'
    );
    v_value_text := COALESCE(left(p_value #>> '{}', 100), '-');
    v_now_text := to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS') || ' UTC';

    IF p_event = 'resolved' THEN
        v_title := '[已恢复] IoT 告警恢复：' || p_rule.name;
        v_body := '租户 IoT 告警已恢复：' || p_rule.name
            || E'\n设备：' || COALESCE(p_alert.device_name, p_alert.device_code, '-')
            || E'\n目标：' || v_target
            || E'\n恢复值：' || v_value_text
            || E'\n恢复时间：' || v_now_text;
    ELSIF p_event = 'repeat' THEN
        v_title := '[' || v_severity_label || '] IoT 告警持续：' || p_rule.name;
        v_body := 'IoT 告警持续满足条件：' || p_rule.name
            || E'\n设备：' || COALESCE(p_alert.device_name, p_alert.device_code, '-')
            || E'\n目标：' || v_target
            || E'\n最新值：' || v_value_text
            || E'\n告警时间：' || v_now_text;
    ELSE
        v_title := '[' || v_severity_label || '] IoT 告警触发：' || p_rule.name;
        v_body := 'IoT 告警已触发：' || p_rule.name
            || E'\n设备：' || COALESCE(p_alert.device_name, p_alert.device_code, '-')
            || E'\n目标：' || v_target
            || E'\n触发值：' || v_value_text
            || E'\n触发时间：' || v_now_text;
    END IF;

    v_event_key := 'iot.alert:' || p_alert.id::TEXT || ':' || p_event;
    IF p_event = 'repeat' THEN
        v_event_key := v_event_key || ':'
            || floor(extract(epoch FROM clock_timestamp()) * 1000)::BIGINT::TEXT;
    END IF;

    FOR v_recipient IN
        SELECT m.id, m.user_id, COALESCE(m.display_name, '成员') AS display_name,
               (
                   SELECT i.value
                   FROM auth.identities AS i
                   WHERE i.user_id = m.user_id AND i.kind = 'email' AND i.verified_at IS NOT NULL
                   ORDER BY i.id DESC
                   LIMIT 1
               ) AS email
        FROM tenant.members AS m
        WHERE m.tenant_id = p_tenant_id AND m.status = 'active'
          AND (
              (
                  jsonb_array_length(p_rule.recipient_member_ids) > 0
                  AND m.id IN (
                      SELECT (x)::BIGINT
                      FROM jsonb_array_elements_text(p_rule.recipient_member_ids) AS x
                  )
              )
              OR (
                  jsonb_array_length(p_rule.recipient_member_ids) = 0
                  AND EXISTS (
                      SELECT 1
                      FROM tenant.member_roles AS mr
                      JOIN tenant.roles AS r
                        ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
                       AND r.is_enabled AND r.deleted_at IS NULL
                      WHERE mr.tenant_id = m.tenant_id AND mr.member_id = m.id
                        AND r.code IN ('tenant_owner', 'tenant_admin')
                  )
              )
          )
    LOOP
        IF p_rule.notify_in_app THEN
            PERFORM system.create_tenant_notification(
                p_tenant_id,
                v_recipient.id,
                v_event_key,
                'iot',
                left(v_title, 200),
                left(v_body, 4000),
                'iot.alert',
                jsonb_build_object(
                    'alert_id', p_alert.id::TEXT,
                    'rule_id', p_alert.rule_id::TEXT,
                    'device_id', p_alert.device_id::TEXT,
                    'status', p_alert.status,
                    'event', p_event
                ),
                NULL
            );
        END IF;

        IF p_rule.notify_email AND v_recipient.email IS NOT NULL THEN
            v_email_key := v_event_key || ':email:' || v_recipient.id::TEXT;
            PERFORM system.enqueue_event(
                gen_random_uuid(),
                'email.iot_alert',
                v_email_key,
                jsonb_build_object(
                    'tenant_id', p_tenant_id::TEXT,
                    'alert_id', p_alert.id::TEXT,
                    'rule_id', p_alert.rule_id::TEXT,
                    'recipient_member_id', v_recipient.id::TEXT,
                    'recipient', v_recipient.email,
                    'title', left(v_title, 200),
                    'body', left(v_body, 4000),
                    'event', p_event
                ),
                NULL,
                8
            );
        END IF;
    END LOOP;
END
$function$;
ALTER FUNCTION iot.notify_alert_event(BIGINT, iot.alert_rules, iot.alerts, TEXT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.notify_alert_event(BIGINT, iot.alert_rules, iot.alerts, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.notify_alert_event(BIGINT, iot.alert_rules, iot.alerts, TEXT, JSONB) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.evaluate_alert_rule(
    p_rule      iot.alert_rules,
    p_condition BOOLEAN,
    p_value     JSONB,
    p_at        TIMESTAMPTZ
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_state iot.alert_rule_state%ROWTYPE;
    v_alert iot.alerts%ROWTYPE;
    v_count INTEGER;
    v_started TIMESTAMPTZ;
    v_ready BOOLEAN;
    v_device_code TEXT;
    v_device_name TEXT;
    v_point_code TEXT;
    v_point_name TEXT;
    v_point_kind TEXT;
    v_endpoint_code TEXT;
    v_endpoint_name TEXT;
BEGIN
    IF p_rule.id IS NULL OR NOT p_rule.is_enabled THEN
        RETURN;
    END IF;

    INSERT INTO iot.alert_rule_state (rule_id, tenant_id)
    VALUES (p_rule.id, p_rule.tenant_id)
    ON CONFLICT (rule_id) DO NOTHING;
    SELECT * INTO v_state
    FROM iot.alert_rule_state
    WHERE rule_id = p_rule.id
    FOR UPDATE;

    IF p_condition THEN
        v_count := v_state.consecutive_count + 1;
        v_started := COALESCE(v_state.condition_started_at, p_at);
        v_ready := v_count >= p_rule.consecutive_count
            AND (
                p_rule.duration_seconds = 0
                OR p_at - v_started >= make_interval(secs => p_rule.duration_seconds)
            );

        IF v_state.active_alert_id IS NULL THEN
            IF v_ready THEN
                v_device_code := NULL;
                v_device_name := NULL;
                v_point_code := NULL;
                v_point_name := NULL;
                v_point_kind := NULL;
                v_endpoint_code := NULL;
                v_endpoint_name := NULL;
                IF p_rule.target_type = 'point' THEN
                    SELECT d.code, d.name, dp.code, dp.name, dp.point_kind, e.code, e.name
                    INTO v_device_code, v_device_name, v_point_code, v_point_name,
                         v_point_kind, v_endpoint_code, v_endpoint_name
                    FROM iot.data_points AS dp
                    JOIN iot.devices AS d
                      ON d.tenant_id = dp.tenant_id AND d.id = dp.device_id
                    LEFT JOIN iot.device_endpoints AS e
                      ON e.tenant_id = dp.tenant_id AND e.id = dp.endpoint_id
                    WHERE dp.tenant_id = p_rule.tenant_id AND dp.id = p_rule.target_point_id;
                ELSE
                    SELECT d.code, d.name, e.code, e.name
                    INTO v_device_code, v_device_name, v_endpoint_code, v_endpoint_name
                    FROM iot.device_endpoints AS e
                    JOIN iot.devices AS d
                      ON d.tenant_id = e.tenant_id AND d.id = e.device_id
                    WHERE e.tenant_id = p_rule.tenant_id AND e.id = p_rule.target_endpoint_id;
                END IF;

                INSERT INTO iot.alerts
                    (tenant_id, rule_id, rule_name, device_id, device_code, device_name,
                     target_type, point_id, point_code, point_name, point_kind,
                     endpoint_id, endpoint_code, endpoint_name,
                     severity, status, trigger_value, triggered_at)
                VALUES
                    (p_rule.tenant_id, p_rule.id, p_rule.name, p_rule.device_id,
                     v_device_code, v_device_name,
                     p_rule.target_type, p_rule.target_point_id,
                     v_point_code, v_point_name, v_point_kind,
                     p_rule.target_endpoint_id, v_endpoint_code, v_endpoint_name,
                     p_rule.severity, 'active', p_value, p_at)
                RETURNING * INTO v_alert;

                UPDATE iot.alert_rule_state
                SET consecutive_count = v_count,
                    condition_started_at = v_started,
                    active_alert_id = v_alert.id,
                    last_notified_at = p_at,
                    updated_at = clock_timestamp()
                WHERE rule_id = p_rule.id;

                PERFORM iot.notify_alert_event(
                    p_rule.tenant_id, p_rule, v_alert, 'triggered', p_value
                );
            ELSE
                UPDATE iot.alert_rule_state
                SET consecutive_count = v_count,
                    condition_started_at = v_started,
                    updated_at = clock_timestamp()
                WHERE rule_id = p_rule.id;
            END IF;
        ELSE
            UPDATE iot.alert_rule_state
            SET consecutive_count = v_count,
                condition_started_at = v_started,
                updated_at = clock_timestamp()
            WHERE rule_id = p_rule.id;

            IF v_ready AND p_rule.cooldown_seconds > 0
               AND (
                   v_state.last_notified_at IS NULL
                   OR p_at >= v_state.last_notified_at + make_interval(secs => p_rule.cooldown_seconds)
               ) THEN
                SELECT * INTO v_alert FROM iot.alerts
                WHERE tenant_id = p_rule.tenant_id AND id = v_state.active_alert_id;
                IF FOUND THEN
                    UPDATE iot.alert_rule_state
                    SET last_notified_at = p_at, updated_at = clock_timestamp()
                    WHERE rule_id = p_rule.id;
                    PERFORM iot.notify_alert_event(
                        p_rule.tenant_id, p_rule, v_alert, 'repeat', p_value
                    );
                END IF;
            END IF;
        END IF;
    ELSE
        UPDATE iot.alert_rule_state
        SET consecutive_count = 0,
            condition_started_at = NULL,
            updated_at = clock_timestamp()
        WHERE rule_id = p_rule.id;

        IF v_state.active_alert_id IS NOT NULL THEN
            UPDATE iot.alerts
            SET status = 'resolved',
                resolved_at = p_at,
                resolved_value = p_value
            WHERE tenant_id = p_rule.tenant_id AND id = v_state.active_alert_id
            RETURNING * INTO v_alert;

            UPDATE iot.alert_rule_state
            SET active_alert_id = NULL,
                last_notified_at = NULL,
                updated_at = clock_timestamp()
            WHERE rule_id = p_rule.id;

            IF p_rule.notify_on_resolve AND v_alert.id IS NOT NULL THEN
                PERFORM iot.notify_alert_event(
                    p_rule.tenant_id, p_rule, v_alert, 'resolved', p_value
                );
            END IF;
        END IF;
    END IF;
END
$function$;
ALTER FUNCTION iot.evaluate_alert_rule(iot.alert_rules, BOOLEAN, JSONB, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.evaluate_alert_rule(iot.alert_rules, BOOLEAN, JSONB, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.evaluate_alert_rule(iot.alert_rules, BOOLEAN, JSONB, TIMESTAMPTZ) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.evaluate_point_alerts(
    p_tenant_id BIGINT,
    p_point_id  BIGINT,
    p_value     JSONB,
    p_quality   TEXT,
    p_at        TIMESTAMPTZ DEFAULT clock_timestamp()
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_rule iot.alert_rules%ROWTYPE;
    v_cond BOOLEAN;
    v_num NUMERIC;
    v_evaluated INTEGER := 0;
BEGIN
    IF p_tenant_id IS NULL OR p_point_id IS NULL
       OR NOT billing.resolve_feature(p_tenant_id, 'iot', 'iot_alerting') THEN
        RETURN 0;
    END IF;
    FOR v_rule IN
        SELECT * FROM iot.alert_rules
        WHERE tenant_id = p_tenant_id
          AND target_type = 'point'
          AND target_point_id = p_point_id
          AND is_enabled
        ORDER BY id
    LOOP
        v_cond := FALSE;
        IF p_quality = 'good' AND p_value IS NOT NULL
           AND jsonb_typeof(p_value) = 'number' THEN
            v_num := (p_value #>> '{}')::NUMERIC;
            IF v_rule.operator = 'gt' THEN v_cond := v_num > v_rule.threshold_value;
            ELSIF v_rule.operator = 'gte' THEN v_cond := v_num >= v_rule.threshold_value;
            ELSIF v_rule.operator = 'lt' THEN v_cond := v_num < v_rule.threshold_value;
            ELSIF v_rule.operator = 'lte' THEN v_cond := v_num <= v_rule.threshold_value;
            ELSIF v_rule.operator = 'eq' THEN v_cond := v_num = v_rule.threshold_value;
            ELSIF v_rule.operator = 'neq' THEN v_cond := v_num <> v_rule.threshold_value;
            ELSIF v_rule.operator = 'between' THEN
                v_cond := v_num >= v_rule.threshold_value AND v_num <= v_rule.threshold_value_max;
            END IF;
        END IF;
        PERFORM iot.evaluate_alert_rule(v_rule, v_cond, p_value, p_at);
        v_evaluated := v_evaluated + 1;
    END LOOP;
    RETURN v_evaluated;
END
$function$;
ALTER FUNCTION iot.evaluate_point_alerts(BIGINT, BIGINT, JSONB, TEXT, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.evaluate_point_alerts(BIGINT, BIGINT, JSONB, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.evaluate_point_alerts(BIGINT, BIGINT, JSONB, TEXT, TIMESTAMPTZ) TO tenant_executor;

CREATE OR REPLACE FUNCTION iot.evaluate_endpoint_alerts(
    p_tenant_id   BIGINT,
    p_endpoint_id BIGINT,
    p_status      TEXT,
    p_at          TIMESTAMPTZ DEFAULT clock_timestamp()
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_rule iot.alert_rules%ROWTYPE;
    v_evaluated INTEGER := 0;
BEGIN
    IF p_tenant_id IS NULL OR p_endpoint_id IS NULL
       OR NOT billing.resolve_feature(p_tenant_id, 'iot', 'iot_alerting') THEN
        RETURN 0;
    END IF;
    FOR v_rule IN
        SELECT * FROM iot.alert_rules
        WHERE tenant_id = p_tenant_id
          AND target_type = 'endpoint'
          AND target_endpoint_id = p_endpoint_id
          AND is_enabled
        ORDER BY id
    LOOP
        PERFORM iot.evaluate_alert_rule(
            v_rule,
            p_status = 'offline',
            to_jsonb(COALESCE(p_status, 'unknown')),
            p_at
        );
        v_evaluated := v_evaluated + 1;
    END LOOP;
    RETURN v_evaluated;
END
$function$;
ALTER FUNCTION iot.evaluate_endpoint_alerts(BIGINT, BIGINT, TEXT, TIMESTAMPTZ) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.evaluate_endpoint_alerts(BIGINT, BIGINT, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.evaluate_endpoint_alerts(BIGINT, BIGINT, TEXT, TIMESTAMPTZ) TO tenant_executor;

-- ============ 数据加工 API ============

CREATE OR REPLACE FUNCTION api_tenant.list_iot_processing_points(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_device_id         BIGINT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_items JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:processing:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', dp.id::TEXT,
            'device_id', dp.device_id::TEXT,
            'device_code', d.code,
            'device_name', d.name,
            'gateway_code', gw.code,
            'code', dp.code,
            'name', dp.name,
            'rule_type', dp.rule_type,
            'expression', dp.expression,
            'window_source', dp.window_source,
            'aggregate_func', dp.aggregate_func,
            'window_seconds', dp.window_seconds,
            'unit', dp.unit,
            'data_type', dp.data_type,
            'is_enabled', dp.is_enabled,
            'version', dp.version,
            'latest_value', l.value,
            'latest_quality', l.quality,
            'latest_collected_at', iot.json_ts(l.collected_at),
            'latest_updated_at', iot.json_ts(l.updated_at)
        ) ORDER BY d.id, dp.id
    ), '[]'::JSONB)
    INTO v_items
    FROM iot.data_points AS dp
    JOIN iot.devices AS d ON d.tenant_id = dp.tenant_id AND d.id = dp.device_id
    JOIN iot.gateways AS gw ON gw.tenant_id = d.tenant_id AND gw.id = d.gateway_id
    LEFT JOIN iot.point_latest AS l
      ON l.tenant_id = dp.tenant_id AND l.point_id = dp.id
    WHERE dp.tenant_id = p_tenant_id
      AND dp.point_kind = 'virtual'
      AND (p_device_id IS NULL OR dp.device_id = p_device_id);

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_iot_processing_points(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_processing_points(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_processing_points(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_virtual_point(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_device_id         BIGINT,
    p_code              TEXT,
    p_name              TEXT,
    p_rule_type         TEXT,
    p_expression        TEXT,
    p_expression_ast    JSONB,
    p_window_source     TEXT,
    p_aggregate_func    TEXT,
    p_window_seconds    INTEGER,
    p_unit              TEXT,
    p_data_type         TEXT,
    p_is_enabled        BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_validation JSONB;
    v_id BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:processing:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_device_id IS NULL OR p_code IS NULL OR p_code !~ '^[a-z0-9][a-z0-9_-]{1,63}$'
       OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_rule_type NOT IN ('expression', 'window_aggregate')
       OR COALESCE(p_data_type, 'float32') NOT IN ('float32', 'float64')
       OR p_unit IS NOT NULL AND char_length(p_unit) > 32 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    IF NOT EXISTS (
        SELECT 1 FROM iot.devices AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_device_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND');
    END IF;

    IF p_rule_type = 'expression' THEN
        IF p_expression IS NULL OR char_length(btrim(p_expression)) NOT BETWEEN 1 AND 1000
           OR p_window_source IS NOT NULL OR p_aggregate_func IS NOT NULL
           OR p_window_seconds IS NOT NULL THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    ELSE
        IF p_expression IS NOT NULL OR p_expression_ast IS NOT NULL
           OR p_window_source IS NULL
           OR p_aggregate_func NOT IN ('avg', 'min', 'max', 'sum', 'count', 'last', 'first')
           OR p_window_seconds IS NULL OR p_window_seconds NOT BETWEEN 1 AND 2592000 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    END IF;

    v_validation := iot.validate_virtual_point(
        p_tenant_id, p_device_id, p_code, p_rule_type,
        CASE WHEN p_rule_type = 'expression' THEN p_expression_ast ELSE NULL END,
        p_window_source
    );
    IF NOT (v_validation->>'ok')::BOOLEAN THEN
        RETURN v_validation;
    END IF;
    IF EXISTS (
        SELECT 1 FROM iot.data_points AS dp
        WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
          AND dp.point_kind = 'virtual' AND dp.code = p_code
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'CODE_CONFLICT');
    END IF;

    INSERT INTO iot.data_points
        (tenant_id, device_id, endpoint_id, code, name, address, register_type,
         data_type, quantity, unit, scale_factor, byte_order, sample_interval_ms,
         is_enabled, point_kind, rule_type, expression, expression_ast,
         window_source, aggregate_func, window_seconds, created_by, updated_by)
    VALUES
        (p_tenant_id, p_device_id, NULL, p_code, btrim(p_name), NULL, NULL,
         COALESCE(p_data_type, 'float32'), 1, NULLIF(btrim(COALESCE(p_unit, '')), ''),
         1, 'big_endian', NULL, COALESCE(p_is_enabled, TRUE), 'virtual', p_rule_type,
         CASE WHEN p_rule_type = 'expression' THEN btrim(p_expression) ELSE NULL END,
         CASE WHEN p_rule_type = 'expression' THEN p_expression_ast ELSE NULL END,
         CASE WHEN p_rule_type = 'window_aggregate' THEN p_window_source ELSE NULL END,
         CASE WHEN p_rule_type = 'window_aggregate' THEN p_aggregate_func ELSE NULL END,
         CASE WHEN p_rule_type = 'window_aggregate' THEN p_window_seconds ELSE NULL END,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    PERFORM iot.refresh_virtual_points(p_tenant_id, p_device_id);

    RETURN jsonb_build_object('ok', true, 'point_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_virtual_point(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_point_id          BIGINT,
    p_name              TEXT,
    p_rule_type         TEXT,
    p_expression        TEXT,
    p_expression_ast    JSONB,
    p_window_source     TEXT,
    p_aggregate_func    TEXT,
    p_window_seconds    INTEGER,
    p_unit              TEXT,
    p_data_type         TEXT,
    p_is_enabled        BOOLEAN,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_point iot.data_points%ROWTYPE;
    v_validation JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:processing:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_point_id IS NULL OR p_name IS NULL
       OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
       OR p_rule_type NOT IN ('expression', 'window_aggregate')
       OR COALESCE(p_data_type, 'float32') NOT IN ('float32', 'float64')
       OR p_unit IS NOT NULL AND char_length(p_unit) > 32
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT * INTO v_point FROM iot.data_points
    WHERE tenant_id = p_tenant_id AND id = p_point_id AND point_kind = 'virtual'
    FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'POINT_NOT_FOUND'); END IF;
    IF v_point.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    IF p_rule_type = 'expression' THEN
        IF p_expression IS NULL OR char_length(btrim(p_expression)) NOT BETWEEN 1 AND 1000
           OR p_window_source IS NOT NULL OR p_aggregate_func IS NOT NULL
           OR p_window_seconds IS NOT NULL THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    ELSE
        IF p_expression IS NOT NULL OR p_expression_ast IS NOT NULL
           OR p_window_source IS NULL
           OR p_aggregate_func NOT IN ('avg', 'min', 'max', 'sum', 'count', 'last', 'first')
           OR p_window_seconds IS NULL OR p_window_seconds NOT BETWEEN 1 AND 2592000 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    END IF;

    v_validation := iot.validate_virtual_point(
        p_tenant_id, v_point.device_id, v_point.code, p_rule_type,
        CASE WHEN p_rule_type = 'expression' THEN p_expression_ast ELSE NULL END,
        p_window_source
    );
    IF NOT (v_validation->>'ok')::BOOLEAN THEN
        RETURN v_validation;
    END IF;

    UPDATE iot.data_points
    SET name = btrim(p_name),
        unit = NULLIF(btrim(COALESCE(p_unit, '')), ''),
        data_type = COALESCE(p_data_type, 'float32'),
        is_enabled = COALESCE(p_is_enabled, is_enabled),
        rule_type = p_rule_type,
        expression = CASE WHEN p_rule_type = 'expression' THEN btrim(p_expression) ELSE NULL END,
        expression_ast = CASE WHEN p_rule_type = 'expression' THEN p_expression_ast ELSE NULL END,
        window_source = CASE WHEN p_rule_type = 'window_aggregate' THEN p_window_source ELSE NULL END,
        aggregate_func = CASE WHEN p_rule_type = 'window_aggregate' THEN p_aggregate_func ELSE NULL END,
        window_seconds = CASE WHEN p_rule_type = 'window_aggregate' THEN p_window_seconds ELSE NULL END,
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_point_id;

    PERFORM iot.refresh_virtual_points(p_tenant_id, v_point.device_id);

    RETURN jsonb_build_object('ok', true, 'point_id', p_point_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, INTEGER, TEXT, TEXT, BOOLEAN, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_virtual_point(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_point_id          BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_point iot.data_points%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:processing:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_point_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_point FROM iot.data_points
    WHERE tenant_id = p_tenant_id AND id = p_point_id AND point_kind = 'virtual'
    FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'POINT_NOT_FOUND'); END IF;
    IF v_point.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    DELETE FROM iot.data_points WHERE tenant_id = p_tenant_id AND id = p_point_id;
    PERFORM iot.refresh_virtual_points(p_tenant_id, v_point.device_id);
    RETURN jsonb_build_object('ok', true, 'point_id', p_point_id::TEXT);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_virtual_point(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

-- ============ 数据告警 API ============

CREATE OR REPLACE FUNCTION iot.normalize_alert_rule(
    p_tenant_id BIGINT,
    p_device_id BIGINT,
    p_rule      JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_name TEXT;
    v_target_type TEXT;
    v_point_id BIGINT;
    v_endpoint_id BIGINT;
    v_operator TEXT;
    v_threshold NUMERIC;
    v_threshold_max NUMERIC;
    v_consecutive INTEGER;
    v_duration INTEGER;
    v_severity TEXT;
    v_cooldown INTEGER;
    v_notify_in_app BOOLEAN;
    v_notify_email BOOLEAN;
    v_notify_on_resolve BOOLEAN;
    v_recipients JSONB;
    v_member TEXT;
    v_enabled BOOLEAN;
BEGIN
    IF p_tenant_id IS NULL OR p_device_id IS NULL
       OR p_rule IS NULL OR jsonb_typeof(p_rule) <> 'object' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    v_name := btrim(COALESCE(p_rule->>'name', ''));
    IF char_length(v_name) NOT BETWEEN 1 AND 120 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM iot.devices AS d
        WHERE d.tenant_id = p_tenant_id AND d.id = p_device_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'DEVICE_NOT_FOUND');
    END IF;

    v_target_type := p_rule->>'target_type';
    v_consecutive := COALESCE((p_rule->>'consecutive_count')::INTEGER, 1);
    v_duration := COALESCE((p_rule->>'duration_seconds')::INTEGER, 0);
    v_cooldown := COALESCE((p_rule->>'cooldown_seconds')::INTEGER, 0);
    v_severity := COALESCE(p_rule->>'severity', 'warning');
    v_notify_in_app := COALESCE((p_rule->>'notify_in_app')::BOOLEAN, TRUE);
    v_notify_email := COALESCE((p_rule->>'notify_email')::BOOLEAN, FALSE);
    v_notify_on_resolve := COALESCE((p_rule->>'notify_on_resolve')::BOOLEAN, TRUE);
    v_enabled := COALESCE((p_rule->>'is_enabled')::BOOLEAN, TRUE);
    v_recipients := COALESCE(p_rule->'recipient_member_ids', '[]'::JSONB);
    IF v_consecutive NOT BETWEEN 1 AND 1000
       OR v_duration NOT BETWEEN 0 AND 86400
       OR v_cooldown NOT BETWEEN 0 AND 86400
       OR v_severity NOT IN ('info', 'warning', 'critical')
       OR NOT (v_notify_in_app OR v_notify_email)
       OR jsonb_typeof(v_recipients) <> 'array'
       OR jsonb_array_length(v_recipients) > 50 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    FOR v_member IN SELECT value FROM jsonb_array_elements_text(v_recipients) LOOP
        IF v_member !~ '^[1-9][0-9]*$'
           OR NOT EXISTS (
               SELECT 1 FROM tenant.members AS m
               WHERE m.tenant_id = p_tenant_id AND m.id = v_member::BIGINT AND m.status = 'active'
           ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
    END LOOP;

    v_point_id := NULLIF(COALESCE(p_rule->>'target_point_id', ''), '')::BIGINT;
    v_endpoint_id := NULLIF(COALESCE(p_rule->>'target_endpoint_id', ''), '')::BIGINT;
    v_operator := NULLIF(COALESCE(p_rule->>'operator', ''), '');
    v_threshold := NULL;
    v_threshold_max := NULL;

    IF v_target_type = 'point' THEN
        IF v_point_id IS NULL OR v_endpoint_id IS NOT NULL
           OR v_operator NOT IN ('gt', 'gte', 'lt', 'lte', 'eq', 'neq', 'between') THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM iot.data_points AS dp
            WHERE dp.tenant_id = p_tenant_id AND dp.device_id = p_device_id
              AND dp.id = v_point_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'POINT_NOT_FOUND');
        END IF;
        IF COALESCE(p_rule->>'threshold_value', '') !~ '^-?[0-9]+(\.[0-9]+)?$' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        v_threshold := (p_rule->>'threshold_value')::NUMERIC;
        IF v_operator = 'between' THEN
            IF COALESCE(p_rule->>'threshold_value_max', '') !~ '^-?[0-9]+(\.[0-9]+)?$' THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
            v_threshold_max := (p_rule->>'threshold_value_max')::NUMERIC;
            IF v_threshold_max <= v_threshold THEN
                RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
            END IF;
        END IF;
    ELSIF v_target_type = 'endpoint' THEN
        IF v_endpoint_id IS NULL OR v_point_id IS NOT NULL
           OR v_operator IS NOT NULL
           OR COALESCE(p_rule->>'threshold_value', '') <> ''
           OR COALESCE(p_rule->>'threshold_value_max', '') <> '' THEN
            RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM iot.device_endpoints AS e
            WHERE e.tenant_id = p_tenant_id AND e.device_id = p_device_id
              AND e.id = v_endpoint_id
        ) THEN
            RETURN jsonb_build_object('ok', false, 'error', 'ENDPOINT_NOT_FOUND');
        END IF;
        v_operator := NULL;
    ELSE
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'device_id', p_device_id::TEXT,
        'name', v_name,
        'target_type', v_target_type,
        'target_point_id', CASE WHEN v_point_id IS NULL THEN NULL ELSE v_point_id::TEXT END,
        'target_endpoint_id', CASE WHEN v_endpoint_id IS NULL THEN NULL ELSE v_endpoint_id::TEXT END,
        'operator', v_operator,
        'threshold_value', CASE WHEN v_threshold IS NULL THEN NULL ELSE v_threshold::TEXT END,
        'threshold_value_max', CASE WHEN v_threshold_max IS NULL THEN NULL ELSE v_threshold_max::TEXT END,
        'consecutive_count', v_consecutive,
        'duration_seconds', v_duration,
        'severity', v_severity,
        'cooldown_seconds', v_cooldown,
        'notify_in_app', v_notify_in_app,
        'notify_email', v_notify_email,
        'notify_on_resolve', v_notify_on_resolve,
        'recipient_member_ids', v_recipients,
        'is_enabled', v_enabled
    );
END
$function$;
ALTER FUNCTION iot.normalize_alert_rule(BIGINT, BIGINT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION iot.normalize_alert_rule(BIGINT, BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iot.normalize_alert_rule(BIGINT, BIGINT, JSONB) TO tenant_executor;

CREATE OR REPLACE FUNCTION api_tenant.list_iot_alert_rules(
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
    v_auth  JSONB;
    v_items JSONB;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', r.id::TEXT,
            'device_id', r.device_id::TEXT,
            'device_code', d.code,
            'device_name', d.name,
            'name', r.name,
            'target_type', r.target_type,
            'target_point_id', r.target_point_id::TEXT,
            'point_code', dp.code,
            'point_name', dp.name,
            'point_kind', dp.point_kind,
            'target_endpoint_id', r.target_endpoint_id::TEXT,
            'endpoint_code', e.code,
            'endpoint_name', e.name,
            'operator', r.operator,
            'threshold_value', r.threshold_value::TEXT,
            'threshold_value_max', r.threshold_value_max::TEXT,
            'consecutive_count', r.consecutive_count,
            'duration_seconds', r.duration_seconds,
            'severity', r.severity,
            'cooldown_seconds', r.cooldown_seconds,
            'notify_in_app', r.notify_in_app,
            'notify_email', r.notify_email,
            'notify_on_resolve', r.notify_on_resolve,
            'recipient_member_ids', r.recipient_member_ids,
            'is_enabled', r.is_enabled,
            'version', r.version,
            'active_alert_id', st.active_alert_id::TEXT
        ) ORDER BY r.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM iot.alert_rules AS r
    JOIN iot.devices AS d ON d.tenant_id = r.tenant_id AND d.id = r.device_id
    LEFT JOIN iot.data_points AS dp ON dp.tenant_id = r.tenant_id AND dp.id = r.target_point_id
    LEFT JOIN iot.device_endpoints AS e ON e.tenant_id = r.tenant_id AND e.id = r.target_endpoint_id
    LEFT JOIN iot.alert_rule_state AS st ON st.rule_id = r.id
    WHERE r.tenant_id = p_tenant_id;

    RETURN jsonb_build_object('ok', true, 'items', v_items);
END
$function$;
ALTER FUNCTION api_tenant.list_iot_alert_rules(BYTEA, UUID, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_alert_rules(BYTEA, UUID, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_alert_rules(BYTEA, UUID, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.create_iot_alert_rule(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_rule              JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_norm JSONB;
    v_id BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_rule IS NULL OR jsonb_typeof(p_rule) <> 'object' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    v_norm := iot.normalize_alert_rule(
        p_tenant_id, NULLIF(COALESCE(p_rule->>'device_id', ''), '')::BIGINT, p_rule);
    IF NOT (v_norm->>'ok')::BOOLEAN THEN RETURN v_norm; END IF;

    INSERT INTO iot.alert_rules
        (tenant_id, device_id, name, target_type, target_point_id, target_endpoint_id,
         operator, threshold_value, threshold_value_max, consecutive_count,
         duration_seconds, severity, cooldown_seconds, notify_in_app, notify_email,
         notify_on_resolve, recipient_member_ids, is_enabled, created_by, updated_by)
    VALUES
        (p_tenant_id, (v_norm->>'device_id')::BIGINT, v_norm->>'name',
         v_norm->>'target_type',
         NULLIF(COALESCE(v_norm->>'target_point_id', ''), '')::BIGINT,
         NULLIF(COALESCE(v_norm->>'target_endpoint_id', ''), '')::BIGINT,
         NULLIF(COALESCE(v_norm->>'operator', ''), ''),
         NULLIF(COALESCE(v_norm->>'threshold_value', ''), '')::NUMERIC,
         NULLIF(COALESCE(v_norm->>'threshold_value_max', ''), '')::NUMERIC,
         (v_norm->>'consecutive_count')::INTEGER,
         (v_norm->>'duration_seconds')::INTEGER,
         v_norm->>'severity',
         (v_norm->>'cooldown_seconds')::INTEGER,
         (v_norm->>'notify_in_app')::BOOLEAN,
         (v_norm->>'notify_email')::BOOLEAN,
         (v_norm->>'notify_on_resolve')::BOOLEAN,
         v_norm->'recipient_member_ids',
         (v_norm->>'is_enabled')::BOOLEAN,
         (v_auth->>'user_id')::BIGINT, (v_auth->>'user_id')::BIGINT)
    RETURNING id INTO v_id;

    INSERT INTO iot.alert_rule_state (rule_id, tenant_id)
    VALUES (v_id, p_tenant_id)
    ON CONFLICT (rule_id) DO NOTHING;

    RETURN jsonb_build_object('ok', true, 'rule_id', v_id::TEXT, 'version', 1);
END
$function$;
ALTER FUNCTION api_tenant.create_iot_alert_rule(BYTEA, UUID, BIGINT, JSONB) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.create_iot_alert_rule(BYTEA, UUID, BIGINT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.create_iot_alert_rule(BYTEA, UUID, BIGINT, JSONB) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.update_iot_alert_rule(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_rule_id           BIGINT,
    p_rule              JSONB,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_norm JSONB;
    v_row iot.alert_rules%ROWTYPE;
    v_state iot.alert_rule_state%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_rule_id IS NULL OR p_rule IS NULL OR jsonb_typeof(p_rule) <> 'object'
       OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_row FROM iot.alert_rules
    WHERE tenant_id = p_tenant_id AND id = p_rule_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ALERT_RULE_NOT_FOUND'); END IF;
    IF v_row.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    v_norm := iot.normalize_alert_rule(
        p_tenant_id, NULLIF(COALESCE(p_rule->>'device_id', ''), '')::BIGINT, p_rule);
    IF NOT (v_norm->>'ok')::BOOLEAN THEN RETURN v_norm; END IF;

    SELECT * INTO v_state FROM iot.alert_rule_state
    WHERE rule_id = p_rule_id FOR UPDATE;
    IF FOUND AND v_state.active_alert_id IS NOT NULL THEN
        UPDATE iot.alerts
        SET status = 'resolved', resolved_at = clock_timestamp(), resolved_value = NULL
        WHERE tenant_id = p_tenant_id AND id = v_state.active_alert_id;
    END IF;
    UPDATE iot.alert_rule_state
    SET consecutive_count = 0,
        condition_started_at = NULL,
        active_alert_id = NULL,
        last_notified_at = NULL,
        updated_at = clock_timestamp()
    WHERE rule_id = p_rule_id;

    UPDATE iot.alert_rules
    SET device_id = (v_norm->>'device_id')::BIGINT,
        name = v_norm->>'name',
        target_type = v_norm->>'target_type',
        target_point_id = NULLIF(COALESCE(v_norm->>'target_point_id', ''), '')::BIGINT,
        target_endpoint_id = NULLIF(COALESCE(v_norm->>'target_endpoint_id', ''), '')::BIGINT,
        operator = NULLIF(COALESCE(v_norm->>'operator', ''), ''),
        threshold_value = NULLIF(COALESCE(v_norm->>'threshold_value', ''), '')::NUMERIC,
        threshold_value_max = NULLIF(COALESCE(v_norm->>'threshold_value_max', ''), '')::NUMERIC,
        consecutive_count = (v_norm->>'consecutive_count')::INTEGER,
        duration_seconds = (v_norm->>'duration_seconds')::INTEGER,
        severity = v_norm->>'severity',
        cooldown_seconds = (v_norm->>'cooldown_seconds')::INTEGER,
        notify_in_app = (v_norm->>'notify_in_app')::BOOLEAN,
        notify_email = (v_norm->>'notify_email')::BOOLEAN,
        notify_on_resolve = (v_norm->>'notify_on_resolve')::BOOLEAN,
        recipient_member_ids = v_norm->'recipient_member_ids',
        is_enabled = (v_norm->>'is_enabled')::BOOLEAN,
        updated_by = (v_auth->>'user_id')::BIGINT,
        version = version + 1
    WHERE tenant_id = p_tenant_id AND id = p_rule_id;

    RETURN jsonb_build_object('ok', true, 'rule_id', p_rule_id::TEXT, 'version', p_version + 1);
END
$function$;
ALTER FUNCTION api_tenant.update_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.update_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.update_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, JSONB, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.delete_iot_alert_rule(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_rule_id           BIGINT,
    p_version           INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_row iot.alert_rules%ROWTYPE;
    v_state iot.alert_rule_state%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_rule_id IS NULL OR p_version IS NULL OR p_version < 1 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_row FROM iot.alert_rules
    WHERE tenant_id = p_tenant_id AND id = p_rule_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ALERT_RULE_NOT_FOUND'); END IF;
    IF v_row.version <> p_version THEN RETURN jsonb_build_object('ok', false, 'error', 'VERSION_CONFLICT'); END IF;

    SELECT * INTO v_state FROM iot.alert_rule_state
    WHERE rule_id = p_rule_id FOR UPDATE;
    IF FOUND AND v_state.active_alert_id IS NOT NULL THEN
        UPDATE iot.alerts
        SET status = 'resolved', resolved_at = clock_timestamp(), resolved_value = NULL
        WHERE tenant_id = p_tenant_id AND id = v_state.active_alert_id;
    END IF;

    DELETE FROM iot.alert_rules WHERE tenant_id = p_tenant_id AND id = p_rule_id;
    RETURN jsonb_build_object('ok', true, 'rule_id', p_rule_id::TEXT);
END
$function$;
ALTER FUNCTION api_tenant.delete_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, INTEGER) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.delete_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.delete_iot_alert_rule(BYTEA, UUID, BIGINT, BIGINT, INTEGER) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.list_iot_alerts(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_limit             INTEGER DEFAULT 50,
    p_offset            INTEGER DEFAULT 0,
    p_status            TEXT DEFAULT NULL,
    p_severity          TEXT DEFAULT NULL,
    p_device_id         BIGINT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth JSONB;
    v_items JSONB;
    v_total BIGINT;
    v_active BIGINT;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:view');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
       OR p_offset IS NULL OR p_offset < 0
       OR p_status IS NOT NULL AND p_status NOT IN ('active', 'resolved')
       OR p_severity IS NOT NULL AND p_severity NOT IN ('info', 'warning', 'critical') THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);

    SELECT count(*) INTO v_total
    FROM iot.alerts AS a
    WHERE a.tenant_id = p_tenant_id
      AND (p_status IS NULL OR a.status = p_status)
      AND (p_severity IS NULL OR a.severity = p_severity)
      AND (p_device_id IS NULL OR a.device_id = p_device_id);

    SELECT count(*) INTO v_active
    FROM iot.alerts AS a
    WHERE a.tenant_id = p_tenant_id AND a.status = 'active';

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', a.id::TEXT,
            'rule_id', a.rule_id::TEXT,
            'rule_name', a.rule_name,
            'device_id', a.device_id::TEXT,
            'device_code', a.device_code,
            'device_name', a.device_name,
            'target_type', a.target_type,
            'point_id', a.point_id::TEXT,
            'point_code', a.point_code,
            'point_name', a.point_name,
            'point_kind', a.point_kind,
            'endpoint_id', a.endpoint_id::TEXT,
            'endpoint_code', a.endpoint_code,
            'endpoint_name', a.endpoint_name,
            'severity', a.severity,
            'status', a.status,
            'trigger_value', a.trigger_value,
            'triggered_at', iot.json_ts(a.triggered_at),
            'resolved_value', a.resolved_value,
            'resolved_at', iot.json_ts(a.resolved_at),
            'acknowledged_at', iot.json_ts(a.acknowledged_at),
            'acknowledged_by_name', a.ack_name,
            'version', a.version
        ) ORDER BY a.triggered_at DESC, a.id DESC
    ), '[]'::JSONB)
    INTO v_items
    FROM (
        SELECT al.*, u.display_name AS ack_name
        FROM iot.alerts AS al
        LEFT JOIN auth.users AS u ON u.id = al.acknowledged_by
        WHERE al.tenant_id = p_tenant_id
          AND (p_status IS NULL OR al.status = p_status)
          AND (p_severity IS NULL OR al.severity = p_severity)
          AND (p_device_id IS NULL OR al.device_id = p_device_id)
        ORDER BY al.triggered_at DESC, al.id DESC
        LIMIT p_limit OFFSET p_offset
    ) AS a;

    RETURN jsonb_build_object(
        'ok', true, 'items', v_items, 'total', v_total::TEXT,
        'active_count', v_active::TEXT, 'limit', p_limit, 'offset', p_offset
    );
END
$function$;
ALTER FUNCTION api_tenant.list_iot_alerts(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.list_iot_alerts(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.list_iot_alerts(BYTEA, UUID, BIGINT, INTEGER, INTEGER, TEXT, TEXT, BIGINT) TO tenant_api;

CREATE OR REPLACE FUNCTION api_tenant.ack_iot_alert(
    p_access_token_hash BYTEA,
    p_request_id        UUID,
    p_tenant_id         BIGINT,
    p_alert_id          BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_auth  JSONB;
    v_alert iot.alerts%ROWTYPE;
BEGIN
    v_auth := tenant.require_permission(
        p_access_token_hash, p_tenant_id, 'tenant:iot:alerting:manage');
    IF NOT (v_auth->>'ok')::BOOLEAN THEN RETURN v_auth; END IF;
    IF p_alert_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'INVALID_ARGUMENT');
    END IF;
    PERFORM set_config('app.tenant_id', p_tenant_id::TEXT, true);
    SELECT * INTO v_alert FROM iot.alerts
    WHERE tenant_id = p_tenant_id AND id = p_alert_id FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'ALERT_NOT_FOUND'); END IF;

    IF v_alert.acknowledged_at IS NULL THEN
        UPDATE iot.alerts
        SET acknowledged_at = clock_timestamp(),
            acknowledged_by = (v_auth->>'user_id')::BIGINT,
            version = version + 1
        WHERE tenant_id = p_tenant_id AND id = p_alert_id
        RETURNING * INTO v_alert;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'alert_id', v_alert.id::TEXT,
        'acknowledged_at', iot.json_ts(v_alert.acknowledged_at)
    );
END
$function$;
ALTER FUNCTION api_tenant.ack_iot_alert(BYTEA, UUID, BIGINT, BIGINT) OWNER TO tenant_executor;
REVOKE ALL ON FUNCTION api_tenant.ack_iot_alert(BYTEA, UUID, BIGINT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_tenant.ack_iot_alert(BYTEA, UUID, BIGINT, BIGINT) TO tenant_api;
