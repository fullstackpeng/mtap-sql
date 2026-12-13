-- V032：租户 RBAC 目录、角色、授权、菜单与事件（文档 06 第 6.2 节）。
-- permissions/menus 为全局受控目录；其余为租户表并启用 FORCE RLS。
-- 本阶段尚未建立 core 产品功能目录，permissions.feature_id 暂允许 NULL；
-- 订阅读取权限由受控函数直接校验，后续 core 功能上线后再绑定 feature_id。

CREATE TABLE tenant.roles (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id   BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    is_builtin  BOOLEAN     NOT NULL DEFAULT FALSE,
    is_enabled  BOOLEAN     NOT NULL DEFAULT TRUE,
    version     INTEGER     NOT NULL DEFAULT 1,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    deleted_at  TIMESTAMPTZ,
    deleted_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_tenant_roles PRIMARY KEY (id),
    CONSTRAINT uq_tenant_roles_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_tenant_roles_tenant_code UNIQUE (tenant_id, code),
    CONSTRAINT ck_tenant_roles_code CHECK (code ~ '^[a-z][a-z0-9_]{1,63}$'),
    CONSTRAINT ck_tenant_roles_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_tenant_roles_version CHECK (version > 0)
);
CREATE INDEX idx_tenant_roles_active
    ON tenant.roles (tenant_id, is_enabled, id) WHERE deleted_at IS NULL;

CREATE TABLE tenant.permissions (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    code         TEXT    NOT NULL,
    name         TEXT    NOT NULL,
    description  TEXT,
    feature_id   BIGINT REFERENCES product.features (id) ON DELETE RESTRICT,
    scope_kind   TEXT    NOT NULL DEFAULT 'none',
    is_delegable BOOLEAN NOT NULL DEFAULT TRUE,
    risk_level   TEXT    NOT NULL DEFAULT 'normal',
    is_enabled   BOOLEAN NOT NULL DEFAULT TRUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_tenant_permissions PRIMARY KEY (id),
    CONSTRAINT uq_tenant_permissions_code UNIQUE (code),
    CONSTRAINT ck_tenant_permissions_scope CHECK (scope_kind IN ('none', 'record')),
    CONSTRAINT ck_tenant_permissions_risk CHECK (risk_level IN ('normal', 'high'))
);
CREATE INDEX idx_tenant_permissions_feature
    ON tenant.permissions (feature_id, is_enabled);

CREATE TABLE tenant.member_roles (
    tenant_id  BIGINT NOT NULL,
    member_id  BIGINT NOT NULL,
    role_id    BIGINT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_tenant_member_roles PRIMARY KEY (tenant_id, member_id, role_id),
    CONSTRAINT fk_tenant_member_roles_member FOREIGN KEY (tenant_id, member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_tenant_member_roles_role FOREIGN KEY (tenant_id, role_id)
        REFERENCES tenant.roles (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX idx_tenant_member_roles_role
    ON tenant.member_roles (tenant_id, role_id, member_id);

CREATE TABLE tenant.role_permissions (
    tenant_id     BIGINT NOT NULL,
    role_id       BIGINT NOT NULL,
    permission_id BIGINT NOT NULL REFERENCES tenant.permissions (id) ON DELETE RESTRICT,
    data_scope    TEXT   NOT NULL DEFAULT 'none',
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_tenant_role_permissions PRIMARY KEY (tenant_id, role_id, permission_id),
    CONSTRAINT fk_tenant_role_permissions_role FOREIGN KEY (tenant_id, role_id)
        REFERENCES tenant.roles (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_tenant_role_permissions_scope CHECK (
        data_scope IN ('none', 'self', 'department', 'department_tree', 'custom_departments', 'all')
    )
);
CREATE INDEX idx_tenant_role_permissions_permission
    ON tenant.role_permissions (tenant_id, permission_id, role_id);

CREATE TABLE tenant.role_permission_departments (
    tenant_id     BIGINT NOT NULL,
    role_id       BIGINT NOT NULL,
    permission_id BIGINT NOT NULL,
    department_id BIGINT NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_tenant_role_permission_departments
        PRIMARY KEY (tenant_id, role_id, permission_id, department_id),
    CONSTRAINT fk_tenant_rpd_role_permission FOREIGN KEY (tenant_id, role_id, permission_id)
        REFERENCES tenant.role_permissions (tenant_id, role_id, permission_id) ON DELETE RESTRICT,
    CONSTRAINT fk_tenant_rpd_department FOREIGN KEY (tenant_id, department_id)
        REFERENCES tenant.departments (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX idx_tenant_rpd_department
    ON tenant.role_permission_departments (tenant_id, department_id, role_id, permission_id);

CREATE TABLE tenant.menus (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    parent_id     BIGINT REFERENCES tenant.menus (id) ON DELETE RESTRICT,
    code          TEXT        NOT NULL,
    name          TEXT        NOT NULL,
    route_path    TEXT,
    component_key TEXT,
    icon          TEXT,
    menu_type     TEXT        NOT NULL,
    permission_id BIGINT REFERENCES tenant.permissions (id) ON DELETE RESTRICT,
    sort_order    INTEGER     NOT NULL DEFAULT 0,
    is_visible    BOOLEAN     NOT NULL DEFAULT TRUE,
    is_enabled    BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_tenant_menus PRIMARY KEY (id),
    CONSTRAINT uq_tenant_menus_code UNIQUE (code),
    CONSTRAINT ck_tenant_menus_type CHECK (menu_type IN ('group', 'page')),
    CONSTRAINT ck_tenant_menus_page CHECK (
        menu_type = 'group' OR (
            route_path IS NOT NULL AND component_key IS NOT NULL AND permission_id IS NOT NULL
        )
    )
);
CREATE UNIQUE INDEX uidx_tenant_menus_route
    ON tenant.menus (route_path) WHERE route_path IS NOT NULL;
CREATE INDEX idx_tenant_menus_parent_sort ON tenant.menus (parent_id, sort_order, id);

CREATE TABLE tenant.rbac_events (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    actor_user_id   BIGINT,
    actor_member_id BIGINT,
    session_id      BIGINT,
    request_id      UUID   NOT NULL,
    event_type      TEXT   NOT NULL,
    target_type     TEXT,
    target_id       BIGINT,
    before_data     JSONB,
    after_data      JSONB,
    reason          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_tenant_rbac_events PRIMARY KEY (id)
);
CREATE INDEX idx_tenant_rbac_events_tenant
    ON tenant.rbac_events (tenant_id, created_at DESC, id DESC);
CREATE INDEX idx_tenant_rbac_events_request ON tenant.rbac_events (request_id);

CREATE TRIGGER trg_tenant_roles_set_updated_at
    BEFORE UPDATE ON tenant.roles
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_tenant_permissions_set_updated_at
    BEFORE UPDATE ON tenant.permissions
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_tenant_menus_set_updated_at
    BEFORE UPDATE ON tenant.menus
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE tenant.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.roles FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_roles_isolation ON tenant.roles
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.member_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.member_roles FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_member_roles_isolation ON tenant.member_roles
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.role_permissions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_role_permissions_isolation ON tenant.role_permissions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.role_permission_departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.role_permission_departments FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_rpd_isolation ON tenant.role_permission_departments
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.rbac_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.rbac_events FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_rbac_events_isolation ON tenant.rbac_events
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

GRANT SELECT, INSERT, UPDATE ON tenant.roles TO tenant_executor;
GRANT SELECT, INSERT, DELETE ON tenant.member_roles TO tenant_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON tenant.role_permissions TO tenant_executor;
GRANT SELECT, INSERT, DELETE ON tenant.role_permission_departments TO tenant_executor;
GRANT SELECT, INSERT ON tenant.rbac_events TO tenant_executor;
GRANT SELECT ON tenant.permissions, tenant.menus TO tenant_executor, platform_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA tenant TO tenant_executor;
REVOKE ALL ON tenant.roles, tenant.permissions, tenant.member_roles,
    tenant.role_permissions, tenant.role_permission_departments,
    tenant.menus, tenant.rbac_events FROM PUBLIC;

ALTER TABLE tenant.roles OWNER TO db_owner;
ALTER TABLE tenant.permissions OWNER TO db_owner;
ALTER TABLE tenant.member_roles OWNER TO db_owner;
ALTER TABLE tenant.role_permissions OWNER TO db_owner;
ALTER TABLE tenant.role_permission_departments OWNER TO db_owner;
ALTER TABLE tenant.menus OWNER TO db_owner;
ALTER TABLE tenant.rbac_events OWNER TO db_owner;
