-- V054：租户所有者交接与交接请求表。

CREATE TABLE tenant.ownership_transfers (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id      BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    from_member_id BIGINT      NOT NULL,
    to_member_id   BIGINT      NOT NULL,
    status         TEXT        NOT NULL DEFAULT 'pending',
    expires_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp() + interval '24 hours',
    accepted_at    TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_ownership_transfers PRIMARY KEY (id),
    CONSTRAINT ck_ownership_transfers_status
        CHECK (status IN ('pending', 'accepted', 'cancelled', 'expired')),
    CONSTRAINT ck_ownership_transfers_distinct CHECK (from_member_id <> to_member_id),
    CONSTRAINT ck_ownership_transfers_accepted
        CHECK ((status = 'accepted') = (accepted_at IS NOT NULL)),
    CONSTRAINT fk_ownership_transfers_from FOREIGN KEY (tenant_id, from_member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_ownership_transfers_to FOREIGN KEY (tenant_id, to_member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX uidx_ownership_transfers_pending
    ON tenant.ownership_transfers (tenant_id)
    WHERE status = 'pending';
CREATE INDEX idx_ownership_transfers_tenant_created
    ON tenant.ownership_transfers (tenant_id, created_at DESC, id DESC);

CREATE TRIGGER trg_ownership_transfers_set_updated_at
    BEFORE UPDATE ON tenant.ownership_transfers
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE tenant.ownership_transfers ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.ownership_transfers FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_ownership_transfers_tenant_isolation ON tenant.ownership_transfers
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_ownership_transfers_platform_read ON tenant.ownership_transfers
    FOR SELECT TO platform_executor USING (true);

GRANT SELECT, INSERT, UPDATE ON tenant.ownership_transfers TO tenant_executor;
GRANT SELECT ON tenant.ownership_transfers TO platform_executor;
GRANT USAGE ON SEQUENCE tenant.ownership_transfers_id_seq TO tenant_executor;
REVOKE ALL ON tenant.ownership_transfers FROM PUBLIC;
ALTER TABLE tenant.ownership_transfers OWNER TO db_owner;

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:ownership:transfer', '发起所有权交接', '发起或取消租户所有权交接', 'none', false, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code = 'tenant_owner'
  AND p.code = 'tenant:ownership:transfer'
ON CONFLICT DO NOTHING;
