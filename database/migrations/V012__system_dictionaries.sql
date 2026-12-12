-- V012：系统数据字典（时区/语言），按文档 07 第 7.4 节契约落地平台全局字典。
-- 字典目录由迁移维护；全局项编码不得以 custom_ 开头；业务侧只读取有效项。

CREATE TABLE system.dictionaries (
    id                  BIGINT GENERATED ALWAYS AS IDENTITY,
    code                TEXT        NOT NULL,
    name                TEXT        NOT NULL,
    description         TEXT,
    is_tenant_extensible BOOLEAN    NOT NULL DEFAULT false,
    is_enabled          BOOLEAN     NOT NULL DEFAULT true,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_dictionaries PRIMARY KEY (id),
    CONSTRAINT uq_dictionaries_code UNIQUE (code),
    CONSTRAINT ck_dictionaries_code CHECK (code ~ '^system\.[a-z_]+$'),
    CONSTRAINT ck_dictionaries_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100)
);

CREATE TABLE system.dictionary_items (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    dictionary_id BIGINT      NOT NULL REFERENCES system.dictionaries (id) ON DELETE RESTRICT,
    code          TEXT        NOT NULL,
    label         TEXT        NOT NULL,
    description   TEXT,
    sort_order    INTEGER     NOT NULL DEFAULT 0,
    is_enabled    BOOLEAN     NOT NULL DEFAULT true,
    metadata      JSONB       NOT NULL DEFAULT '{}'::JSONB,
    version       INTEGER     NOT NULL DEFAULT 1,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_by    BIGINT      REFERENCES auth.users (id) ON DELETE SET NULL,
    CONSTRAINT pk_dictionary_items PRIMARY KEY (id),
    CONSTRAINT uq_dictionary_items_code UNIQUE (dictionary_id, code),
    CONSTRAINT ck_dictionary_items_code CHECK (code ~ '^[A-Za-z0-9][A-Za-z0-9._+/-]{1,63}$' AND code NOT LIKE 'custom\_%'),
    CONSTRAINT ck_dictionary_items_label CHECK (char_length(btrim(label)) BETWEEN 1 AND 100),
    CONSTRAINT ck_dictionary_items_version CHECK (version > 0)
);
CREATE INDEX idx_dictionary_items_enabled ON system.dictionary_items (dictionary_id, is_enabled, sort_order, id);

CREATE TRIGGER trg_dictionaries_set_updated_at
    BEFORE UPDATE ON system.dictionaries
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_dictionary_items_set_updated_at
    BEFORE UPDATE ON system.dictionary_items
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE system.dictionaries ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.dictionaries FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_dictionaries_platform ON system.dictionaries
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE system.dictionary_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.dictionary_items FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_dictionary_items_platform ON system.dictionary_items
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

GRANT SELECT, INSERT, UPDATE, DELETE ON system.dictionaries, system.dictionary_items TO platform_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA system TO platform_executor;
REVOKE ALL ON system.dictionaries, system.dictionary_items FROM PUBLIC;

ALTER TABLE system.dictionaries OWNER TO db_owner;
ALTER TABLE system.dictionary_items OWNER TO db_owner;

-- 内置字典目录（稳定编码，不重复创建）
INSERT INTO system.dictionaries (code, name, description, is_tenant_extensible)
VALUES
    ('system.timezone', '时区', '租户可选时区', false),
    ('system.locale', '语言', '租户可选语言', false)
ON CONFLICT (code) DO NOTHING;

INSERT INTO system.dictionary_items (dictionary_id, code, label, sort_order)
SELECT d.id, v.code, v.label, v.sort_order
FROM system.dictionaries AS d
CROSS JOIN (VALUES
    ('system.timezone', 'UTC', 'UTC', 10),
    ('system.timezone', 'Asia/Shanghai', '中国标准时间 (UTC+8)', 20),
    ('system.timezone', 'Asia/Tokyo', '日本标准时间 (UTC+9)', 30),
    ('system.timezone', 'Europe/London', '伦敦时间', 40),
    ('system.timezone', 'America/New_York', '纽约时间', 50),
    ('system.locale', 'zh-CN', '简体中文', 10),
    ('system.locale', 'en-US', 'English (US)', 20),
    ('system.locale', 'ja-JP', '日本語', 30)
) AS v(dictionary_code, code, label, sort_order)
WHERE d.code = v.dictionary_code
ON CONFLICT (dictionary_id, code) DO NOTHING;

-- 平台字典管理权限（文档 07 第 7.8 节）
INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:dictionary:list', '查看数据字典', 'dictionary', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:dictionary:update', '维护数据字典', 'dictionary', 'normal', true, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code IN ('platform_owner', 'operations_admin')
  AND p.code IN ('platform:dictionary:list', 'platform:dictionary:update')
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'auditor' AND p.code = 'platform:dictionary:list'
ON CONFLICT DO NOTHING;
