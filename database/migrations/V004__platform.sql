-- V004：平台成员、角色、权限、菜单目录的最小闭环，含内置角色/权限种子。

CREATE TABLE platform.members (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id     BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    status      TEXT        NOT NULL DEFAULT 'pending',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT,
    updated_by  BIGINT,
    version     INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_members PRIMARY KEY (id),
    CONSTRAINT uq_members_user_id UNIQUE (user_id),
    CONSTRAINT ck_members_status CHECK (status IN ('pending', 'active', 'suspended', 'removed')),
    CONSTRAINT ck_members_version CHECK (version > 0)
);
CREATE INDEX idx_members_status_id ON platform.members (status, id);

CREATE TABLE platform.roles (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    is_builtin  BOOLEAN     NOT NULL DEFAULT false,
    is_enabled  BOOLEAN     NOT NULL DEFAULT true,
    deleted_at  TIMESTAMPTZ,
    deleted_by  BIGINT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT,
    updated_by  BIGINT,
    version     INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_roles PRIMARY KEY (id),
    CONSTRAINT uq_roles_code UNIQUE (code),
    CONSTRAINT ck_roles_code CHECK (code ~ '^[a-z][a-z0-9_]{2,63}$'),
    CONSTRAINT ck_roles_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_roles_version CHECK (version > 0)
);

CREATE TABLE platform.permissions (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    code         TEXT    NOT NULL,
    name         TEXT    NOT NULL,
    description  TEXT,
    module       TEXT    NOT NULL,
    risk_level   TEXT    NOT NULL DEFAULT 'normal',
    is_delegable BOOLEAN NOT NULL DEFAULT true,
    is_enabled   BOOLEAN NOT NULL DEFAULT true,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_permissions PRIMARY KEY (id),
    CONSTRAINT uq_permissions_code UNIQUE (code),
    CONSTRAINT ck_permissions_code CHECK (code ~ '^platform:[a-z_]+:[a-z_]+$'),
    CONSTRAINT ck_permissions_risk CHECK (risk_level IN ('normal', 'high'))
);
CREATE INDEX idx_permissions_module_enabled ON platform.permissions (module, is_enabled);

CREATE TABLE platform.member_roles (
    member_id  BIGINT NOT NULL REFERENCES platform.members (id) ON DELETE RESTRICT,
    role_id    BIGINT NOT NULL REFERENCES platform.roles (id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by BIGINT,
    CONSTRAINT pk_member_roles PRIMARY KEY (member_id, role_id)
);
CREATE INDEX idx_member_roles_role_member ON platform.member_roles (role_id, member_id);

CREATE TABLE platform.role_permissions (
    role_id       BIGINT NOT NULL REFERENCES platform.roles (id) ON DELETE RESTRICT,
    permission_id BIGINT NOT NULL REFERENCES platform.permissions (id) ON DELETE RESTRICT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT,
    CONSTRAINT pk_role_permissions PRIMARY KEY (role_id, permission_id)
);
CREATE INDEX idx_role_permissions_permission_role ON platform.role_permissions (permission_id, role_id);

CREATE TABLE platform.rbac_guard (
    id SMALLINT PRIMARY KEY CHECK (id = 1)
);
INSERT INTO platform.rbac_guard (id) VALUES (1);

CREATE TRIGGER trg_platform_members_set_updated_at
    BEFORE UPDATE ON platform.members
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_platform_roles_set_updated_at
    BEFORE UPDATE ON platform.roles
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

-- 系统内置权限：Versioned 种子，不允许运行时创建。
INSERT INTO platform.permissions (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:member:list', '查看平台成员', 'member', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:role:list', '查看平台角色', 'role', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:permission:list', '查看权限目录', 'permission', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:menu:list', '查看菜单目录', 'menu', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:audit:list', '查看平台审计', 'audit', 'normal', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.roles (code, name, is_builtin, is_enabled, created_at, updated_at)
VALUES
    ('platform_owner', '平台所有者', true, true, clock_timestamp(), clock_timestamp()),
    ('security_admin', '安全管理员', true, true, clock_timestamp(), clock_timestamp()),
    ('operations_admin', '运营管理员', true, true, clock_timestamp(), clock_timestamp()),
    ('auditor', '审计员', true, true, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'auditor' AND p.code IN (
    'platform:member:list', 'platform:role:list', 'platform:permission:list',
    'platform:menu:list', 'platform:audit:list'
)
ON CONFLICT DO NOTHING;

ALTER TABLE platform.members OWNER TO db_owner;
ALTER TABLE platform.roles OWNER TO db_owner;
ALTER TABLE platform.permissions OWNER TO db_owner;
ALTER TABLE platform.member_roles OWNER TO db_owner;
ALTER TABLE platform.role_permissions OWNER TO db_owner;
ALTER TABLE platform.rbac_guard OWNER TO db_owner;
