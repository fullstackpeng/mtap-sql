-- V020：平台操作审计表（文档 08 第 8.3 节）。只追加，无更新/删除接口；固定事件目录由迁移管理。

CREATE TABLE audit.platform_operations (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    request_id     UUID        NOT NULL,
    correlation_id UUID,
    event_type     TEXT        NOT NULL,
    outcome        TEXT        NOT NULL,
    actor_type     TEXT        NOT NULL,
    actor_user_id  BIGINT,
    actor_member_id BIGINT,
    actor_service  TEXT,
    target_tenant_id BIGINT,
    target_type    TEXT,
    target_id      TEXT,
    reason_code    TEXT,
    before_data    JSONB,
    after_data     JSONB,
    details        JSONB       NOT NULL DEFAULT '{}'::JSONB,
    CONSTRAINT pk_platform_operations PRIMARY KEY (created_at, id),
    CONSTRAINT ck_platform_operations_outcome CHECK (outcome IN ('success', 'failure', 'denied')),
    CONSTRAINT ck_platform_operations_actor CHECK (actor_type IN ('user', 'service', 'anonymous')),
    CONSTRAINT ck_platform_operations_event CHECK (event_type ~ '^[a-z_]+(\.[a-z_]+){1,3}$')
);
CREATE INDEX idx_platform_ops_created ON audit.platform_operations (created_at DESC, id DESC);
CREATE INDEX idx_platform_ops_event ON audit.platform_operations (event_type, created_at DESC, id DESC);
CREATE INDEX idx_platform_ops_actor ON audit.platform_operations (actor_user_id, created_at DESC, id DESC);
CREATE INDEX idx_platform_ops_tenant ON audit.platform_operations (target_tenant_id, created_at DESC, id DESC);
CREATE INDEX idx_platform_ops_request ON audit.platform_operations (request_id);

GRANT INSERT, SELECT ON audit.platform_operations TO platform_executor;
REVOKE ALL ON audit.platform_operations FROM PUBLIC;
ALTER TABLE audit.platform_operations OWNER TO db_owner;

-- 审计查询权限（文档 08 第 8.6 节，复用既有 audit:list 语义，不创建同义重复项）。
INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:audit:security', '查看安全事件', 'audit', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:audit:cross_tenant', '查看跨租户审计', 'audit', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code IN ('platform_owner', 'auditor')
  AND p.code IN ('platform:audit:security', 'platform:audit:cross_tenant')
ON CONFLICT DO NOTHING;

-- 审计员也需审计日志权限（复用既有 audit:list）。
INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'auditor' AND p.code = 'platform:audit:list'
ON CONFLICT DO NOTHING;
