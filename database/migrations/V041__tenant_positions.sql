-- V041：租户岗位与成员岗位关系（文档 04 第 4.6 节）。
-- 岗位表达组织职能，不自动授予系统权限；成员最多一个主岗位。

CREATE TABLE tenant.positions (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id   BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    sort_order  INTEGER     NOT NULL DEFAULT 0,
    is_enabled  BOOLEAN     NOT NULL DEFAULT TRUE,
    deleted_at  TIMESTAMPTZ,
    deleted_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    version     INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_positions PRIMARY KEY (id),
    CONSTRAINT uq_positions_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT ck_positions_code CHECK (code ~ '^[a-z][a-z0-9_]{0,63}$'),
    CONSTRAINT ck_positions_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_positions_sort CHECK (sort_order >= 0),
    CONSTRAINT ck_positions_version CHECK (version > 0)
);
CREATE UNIQUE INDEX uidx_positions_tenant_code
    ON tenant.positions (tenant_id, code) WHERE deleted_at IS NULL;
CREATE INDEX idx_positions_tenant_enabled
    ON tenant.positions (tenant_id, is_enabled, sort_order, id) WHERE deleted_at IS NULL;

CREATE TABLE tenant.member_positions (
    tenant_id  BIGINT NOT NULL,
    member_id  BIGINT NOT NULL,
    position_id BIGINT NOT NULL,
    is_primary BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_member_positions PRIMARY KEY (tenant_id, member_id, position_id),
    CONSTRAINT fk_member_positions_member FOREIGN KEY (tenant_id, member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_member_positions_position FOREIGN KEY (tenant_id, position_id)
        REFERENCES tenant.positions (tenant_id, id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX uidx_member_positions_primary
    ON tenant.member_positions (tenant_id, member_id) WHERE is_primary;
CREATE INDEX idx_member_positions_position
    ON tenant.member_positions (tenant_id, position_id, member_id);

CREATE TRIGGER trg_positions_set_updated_at
    BEFORE UPDATE ON tenant.positions
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE tenant.positions ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.positions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_positions_tenant ON tenant.positions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.member_positions ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.member_positions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_member_positions_tenant ON tenant.member_positions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

GRANT SELECT, INSERT, UPDATE, DELETE ON tenant.positions TO tenant_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON tenant.member_positions TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA tenant TO tenant_executor;
REVOKE ALL ON tenant.positions, tenant.member_positions FROM PUBLIC;

ALTER TABLE tenant.positions OWNER TO db_owner;
ALTER TABLE tenant.member_positions OWNER TO db_owner;
