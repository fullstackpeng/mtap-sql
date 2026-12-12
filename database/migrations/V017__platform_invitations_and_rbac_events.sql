-- V017：平台邀请表与 RBAC 审计事件表（文档 03 第 3.3/3.8 节），并补成员管理权限种子。

CREATE TABLE platform.invitations (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    target_user_id BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    invited_by     BIGINT      NOT NULL REFERENCES platform.members (id) ON DELETE RESTRICT,
    token_hash     BYTEA       NOT NULL,
    status         TEXT        NOT NULL DEFAULT 'pending',
    expires_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp() + interval '24 hours',
    accepted_at    TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_platform_invitations PRIMARY KEY (id),
    CONSTRAINT uq_platform_invitations_token_hash UNIQUE (token_hash),
    CONSTRAINT ck_platform_invitations_token_hash CHECK (octet_length(token_hash) = 32),
    CONSTRAINT ck_platform_invitations_status CHECK (status IN ('pending', 'accepted', 'revoked', 'expired')),
    CONSTRAINT ck_platform_invitations_accepted CHECK ((status = 'accepted') = (accepted_at IS NOT NULL))
);
CREATE UNIQUE INDEX uidx_platform_invitations_pending_user ON platform.invitations (target_user_id)
    WHERE status = 'pending';
CREATE INDEX idx_platform_invitations_status_expiry ON platform.invitations (status, expires_at);

CREATE TABLE platform.rbac_events (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    actor_user_id  BIGINT,
    actor_member_id BIGINT,
    session_id     BIGINT,
    request_id     UUID        NOT NULL,
    action         TEXT        NOT NULL,
    target_type    TEXT        NOT NULL,
    target_id      BIGINT,
    outcome        TEXT        NOT NULL,
    before_data    JSONB,
    after_data     JSONB,
    reason_code    TEXT,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_rbac_events PRIMARY KEY (id),
    CONSTRAINT ck_rbac_events_outcome CHECK (outcome IN ('success', 'denied', 'failed')),
    CONSTRAINT ck_rbac_events_target CHECK (target_type IN ('member', 'role', 'permission', 'invitation', 'menu'))
);
CREATE INDEX idx_rbac_events_created ON platform.rbac_events (created_at);
CREATE INDEX idx_rbac_events_actor ON platform.rbac_events (actor_member_id, created_at);
CREATE INDEX idx_rbac_events_target ON platform.rbac_events (target_type, target_id, created_at);
CREATE INDEX idx_rbac_events_request ON platform.rbac_events (request_id);

CREATE TRIGGER trg_platform_invitations_set_updated_at
    BEFORE UPDATE ON platform.invitations
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

GRANT SELECT, INSERT, UPDATE, DELETE ON platform.invitations TO platform_executor, auth_executor;
GRANT SELECT, INSERT ON platform.rbac_events TO platform_executor, auth_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA platform TO auth_executor;

-- onboarding 受控函数需要跨 schema 调用 api_auth 的接受邀请函数。
GRANT USAGE ON SCHEMA api_auth TO platform_executor;

-- 受控创建全局账号函数归 auth_executor，需 api_platform schema USAGE 与权限校验函数 EXECUTE。
GRANT USAGE ON SCHEMA api_platform TO auth_executor;
GRANT EXECUTE ON FUNCTION api_platform.require_member_permission(BYTEA, UUID, TEXT) TO auth_executor;

-- api_auth.accept_platform_invitation 归 auth_executor，需写平台成员/事件与 rbac_guard。
GRANT SELECT, UPDATE ON platform.rbac_guard TO auth_executor;
GRANT SELECT, INSERT, UPDATE ON platform.members TO auth_executor;
REVOKE ALL ON platform.invitations, platform.rbac_events FROM PUBLIC;
ALTER TABLE platform.invitations OWNER TO db_owner;
ALTER TABLE platform.rbac_events OWNER TO db_owner;

-- 成员管理权限种子（文档 03 第 3.5 节，当前只注册已实现功能）。
INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:member:get', '查看成员详情', 'member', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:member:invite', '邀请平台成员', 'member', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:member:suspend', '暂停平台成员', 'member', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:member:resume', '恢复平台成员', 'member', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:member:remove', '移除平台成员', 'member', 'high', true, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code IN ('platform_owner', 'security_admin')
  AND p.code IN (
      'platform:member:get', 'platform:member:invite',
      'platform:member:suspend', 'platform:member:resume', 'platform:member:remove'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'auditor' AND p.code = 'platform:member:get'
ON CONFLICT DO NOTHING;
