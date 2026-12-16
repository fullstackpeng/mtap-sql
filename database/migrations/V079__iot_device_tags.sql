-- V079：IoT 设备标签预设（租户级标签分类 + 预设标签选项 + 设备标签关联）。
-- 设备标签用于展示与筛选，不影响 Node-RED 采集流程或配置版本。

CREATE TABLE iot.tag_dimensions (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id     BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    code          TEXT        NOT NULL,
    name          TEXT        NOT NULL,
    allow_multiple BOOLEAN    NOT NULL DEFAULT FALSE,
    sort_order    INTEGER     NOT NULL DEFAULT 0,
    is_enabled    BOOLEAN     NOT NULL DEFAULT TRUE,
    version       INTEGER     NOT NULL DEFAULT 1,
    created_by    BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by    BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_tag_dimensions PRIMARY KEY (id),
    CONSTRAINT uq_iot_tag_dimensions_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_tag_dimensions_tenant_code UNIQUE (tenant_id, code),
    CONSTRAINT ck_iot_tag_dimensions_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_tag_dimensions_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_iot_tag_dimensions_version CHECK (version > 0)
);
CREATE INDEX idx_iot_tag_dimensions_tenant ON iot.tag_dimensions (tenant_id, sort_order, id);

CREATE TABLE iot.tag_options (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id    BIGINT      NOT NULL,
    dimension_id BIGINT      NOT NULL,
    code         TEXT        NOT NULL,
    name         TEXT        NOT NULL,
    sort_order   INTEGER     NOT NULL DEFAULT 0,
    is_enabled   BOOLEAN     NOT NULL DEFAULT TRUE,
    version      INTEGER     NOT NULL DEFAULT 1,
    created_by   BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by   BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_tag_options PRIMARY KEY (id),
    CONSTRAINT uq_iot_tag_options_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_iot_tag_options_dimension_code UNIQUE (tenant_id, dimension_id, code),
    CONSTRAINT fk_iot_tag_options_dimension FOREIGN KEY (tenant_id, dimension_id)
        REFERENCES iot.tag_dimensions (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_iot_tag_options_code CHECK (code ~ '^[a-z0-9][a-z0-9_-]{1,63}$'),
    CONSTRAINT ck_iot_tag_options_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_iot_tag_options_version CHECK (version > 0)
);
CREATE INDEX idx_iot_tag_options_dimension ON iot.tag_options (tenant_id, dimension_id, sort_order, id);

CREATE TABLE iot.device_tags (
    tenant_id    BIGINT      NOT NULL,
    device_id    BIGINT      NOT NULL,
    option_id    BIGINT      NOT NULL,
    created_by   BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_iot_device_tags PRIMARY KEY (tenant_id, device_id, option_id),
    CONSTRAINT fk_iot_device_tags_device FOREIGN KEY (tenant_id, device_id)
        REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_iot_device_tags_option FOREIGN KEY (tenant_id, option_id)
        REFERENCES iot.tag_options (tenant_id, id) ON DELETE CASCADE
);
CREATE INDEX idx_iot_device_tags_option ON iot.device_tags (tenant_id, option_id, device_id);

CREATE TRIGGER trg_iot_tag_dimensions_set_updated_at
    BEFORE UPDATE ON iot.tag_dimensions
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_iot_tag_options_set_updated_at
    BEFORE UPDATE ON iot.tag_options
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE iot.tag_dimensions ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.tag_dimensions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_tag_dimensions_tenant ON iot.tag_dimensions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_tag_dimensions_owner ON iot.tag_dimensions
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.tag_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.tag_options FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_tag_options_tenant ON iot.tag_options
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_tag_options_owner ON iot.tag_options
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.device_tags ENABLE ROW LEVEL SECURITY;
ALTER TABLE iot.device_tags FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_iot_device_tags_tenant ON iot.device_tags
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_iot_device_tags_owner ON iot.device_tags
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE iot.tag_dimensions OWNER TO db_owner;
ALTER TABLE iot.tag_options OWNER TO db_owner;
ALTER TABLE iot.device_tags OWNER TO db_owner;

GRANT SELECT, INSERT, UPDATE, DELETE ON
    iot.tag_dimensions, iot.tag_options, iot.device_tags
    TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA iot TO tenant_executor;
REVOKE ALL ON iot.tag_dimensions, iot.tag_options, iot.device_tags FROM PUBLIC;

-- 租户端「标签预设」菜单。
INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    g.id, 'tenant.iot.tags', '标签预设', '/iot/tags', 'tenant.iot.tags', 'db', 'page',
    p.id, 25, TRUE, TRUE
FROM tenant.menus AS g
JOIN tenant.permissions AS p ON p.code = 'tenant:iot:view'
WHERE g.code = 'tenant.iot'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.iot.tags');

-- 为现有租户预置默认标签分类与标签项；租户可在「标签预设」中自行维护。
INSERT INTO iot.tag_dimensions
    (tenant_id, code, name, allow_multiple, sort_order, is_enabled)
SELECT t.id, v.code, v.name, v.allow_multiple, v.sort_order, TRUE
FROM tenant.tenants AS t
CROSS JOIN (VALUES
    ('factory', '厂区', FALSE, 10),
    ('workshop', '车间', FALSE, 20),
    ('device_type', '设备类型', TRUE, 30),
    ('floor', '楼层', FALSE, 40)
) AS v(code, name, allow_multiple, sort_order)
ON CONFLICT (tenant_id, code) DO NOTHING;

INSERT INTO iot.tag_options
    (tenant_id, dimension_id, code, name, sort_order, is_enabled)
SELECT t.id, d.id, v.code, v.name, v.sort_order, TRUE
FROM tenant.tenants AS t
JOIN iot.tag_dimensions AS d ON d.tenant_id = t.id
JOIN (VALUES
    ('factory', 'factory_1', '一厂区', 10),
    ('factory', 'factory_2', '二厂区', 20),
    ('workshop', 'injection', '注塑车间', 10),
    ('workshop', 'assembly', '装配车间', 20),
    ('workshop', 'packaging', '包装车间', 30),
    ('device_type', 'plc', 'PLC', 10),
    ('device_type', 'inverter', '变频器', 20),
    ('device_type', 'meter', '电表', 30),
    ('device_type', 'sensor', '传感器', 40),
    ('device_type', 'pump', '泵', 50),
    ('floor', 'floor_1', '一楼', 10),
    ('floor', 'floor_2', '二楼', 20),
    ('floor', 'floor_3', '三楼', 30),
    ('floor', 'floor_b1', '负一层', 40)
) AS v(dimension_code, code, name, sort_order)
    ON v.dimension_code = d.code
ON CONFLICT (tenant_id, dimension_id, code) DO NOTHING;
