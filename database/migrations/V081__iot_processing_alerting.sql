-- V081：IoT 数据加工（计算点位/窗口聚合）与数据告警（规则、事件、状态、历史时序）。
-- 数据加工、数据告警作为 IoT 产品下独立功能开关与租户权限；设备级计算点位。

-- 1. 新功能开关（IoT 产品下）
INSERT INTO product.features (product_id, code, name, description, status)
SELECT p.id, 'iot_processing', 'IoT 数据加工', '计算点位、表达式加工与窗口聚合', 'active'
FROM product.products AS p
WHERE p.code = 'iot'
ON CONFLICT (product_id, code) DO NOTHING;

INSERT INTO product.features (product_id, code, name, description, status)
SELECT p.id, 'iot_alerting', 'IoT 数据告警', '阈值、持续、连续次数与端点离线告警', 'active'
FROM product.products AS p
WHERE p.code = 'iot'
ON CONFLICT (product_id, code) DO NOTHING;

-- 2. 租户权限绑定功能开关
INSERT INTO tenant.permissions
    (code, name, description, feature_id, scope_kind, is_delegable, risk_level, created_at, updated_at)
SELECT v.code, v.name, v.description, f.id, 'none', v.is_delegable, v.risk_level,
       clock_timestamp(), clock_timestamp()
FROM (VALUES
    ('tenant:iot:processing:view', '查看 IoT 数据加工', '查看计算点位与加工结果', 'iot_processing', true, 'normal'),
    ('tenant:iot:processing:manage', '管理 IoT 数据加工', '维护计算点位、表达式与窗口聚合规则', 'iot_processing', false, 'high'),
    ('tenant:iot:alerting:view', '查看 IoT 数据告警', '查看告警规则与告警记录', 'iot_alerting', true, 'normal'),
    ('tenant:iot:alerting:manage', '管理 IoT 数据告警', '维护告警规则、确认告警', 'iot_alerting', false, 'high')
) AS v(code, name, description, feature_code, is_delegable, risk_level)
JOIN product.features AS f ON f.code = v.feature_code
JOIN product.products AS p ON p.id = f.product_id AND p.code = 'iot'
ON CONFLICT (code) DO NOTHING;

-- 现有租户 owner/admin 回填新权限；新租户由 tenant.initialize_roles 授予。
INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN (
      'tenant:iot:processing:view', 'tenant:iot:processing:manage',
      'tenant:iot:alerting:view', 'tenant:iot:alerting:manage'
  )
ON CONFLICT DO NOTHING;

-- 3. 租户端菜单
INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT g.id, 'tenant.iot.processing', '数据加工', '/iot/processing', 'tenant.iot.processing',
       'db', 'page', p.id, 27, TRUE, TRUE
FROM tenant.menus AS g
JOIN tenant.permissions AS p ON p.code = 'tenant:iot:processing:view'
WHERE g.code = 'tenant.iot'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.iot.processing');

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT g.id, 'tenant.iot.alerts', '数据告警', '/iot/alerts', 'tenant.iot.alerts',
       'bell', 'page', p.id, 28, TRUE, TRUE
FROM tenant.menus AS g
JOIN tenant.permissions AS p ON p.code = 'tenant:iot:alerting:view'
WHERE g.code = 'tenant.iot'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.iot.alerts');

-- 4. 通知动作类型增加 iot.alert
ALTER TABLE system.platform_notifications
    DROP CONSTRAINT ck_platform_notifications_action;
ALTER TABLE system.platform_notifications
    ADD CONSTRAINT ck_platform_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription', 'announcement.export', 'iot.alert'
        )
    );

ALTER TABLE system.tenant_notifications
    DROP CONSTRAINT ck_tenant_notifications_action;
ALTER TABLE system.tenant_notifications
    ADD CONSTRAINT ck_tenant_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription', 'announcement.export', 'iot.alert'
        )
    );

-- 5. 计算点位：扩展数据点表（虚拟点位 endpoint_id 为空）
ALTER TABLE iot.data_points
    ADD COLUMN point_kind TEXT NOT NULL DEFAULT 'raw',
    ADD COLUMN rule_type TEXT,
    ADD COLUMN expression TEXT,
    ADD COLUMN expression_ast JSONB,
    ADD COLUMN window_source TEXT,
    ADD COLUMN aggregate_func TEXT,
    ADD COLUMN window_seconds INTEGER;

ALTER TABLE iot.data_points ALTER COLUMN endpoint_id DROP NOT NULL;
ALTER TABLE iot.data_points ALTER COLUMN address DROP NOT NULL;
ALTER TABLE iot.data_points DROP CONSTRAINT ck_iot_data_points_address;

ALTER TABLE iot.data_points
    ADD CONSTRAINT ck_iot_data_points_address CHECK (
        address IS NULL OR char_length(btrim(address)) BETWEEN 1 AND 128
    ),
    ADD CONSTRAINT ck_iot_data_points_kind CHECK (point_kind IN ('raw', 'virtual')),
    ADD CONSTRAINT ck_iot_data_points_rule_type CHECK (
        rule_type IS NULL OR rule_type IN ('expression', 'window_aggregate')
    ),
    ADD CONSTRAINT ck_iot_data_points_aggregate CHECK (
        aggregate_func IS NULL OR aggregate_func IN ('avg', 'min', 'max', 'sum', 'count', 'last', 'first')
    ),
    ADD CONSTRAINT ck_iot_data_points_window CHECK (
        window_seconds IS NULL OR window_seconds BETWEEN 1 AND 2592000
    ),
    ADD CONSTRAINT ck_iot_data_points_shape CHECK (
        (
            point_kind = 'raw'
            AND endpoint_id IS NOT NULL AND address IS NOT NULL
            AND rule_type IS NULL AND expression IS NULL AND expression_ast IS NULL
            AND window_source IS NULL AND aggregate_func IS NULL AND window_seconds IS NULL
        )
        OR (
            point_kind = 'virtual'
            AND endpoint_id IS NULL AND address IS NULL
            AND (
                (
                    rule_type = 'expression'
                    AND expression IS NOT NULL AND expression_ast IS NOT NULL
                    AND jsonb_typeof(expression_ast) = 'object'
                    AND window_source IS NULL AND aggregate_func IS NULL AND window_seconds IS NULL
                )
                OR (
                    rule_type = 'window_aggregate'
                    AND expression IS NULL AND expression_ast IS NULL
                    AND window_source IS NOT NULL AND aggregate_func IS NOT NULL
                    AND window_seconds IS NOT NULL
                )
            )
        )
    );

CREATE UNIQUE INDEX uq_iot_data_points_virtual_code
    ON iot.data_points (tenant_id, device_id, code)
    WHERE point_kind = 'virtual';
CREATE INDEX idx_iot_data_points_device_virtual
    ON iot.data_points (tenant_id, device_id, id)
    WHERE point_kind = 'virtual';

-- 6. 点位历史（窗口聚合与告警/计算使用）
CREATE TABLE iot.point_history (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id    BIGINT      NOT NULL,
    point_id     BIGINT      NOT NULL,
    value        JSONB       NOT NULL,
    quality      TEXT        NOT NULL DEFAULT 'good',
    collected_at TIMESTAMPTZ NOT NULL,
    received_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_point_history PRIMARY KEY (id),
    CONSTRAINT fk_iot_point_history_point FOREIGN KEY (tenant_id, point_id)
        REFERENCES iot.data_points (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_point_history_quality CHECK (quality IN ('good', 'bad', 'stale', 'timeout'))
);
CREATE INDEX idx_iot_point_history_point_time
    ON iot.point_history (tenant_id, point_id, collected_at DESC, id DESC);
CREATE INDEX idx_iot_point_history_received
    ON iot.point_history (tenant_id, received_at);

-- 7. 告警规则、规则状态与告警事件
CREATE TABLE iot.alert_rules (
    id                    BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id             BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    device_id             BIGINT      NOT NULL,
    name                  TEXT        NOT NULL,
    target_type           TEXT        NOT NULL,
    target_point_id       BIGINT,
    target_endpoint_id    BIGINT,
    operator              TEXT,
    threshold_value       NUMERIC,
    threshold_value_max   NUMERIC,
    consecutive_count     INTEGER     NOT NULL DEFAULT 1,
    duration_seconds      INTEGER     NOT NULL DEFAULT 0,
    severity              TEXT        NOT NULL DEFAULT 'warning',
    cooldown_seconds      INTEGER     NOT NULL DEFAULT 0,
    notify_in_app         BOOLEAN     NOT NULL DEFAULT TRUE,
    notify_email          BOOLEAN     NOT NULL DEFAULT FALSE,
    notify_on_resolve     BOOLEAN     NOT NULL DEFAULT TRUE,
    recipient_member_ids  JSONB       NOT NULL DEFAULT '[]'::JSONB,
    is_enabled            BOOLEAN     NOT NULL DEFAULT TRUE,
    version               INTEGER     NOT NULL DEFAULT 1,
    created_by            BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by            BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_alert_rules PRIMARY KEY (id),
    CONSTRAINT uq_iot_alert_rules_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT fk_iot_alert_rules_device FOREIGN KEY (tenant_id, device_id)
        REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_iot_alert_rules_point FOREIGN KEY (tenant_id, target_point_id)
        REFERENCES iot.data_points (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_iot_alert_rules_endpoint FOREIGN KEY (tenant_id, target_endpoint_id)
        REFERENCES iot.device_endpoints (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_alert_rules_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    CONSTRAINT ck_iot_alert_rules_target CHECK (
        (
            target_type = 'point'
            AND target_point_id IS NOT NULL AND target_endpoint_id IS NULL
            AND operator IN ('gt', 'gte', 'lt', 'lte', 'eq', 'neq', 'between')
            AND threshold_value IS NOT NULL
            AND (
                (operator = 'between' AND threshold_value_max IS NOT NULL
                 AND threshold_value_max > threshold_value)
                OR (operator <> 'between' AND threshold_value_max IS NULL)
            )
        )
        OR (
            target_type = 'endpoint'
            AND target_point_id IS NULL AND target_endpoint_id IS NOT NULL
            AND operator IS NULL AND threshold_value IS NULL AND threshold_value_max IS NULL
        )
    ),
    CONSTRAINT ck_iot_alert_rules_counts CHECK (
        consecutive_count BETWEEN 1 AND 1000
        AND duration_seconds BETWEEN 0 AND 86400
        AND cooldown_seconds BETWEEN 0 AND 86400
    ),
    CONSTRAINT ck_iot_alert_rules_severity CHECK (severity IN ('info', 'warning', 'critical')),
    CONSTRAINT ck_iot_alert_rules_recipients CHECK (jsonb_typeof(recipient_member_ids) = 'array'),
    CONSTRAINT ck_iot_alert_rules_notify CHECK (notify_in_app OR notify_email),
    CONSTRAINT ck_iot_alert_rules_version CHECK (version > 0)
);
CREATE INDEX idx_iot_alert_rules_target_point
    ON iot.alert_rules (tenant_id, target_point_id) WHERE is_enabled AND target_type = 'point';
CREATE INDEX idx_iot_alert_rules_target_endpoint
    ON iot.alert_rules (tenant_id, target_endpoint_id) WHERE is_enabled AND target_type = 'endpoint';
CREATE INDEX idx_iot_alert_rules_device ON iot.alert_rules (tenant_id, device_id, id);

CREATE TABLE iot.alert_rule_state (
    rule_id              BIGINT PRIMARY KEY REFERENCES iot.alert_rules (id) ON DELETE CASCADE,
    tenant_id            BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE CASCADE,
    consecutive_count    INTEGER     NOT NULL DEFAULT 0,
    condition_started_at TIMESTAMPTZ,
    active_alert_id      BIGINT,
    last_notified_at     TIMESTAMPTZ,
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT ck_iot_alert_rule_state_count CHECK (consecutive_count >= 0)
);
CREATE INDEX idx_iot_alert_rule_state_active ON iot.alert_rule_state (tenant_id, active_alert_id)
    WHERE active_alert_id IS NOT NULL;

CREATE TABLE iot.alerts (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    rule_id         BIGINT      REFERENCES iot.alert_rules (id) ON DELETE SET NULL,
    rule_name       TEXT        NOT NULL,
    device_id       BIGINT,
    device_code     TEXT,
    device_name     TEXT,
    target_type     TEXT        NOT NULL,
    point_id        BIGINT,
    point_code      TEXT,
    point_name      TEXT,
    point_kind      TEXT,
    endpoint_id     BIGINT,
    endpoint_code   TEXT,
    endpoint_name   TEXT,
    severity        TEXT        NOT NULL,
    status          TEXT        NOT NULL DEFAULT 'active',
    trigger_value   JSONB,
    trigger_message TEXT,
    triggered_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    resolved_value  JSONB,
    resolved_at     TIMESTAMPTZ,
    acknowledged_at TIMESTAMPTZ,
    acknowledged_by BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    version         INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_iot_alerts PRIMARY KEY (id),
    CONSTRAINT uq_iot_alerts_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT ck_iot_alerts_target CHECK (target_type IN ('point', 'endpoint')),
    CONSTRAINT ck_iot_alerts_severity CHECK (severity IN ('info', 'warning', 'critical')),
    CONSTRAINT ck_iot_alerts_status CHECK (status IN ('active', 'resolved')),
    CONSTRAINT ck_iot_alerts_resolved CHECK (
        (status = 'active' AND resolved_at IS NULL)
        OR (status = 'resolved' AND resolved_at IS NOT NULL)
    ),
    CONSTRAINT ck_iot_alerts_ack CHECK (
        (acknowledged_at IS NULL AND acknowledged_by IS NULL)
        OR (acknowledged_at IS NOT NULL AND acknowledged_by IS NOT NULL)
    )
);
CREATE INDEX idx_iot_alerts_tenant_status
    ON iot.alerts (tenant_id, status, triggered_at DESC, id DESC);
CREATE INDEX idx_iot_alerts_tenant_device
    ON iot.alerts (tenant_id, device_id, triggered_at DESC, id DESC);
CREATE INDEX idx_iot_alerts_rule ON iot.alerts (tenant_id, rule_id, triggered_at DESC);

CREATE TRIGGER trg_iot_alert_rules_set_updated_at
    BEFORE UPDATE ON iot.alert_rules
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

-- 8. RLS 与权限
ALTER TABLE iot.point_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.point_history FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_point_history_tenant ON iot.point_history
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_point_history_owner ON iot.point_history
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.alert_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.alert_rules FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_alert_rules_tenant ON iot.alert_rules
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_alert_rules_owner ON iot.alert_rules
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.alert_rule_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.alert_rule_state FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_alert_rule_state_tenant ON iot.alert_rule_state
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_alert_rule_state_owner ON iot.alert_rule_state
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.alerts FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_alerts_tenant ON iot.alerts
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_alerts_owner ON iot.alerts
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.point_history OWNER TO db_owner;
ALTER TABLE iot.alert_rules OWNER TO db_owner;
ALTER TABLE iot.alert_rule_state OWNER TO db_owner;
ALTER TABLE iot.alerts OWNER TO db_owner;

GRANT SELECT, INSERT, UPDATE, DELETE ON
    iot.point_history, iot.alert_rules, iot.alert_rule_state, iot.alerts
    TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA iot TO tenant_executor;
REVOKE ALL ON iot.point_history, iot.alert_rules, iot.alert_rule_state, iot.alerts FROM PUBLIC;
