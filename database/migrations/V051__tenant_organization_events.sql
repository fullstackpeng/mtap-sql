-- V051：租户组织审计事件。成功变更与事件同事务提交，运行时禁止更新和删除。

CREATE TABLE tenant.organization_events (
    id                        BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id                 BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    actor_user_id             BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    actor_member_id           BIGINT,
    actor_platform_member_id  BIGINT      REFERENCES platform.members (id) ON DELETE RESTRICT,
    event_code                TEXT        NOT NULL,
    target_type               TEXT        NOT NULL,
    target_id                 BIGINT,
    reason                    TEXT,
    before_data               JSONB,
    after_data                JSONB,
    request_id                UUID        NOT NULL,
    created_at                TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_organization_events PRIMARY KEY (id),
    CONSTRAINT ck_organization_events_target
        CHECK (target_type IN ('tenant', 'member', 'department', 'position', 'invitation', 'ownership')),
    CONSTRAINT ck_organization_events_request CHECK (request_id IS NOT NULL)
);
CREATE INDEX idx_organization_events_tenant_created
    ON tenant.organization_events (tenant_id, created_at DESC, id DESC);
CREATE INDEX idx_organization_events_target
    ON tenant.organization_events (tenant_id, target_type, target_id, created_at DESC);
CREATE INDEX idx_organization_events_request
    ON tenant.organization_events (request_id);

ALTER TABLE tenant.organization_events
    ADD CONSTRAINT fk_organization_events_member
        FOREIGN KEY (tenant_id, actor_member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT;

ALTER TABLE tenant.organization_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.organization_events FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_organization_events_tenant_isolation ON tenant.organization_events
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_organization_events_platform_read ON tenant.organization_events
    FOR SELECT TO platform_executor USING (true);

GRANT SELECT, INSERT ON tenant.organization_events TO tenant_executor;
GRANT SELECT ON tenant.organization_events TO platform_executor;
GRANT USAGE ON SEQUENCE tenant.organization_events_id_seq TO tenant_executor, platform_executor;
REVOKE ALL ON tenant.organization_events FROM PUBLIC;
ALTER TABLE tenant.organization_events OWNER TO db_owner;
