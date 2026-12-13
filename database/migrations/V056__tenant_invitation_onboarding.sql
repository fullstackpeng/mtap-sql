-- V056：租户邀请受控开户（无邮件服务）。
-- 租户只发起待激活账号；被邀请人通过邀请链接设置密码并激活，账号仍是全局账号。

CREATE TABLE auth.account_onboardings (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id       BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    invitation_id BIGINT      NOT NULL REFERENCES tenant.invitations (id) ON DELETE RESTRICT,
    token_hash    BYTEA       NOT NULL,
    status        TEXT        NOT NULL DEFAULT 'pending',
    expires_at    TIMESTAMPTZ NOT NULL,
    completed_at  TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_account_onboardings PRIMARY KEY (id),
    CONSTRAINT uq_account_onboardings_token UNIQUE (token_hash),
    CONSTRAINT ck_account_onboardings_token CHECK (octet_length(token_hash) = 32),
    CONSTRAINT ck_account_onboardings_status
        CHECK (status IN ('pending', 'completed', 'superseded')),
    CONSTRAINT ck_account_onboardings_completed
        CHECK ((status = 'completed') = (completed_at IS NOT NULL))
);
CREATE INDEX idx_account_onboardings_user ON auth.account_onboardings (user_id, status);
CREATE INDEX idx_account_onboardings_expiry ON auth.account_onboardings (expires_at);

ALTER TABLE auth.account_onboardings OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE, DELETE ON auth.account_onboardings TO auth_executor;
GRANT USAGE ON SEQUENCE auth.account_onboardings_id_seq TO auth_executor;
REVOKE ALL ON auth.account_onboardings FROM PUBLIC;

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:invitation:onboard', '邀请并创建待激活账号', '邀请不存在的账号时创建待激活全局账号', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r
CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL
  AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code = 'tenant:invitation:onboard'
ON CONFLICT DO NOTHING;

DROP FUNCTION IF EXISTS api_tenant.create_invitation(BYTEA, UUID, BIGINT, TEXT, BIGINT, BYTEA);
