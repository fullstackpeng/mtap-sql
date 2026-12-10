-- V005：租户主体、成员、组织与租户 RBAC 的基础表；租户表启用 FORCE RLS。

CREATE TABLE tenant.tenants (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    code           TEXT        NOT NULL,
    name           TEXT        NOT NULL,
    description    TEXT,
    timezone       TEXT        NOT NULL DEFAULT 'UTC',
    locale         TEXT        NOT NULL DEFAULT 'zh-CN',
    status         TEXT        NOT NULL DEFAULT 'pending',
    owner_member_id BIGINT,
    activated_at   TIMESTAMPTZ,
    suspended_at   TIMESTAMPTZ,
    closed_at      TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by     BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by     BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    version        INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_tenants PRIMARY KEY (id),
    CONSTRAINT uq_tenants_code UNIQUE (code),
    CONSTRAINT ck_tenants_code CHECK (code ~ '^[a-z0-9][a-z0-9-]{2,63}$'),
    CONSTRAINT ck_tenants_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 150),
    CONSTRAINT ck_tenants_status CHECK (status IN ('pending', 'active', 'suspended', 'closed')),
    CONSTRAINT ck_tenants_version CHECK (version > 0)
);

CREATE TABLE tenant.members (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id     BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    user_id       BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    department_id BIGINT,
    employee_code TEXT,
    display_name  TEXT,
    status        TEXT        NOT NULL DEFAULT 'pending',
    joined_at     TIMESTAMPTZ,
    removed_at    TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    version       INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_members PRIMARY KEY (id),
    CONSTRAINT uq_members_tenant_id_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_members_tenant_user UNIQUE (tenant_id, user_id),
    CONSTRAINT ck_members_status CHECK (status IN ('pending', 'active', 'suspended', 'removed')),
    CONSTRAINT ck_members_version CHECK (version > 0)
);
CREATE UNIQUE INDEX uidx_members_tenant_employee ON tenant.members (tenant_id, employee_code)
    WHERE employee_code IS NOT NULL AND status <> 'removed';
CREATE INDEX idx_members_tenant_status_id ON tenant.members (tenant_id, status, id);

CREATE TABLE tenant.departments (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id   BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    parent_id   BIGINT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    sort_order  INTEGER     NOT NULL DEFAULT 0,
    is_enabled  BOOLEAN     NOT NULL DEFAULT true,
    deleted_at  TIMESTAMPTZ,
    deleted_by  BIGINT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    version     INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_departments PRIMARY KEY (id),
    CONSTRAINT uq_departments_tenant_id_id UNIQUE (tenant_id, id),
    CONSTRAINT fk_departments_parent FOREIGN KEY (tenant_id, parent_id)
        REFERENCES tenant.departments (tenant_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_departments_not_self CHECK (parent_id IS NULL OR parent_id <> id),
    CONSTRAINT ck_departments_version CHECK (version > 0)
);
CREATE UNIQUE INDEX uidx_departments_root ON tenant.departments (tenant_id)
    WHERE parent_id IS NULL AND deleted_at IS NULL;
CREATE UNIQUE INDEX uidx_departments_tenant_code ON tenant.departments (tenant_id, code)
    WHERE deleted_at IS NULL;
CREATE INDEX idx_departments_tenant_parent ON tenant.departments (tenant_id, parent_id, sort_order, id)
    WHERE deleted_at IS NULL;

ALTER TABLE tenant.members
    ADD CONSTRAINT fk_members_department FOREIGN KEY (tenant_id, department_id)
    REFERENCES tenant.departments (tenant_id, id) ON DELETE RESTRICT;

ALTER TABLE tenant.tenants
    ADD CONSTRAINT fk_tenants_owner_member FOREIGN KEY (id, owner_member_id)
    REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT;

CREATE TABLE tenant.organization_guards (
    tenant_id BIGINT PRIMARY KEY REFERENCES tenant.tenants (id) ON DELETE RESTRICT
);

CREATE TRIGGER trg_tenants_set_updated_at
    BEFORE UPDATE ON tenant.tenants
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_tenant_members_set_updated_at
    BEFORE UPDATE ON tenant.members
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_departments_set_updated_at
    BEFORE UPDATE ON tenant.departments
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

-- RLS：租户主体以 id 为归属键；子表以 tenant_id 为归属键。
ALTER TABLE tenant.tenants ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.tenants FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenants_tenant_isolation ON tenant.tenants
    FOR ALL TO tenant_executor
    USING (id = common.current_tenant_id())
    WITH CHECK (id = common.current_tenant_id());
CREATE POLICY rls_tenants_bootstrap ON tenant.tenants
    FOR SELECT TO db_owner USING (true);

ALTER TABLE tenant.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.members FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_members_tenant_isolation ON tenant.members
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_members_bootstrap ON tenant.members
    FOR SELECT TO db_owner USING (true);

ALTER TABLE tenant.departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.departments FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_departments_tenant_isolation ON tenant.departments
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_departments_bootstrap ON tenant.departments
    FOR SELECT TO db_owner USING (true);

ALTER TABLE tenant.organization_guards ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.organization_guards FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_organization_guards_tenant_isolation ON tenant.organization_guards
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE tenant.tenants OWNER TO db_owner;
ALTER TABLE tenant.members OWNER TO db_owner;
ALTER TABLE tenant.departments OWNER TO db_owner;
ALTER TABLE tenant.organization_guards OWNER TO db_owner;
