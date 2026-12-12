-- V014：租户邀请表（文档 04 第 4.7 节）。平台开户签发初始所有者邀请，受控接受后设置所有者。

CREATE TABLE tenant.invitations (
    id                BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id         BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    target_user_id    BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    invited_by        BIGINT,
    issued_by_user_id BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    department_id     BIGINT,
    token_hash        BYTEA       NOT NULL,
    purpose           TEXT        NOT NULL,
    status            TEXT        NOT NULL DEFAULT 'pending',
    expires_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp() + interval '24 hours',
    accepted_at       TIMESTAMPTZ,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_invitations PRIMARY KEY (id),
    CONSTRAINT uq_invitations_token_hash UNIQUE (token_hash),
    CONSTRAINT ck_invitations_token_hash CHECK (octet_length(token_hash) = 32),
    CONSTRAINT ck_invitations_purpose CHECK (purpose IN ('member', 'initial_owner')),
    CONSTRAINT ck_invitations_status CHECK (status IN ('pending', 'accepted', 'revoked', 'expired')),
    CONSTRAINT ck_invitations_accepted CHECK ((status = 'accepted') = (accepted_at IS NOT NULL))
);
CREATE UNIQUE INDEX uidx_invitations_pending_user ON tenant.invitations (tenant_id, target_user_id)
    WHERE status = 'pending';
CREATE UNIQUE INDEX uidx_invitations_pending_owner ON tenant.invitations (tenant_id)
    WHERE status = 'pending' AND purpose = 'initial_owner';
CREATE INDEX idx_invitations_tenant_status_expiry ON tenant.invitations (tenant_id, status, expires_at);

ALTER TABLE tenant.invitations
    ADD CONSTRAINT fk_invitations_invited_by FOREIGN KEY (tenant_id, invited_by)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT;
ALTER TABLE tenant.invitations
    ADD CONSTRAINT fk_invitations_department FOREIGN KEY (tenant_id, department_id)
        REFERENCES tenant.departments (tenant_id, id) ON DELETE RESTRICT;

CREATE TRIGGER trg_invitations_set_updated_at
    BEFORE UPDATE ON tenant.invitations
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE tenant.invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.invitations FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_invitations_tenant_isolation ON tenant.invitations
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_invitations_platform_read ON tenant.invitations
    FOR SELECT TO platform_executor USING (true);
CREATE POLICY rls_invitations_platform_write ON tenant.invitations
    FOR INSERT TO platform_executor WITH CHECK (true);

CREATE POLICY rls_invitations_platform_update ON tenant.invitations
    FOR UPDATE TO platform_executor
    USING (true) WITH CHECK (true);

GRANT SELECT, INSERT, UPDATE ON tenant.invitations TO platform_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON tenant.invitations TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA tenant TO tenant_executor, platform_executor;
REVOKE ALL ON tenant.invitations FROM PUBLIC;
ALTER TABLE tenant.invitations OWNER TO db_owner;
