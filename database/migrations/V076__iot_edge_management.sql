-- V076：IoT 边缘管理（网关/Agent、设备、协议端点、受管流程绑定、数据点、最新值、遥测批次）。
-- 云端为唯一配置源；Agent 通过网关 Token 主动拉取配置并上报遥测。
-- 所有租户表启用 FORCE RLS；平台端仅获得监管只读策略。

CREATE SCHEMA iot AUTHORIZATION db_owner;

CREATE TABLE iot.gateways (
    id                      BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id               BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    code                    TEXT        NOT NULL,
    name                    TEXT        NOT NULL,
    description             TEXT,
    is_enabled              BOOLEAN     NOT NULL DEFAULT TRUE,
    token_hash              BYTEA,
    token_issued_at         TIMESTAMPTZ,
    enrollment_code_hash    BYTEA,
    enrollment_expires_at   TIMESTAMPTZ,
    last_seen_at            TIMESTAMPTZ,
    agent_version           TEXT,
    node_red_version        TEXT,
    node_red_status         TEXT,
    desired_config_version  INTEGER     NOT NULL DEFAULT 0,
    applied_config_version  INTEGER     NOT NULL DEFAULT 0,
    last_sync_status        TEXT        NOT NULL DEFAULT 'pending',
    last_sync_error         TEXT,
    last_sync_at            TIMESTAMPTZ,
    version                 INTEGER     NOT NULL DEFAULT 1,
    created_by              BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by              BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_gateways PRIMARY KEY (id),
    CONSTRAINT uq_iot_gateways_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_gateways_tenant_code UNIQUE (tenant_id, code),
    CONSTRAINT ck_iot_gateways_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_gateways_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    CONSTRAINT ck_iot_gateways_sync_status CHECK (last_sync_status IN ('pending', 'applied', 'failed')),
    CONSTRAINT ck_iot_gateways_versions CHECK (
        desired_config_version >= 0 AND applied_config_version >= 0 AND version > 0
    ),
    CONSTRAINT ck_iot_gateways_token CHECK (
        (token_hash IS NULL AND token_issued_at IS NULL)
        OR (token_hash IS NOT NULL AND token_issued_at IS NOT NULL)
    ),
    CONSTRAINT ck_iot_gateways_enrollment CHECK (
        (enrollment_code_hash IS NULL AND enrollment_expires_at IS NULL)
        OR (enrollment_code_hash IS NOT NULL AND enrollment_expires_at IS NOT NULL)
    )
);
CREATE UNIQUE INDEX uq_iot_gateways_token_hash
    ON iot.gateways (token_hash) WHERE token_hash IS NOT NULL;
CREATE UNIQUE INDEX uq_iot_gateways_enrollment_hash
    ON iot.gateways (enrollment_code_hash) WHERE enrollment_code_hash IS NOT NULL;
CREATE INDEX idx_iot_gateways_tenant ON iot.gateways (tenant_id, id);

CREATE TABLE iot.gateway_config_revisions (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id      BIGINT      NOT NULL,
    gateway_id     BIGINT      NOT NULL,
    version        INTEGER     NOT NULL,
    config         JSONB       NOT NULL,
    change_summary TEXT,
    created_by     BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_gateway_config_revisions PRIMARY KEY (id),
    CONSTRAINT uq_iot_gateway_config_revisions_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_gateway_config_revisions_version UNIQUE (tenant_id, gateway_id, version),
    CONSTRAINT fk_iot_gateway_config_revisions_gateway FOREIGN KEY (tenant_id, gateway_id)
        REFERENCES iot.gateways (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_gateway_config_revisions_version CHECK (version > 0),
    CONSTRAINT ck_iot_gateway_config_revisions_config CHECK (jsonb_typeof(config) = 'object')
);
CREATE INDEX idx_iot_gateway_config_revisions_gateway
    ON iot.gateway_config_revisions (tenant_id, gateway_id, version DESC);

CREATE TABLE iot.devices (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id   BIGINT      NOT NULL,
    gateway_id  BIGINT      NOT NULL,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    is_enabled  BOOLEAN     NOT NULL DEFAULT TRUE,
    version     INTEGER     NOT NULL DEFAULT 1,
    created_by  BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_devices PRIMARY KEY (id),
    CONSTRAINT uq_iot_devices_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_devices_gateway_code UNIQUE (tenant_id, gateway_id, code),
    CONSTRAINT fk_iot_devices_gateway FOREIGN KEY (tenant_id, gateway_id)
        REFERENCES iot.gateways (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_iot_devices_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_devices_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    CONSTRAINT ck_iot_devices_version CHECK (version > 0)
);
CREATE INDEX idx_iot_devices_gateway ON iot.devices (tenant_id, gateway_id, id);

CREATE TABLE iot.device_endpoints (
    id               BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id        BIGINT      NOT NULL,
    device_id        BIGINT      NOT NULL,
    code             TEXT        NOT NULL,
    name             TEXT        NOT NULL,
    protocol         TEXT        NOT NULL,
    host             TEXT        NOT NULL,
    port             INTEGER     NOT NULL,
    poll_interval_ms INTEGER     NOT NULL DEFAULT 1000,
    timeout_ms       INTEGER     NOT NULL DEFAULT 2000,
    params           JSONB       NOT NULL DEFAULT '{}'::JSONB,
    is_enabled       BOOLEAN     NOT NULL DEFAULT TRUE,
    version          INTEGER     NOT NULL DEFAULT 1,
    created_by       BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by       BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_device_endpoints PRIMARY KEY (id),
    CONSTRAINT uq_iot_device_endpoints_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_device_endpoints_device_code UNIQUE (tenant_id, device_id, code),
    CONSTRAINT fk_iot_device_endpoints_device FOREIGN KEY (tenant_id, device_id)
        REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_device_endpoints_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_device_endpoints_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    CONSTRAINT ck_iot_device_endpoints_protocol CHECK (protocol IN ('s7', 'modbus_tcp')),
    CONSTRAINT ck_iot_device_endpoints_host CHECK (char_length(btrim(host)) BETWEEN 1 AND 255),
    CONSTRAINT ck_iot_device_endpoints_port CHECK (port BETWEEN 1 AND 65535),
    CONSTRAINT ck_iot_device_endpoints_poll CHECK (poll_interval_ms BETWEEN 100 AND 3600000),
    CONSTRAINT ck_iot_device_endpoints_timeout CHECK (timeout_ms BETWEEN 100 AND 60000),
    CONSTRAINT ck_iot_device_endpoints_params CHECK (jsonb_typeof(params) = 'object'),
    CONSTRAINT ck_iot_device_endpoints_version CHECK (version > 0)
);
CREATE INDEX idx_iot_device_endpoints_device ON iot.device_endpoints (tenant_id, device_id, id);

CREATE TABLE iot.flow_bindings (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id    BIGINT      NOT NULL,
    device_id    BIGINT      NOT NULL,
    endpoint_id  BIGINT      NOT NULL,
    flow_key     TEXT        NOT NULL,
    template_key TEXT        NOT NULL,
    is_enabled   BOOLEAN     NOT NULL DEFAULT TRUE,
    created_by   BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by   BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_flow_bindings PRIMARY KEY (id),
    CONSTRAINT uq_iot_flow_bindings_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_flow_bindings_endpoint UNIQUE (tenant_id, endpoint_id),
    CONSTRAINT uq_iot_flow_bindings_flow_key UNIQUE (tenant_id, flow_key),
    CONSTRAINT fk_iot_flow_bindings_device FOREIGN KEY (tenant_id, device_id)
        REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_iot_flow_bindings_endpoint FOREIGN KEY (tenant_id, endpoint_id)
        REFERENCES iot.device_endpoints (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_flow_bindings_template CHECK (template_key IN ('s7_read', 'modbus_tcp_read')),
    CONSTRAINT ck_iot_flow_bindings_key CHECK (char_length(btrim(flow_key)) BETWEEN 3 AND 140)
);

CREATE TABLE iot.data_points (
    id                 BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id          BIGINT      NOT NULL,
    device_id          BIGINT      NOT NULL,
    endpoint_id        BIGINT      NOT NULL,
    code               TEXT        NOT NULL,
    name               TEXT        NOT NULL,
    address            TEXT        NOT NULL,
    register_type      TEXT,
    data_type          TEXT        NOT NULL DEFAULT 'float32',
    quantity           INTEGER     NOT NULL DEFAULT 1,
    unit               TEXT,
    scale_factor       NUMERIC(18, 6) NOT NULL DEFAULT 1,
    byte_order         TEXT        NOT NULL DEFAULT 'big_endian',
    sample_interval_ms INTEGER,
    is_enabled         BOOLEAN     NOT NULL DEFAULT TRUE,
    version            INTEGER     NOT NULL DEFAULT 1,
    created_by         BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by         BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_data_points PRIMARY KEY (id),
    CONSTRAINT uq_iot_data_points_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_data_points_endpoint_code UNIQUE (tenant_id, endpoint_id, code),
    CONSTRAINT fk_iot_data_points_endpoint FOREIGN KEY (tenant_id, endpoint_id)
        REFERENCES iot.device_endpoints (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_data_points_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_data_points_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    CONSTRAINT ck_iot_data_points_address CHECK (char_length(btrim(address)) BETWEEN 1 AND 128),
    CONSTRAINT ck_iot_data_points_register_type CHECK (
        register_type IS NULL OR register_type IN ('holding_register', 'input_register', 'coil', 'discrete_input')
    ),
    CONSTRAINT ck_iot_data_points_data_type CHECK (
        data_type IN ('bool', 'int16', 'uint16', 'int32', 'uint32', 'float32')
    ),
    CONSTRAINT ck_iot_data_points_quantity CHECK (quantity BETWEEN 1 AND 125),
    CONSTRAINT ck_iot_data_points_byte_order CHECK (
        byte_order IN ('big_endian', 'little_endian', 'big_endian_byte_swap', 'little_endian_byte_swap')
    ),
    CONSTRAINT ck_iot_data_points_sample CHECK (
        sample_interval_ms IS NULL OR sample_interval_ms BETWEEN 100 AND 3600000
    ),
    CONSTRAINT ck_iot_data_points_scale CHECK (scale_factor IS NOT NULL),
    CONSTRAINT ck_iot_data_points_version CHECK (version > 0)
);
CREATE INDEX idx_iot_data_points_endpoint ON iot.data_points (tenant_id, endpoint_id, id);

CREATE TABLE iot.point_latest (
    tenant_id    BIGINT      NOT NULL,
    point_id     BIGINT      NOT NULL,
    device_id    BIGINT      NOT NULL,
    endpoint_id  BIGINT      NOT NULL,
    value        JSONB       NOT NULL,
    quality      TEXT        NOT NULL DEFAULT 'good',
    collected_at TIMESTAMPTZ NOT NULL,
    received_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_point_latest PRIMARY KEY (point_id),
    CONSTRAINT uq_iot_point_latest_tenant_point UNIQUE (tenant_id, point_id),
    CONSTRAINT fk_iot_point_latest_point FOREIGN KEY (tenant_id, point_id)
        REFERENCES iot.data_points (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_point_latest_quality CHECK (quality IN ('good', 'bad', 'stale', 'timeout'))
);
CREATE INDEX idx_iot_point_latest_tenant ON iot.point_latest (tenant_id, received_at DESC);

CREATE TABLE iot.telemetry_batches (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id      BIGINT      NOT NULL,
    gateway_id     BIGINT      NOT NULL,
    batch_id       TEXT        NOT NULL,
    item_count     INTEGER     NOT NULL DEFAULT 0,
    accepted_count INTEGER     NOT NULL DEFAULT 0,
    received_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_telemetry_batches PRIMARY KEY (id),
    CONSTRAINT uq_iot_telemetry_batches_gateway_batch UNIQUE (tenant_id, gateway_id, batch_id),
    CONSTRAINT fk_iot_telemetry_batches_gateway FOREIGN KEY (tenant_id, gateway_id)
        REFERENCES iot.gateways (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_telemetry_batches_batch CHECK (char_length(btrim(batch_id)) BETWEEN 1 AND 100),
    CONSTRAINT ck_iot_telemetry_batches_counts CHECK (item_count >= 0 AND accepted_count >= 0)
);

CREATE TRIGGER trg_iot_gateways_set_updated_at
    BEFORE UPDATE ON iot.gateways
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_iot_devices_set_updated_at
    BEFORE UPDATE ON iot.devices
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_iot_device_endpoints_set_updated_at
    BEFORE UPDATE ON iot.device_endpoints
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_iot_flow_bindings_set_updated_at
    BEFORE UPDATE ON iot.flow_bindings
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_iot_data_points_set_updated_at
    BEFORE UPDATE ON iot.data_points
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE iot.gateways ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.gateways FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_gateways_tenant ON iot.gateways
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_gateways_platform_read ON iot.gateways
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_gateways_owner ON iot.gateways
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.gateway_config_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.gateway_config_revisions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_gateway_config_revisions_tenant ON iot.gateway_config_revisions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_gateway_config_revisions_platform_read ON iot.gateway_config_revisions
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_gateway_config_revisions_owner ON iot.gateway_config_revisions
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.devices FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_devices_tenant ON iot.devices
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_devices_platform_read ON iot.devices
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_devices_owner ON iot.devices
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.device_endpoints ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.device_endpoints FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_device_endpoints_tenant ON iot.device_endpoints
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_device_endpoints_platform_read ON iot.device_endpoints
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_device_endpoints_owner ON iot.device_endpoints
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.flow_bindings ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.flow_bindings FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_flow_bindings_tenant ON iot.flow_bindings
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_flow_bindings_platform_read ON iot.flow_bindings
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_flow_bindings_owner ON iot.flow_bindings
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.data_points ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.data_points FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_data_points_tenant ON iot.data_points
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_data_points_platform_read ON iot.data_points
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_data_points_owner ON iot.data_points
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.point_latest ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.point_latest FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_point_latest_tenant ON iot.point_latest
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_point_latest_platform_read ON iot.point_latest
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_point_latest_owner ON iot.point_latest
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.telemetry_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.telemetry_batches FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_telemetry_batches_tenant ON iot.telemetry_batches
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_telemetry_batches_platform_read ON iot.telemetry_batches
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_iot_telemetry_batches_owner ON iot.telemetry_batches
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.gateways OWNER TO db_owner;
ALTER TABLE iot.gateway_config_revisions OWNER TO db_owner;
ALTER TABLE iot.devices OWNER TO db_owner;
ALTER TABLE iot.device_endpoints OWNER TO db_owner;
ALTER TABLE iot.flow_bindings OWNER TO db_owner;
ALTER TABLE iot.data_points OWNER TO db_owner;
ALTER TABLE iot.point_latest OWNER TO db_owner;
ALTER TABLE iot.telemetry_batches OWNER TO db_owner;

GRANT USAGE ON SCHEMA iot TO tenant_executor, platform_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON
    iot.gateways, iot.gateway_config_revisions, iot.devices, iot.device_endpoints,
    iot.flow_bindings, iot.data_points, iot.point_latest, iot.telemetry_batches
    TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA iot TO tenant_executor;
GRANT SELECT ON
    iot.gateways, iot.gateway_config_revisions, iot.devices, iot.device_endpoints,
    iot.flow_bindings, iot.data_points, iot.point_latest, iot.telemetry_batches
    TO platform_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA iot FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA iot FROM PUBLIC;

-- 租户权限：查看 IoT 与维护 IoT 配置。
INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:iot:view', '查看 IoT 监控', '查看网关、设备、协议端点、数据点与最新值', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:iot:manage', '管理 IoT 配置', '创建、修改和删除网关、设备、协议端点与数据点', 'none', false, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

-- 现有租户 owner/admin 回填 IoT 权限；新租户由 tenant.initialize_roles 授予。
INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code IN ('tenant:iot:view', 'tenant:iot:manage')
ON CONFLICT DO NOTHING;

-- 租户端 IoT 菜单。
INSERT INTO tenant.menus
    (code, name, route_path, component_key, icon, menu_type, sort_order, is_visible, is_enabled)
VALUES
    ('tenant.iot', 'IoT 管理', NULL, NULL, 'wms', 'group', 35, TRUE, TRUE)
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    g.id, v.code, v.name, v.route_path, v.component_key, v.icon, 'page',
    p.id, v.sort_order, TRUE, TRUE
FROM (VALUES
    ('tenant.iot.gateways', '网关管理', '/iot/gateways', 'tenant.iot.gateways', 'rfid', 10),
    ('tenant.iot.devices', '设备管理', '/iot/devices', 'tenant.iot.devices', 'wms', 20),
    ('tenant.iot.values', '数据监控', '/iot/values', 'tenant.iot.values', 'dashboard', 30)
) AS v(code, name, route_path, component_key, icon, sort_order)
JOIN tenant.menus AS g ON g.code = 'tenant.iot'
JOIN tenant.permissions AS p ON p.code = 'tenant:iot:view'
WHERE NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = v.code);

-- 平台权限：IoT 监管只读。
INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:iot:view', '查看 IoT 监管', '查看各租户网关运行与配置同步状态', 'iot', 'normal', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.is_enabled AND r.deleted_at IS NULL
  AND r.code IN ('platform_owner', 'operations_admin')
  AND p.code = 'platform:iot:view'
ON CONFLICT DO NOTHING;

INSERT INTO platform.menus (code, name, kind, icon, sort_order)
VALUES ('iot', 'IoT 监管', 'group', 'db', 65)
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon, permission_id, sort_order, is_enabled)
SELECT
    g.id, 'platform.iot', '网关监管', 'page', 'iot', '/iot', 'platform.iot', 'wms',
    p.id, 10, true
FROM platform.menus AS g
JOIN platform.permissions AS p ON p.code = 'platform:iot:view'
WHERE g.code = 'iot'
  AND NOT EXISTS (SELECT 1 FROM platform.menus AS m WHERE m.code = 'platform.iot');
