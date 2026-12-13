-- V066：平台公告、目标租户、阅读记录与租户公告。

CREATE TABLE system.announcements (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    title        TEXT        NOT NULL,
    body         TEXT        NOT NULL,
    audience     TEXT        NOT NULL,
    status       TEXT        NOT NULL DEFAULT 'draft',
    publish_at   TIMESTAMPTZ,
    expires_at   TIMESTAMPTZ,
    published_by BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_by   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    version      INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_announcements PRIMARY KEY (id),
    CONSTRAINT ck_announcements_title CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    CONSTRAINT ck_announcements_body CHECK (octet_length(body) <= 65536),
    CONSTRAINT ck_announcements_audience CHECK (audience IN ('platform', 'all_tenants', 'selected_tenants')),
    CONSTRAINT ck_announcements_status CHECK (status IN ('draft', 'published', 'withdrawn')),
    CONSTRAINT ck_announcements_publish CHECK (status <> 'published' OR publish_at IS NOT NULL),
    CONSTRAINT ck_announcements_expiry CHECK (expires_at IS NULL OR publish_at IS NULL OR expires_at > publish_at),
    CONSTRAINT ck_announcements_version CHECK (version > 0)
);

CREATE TABLE system.announcement_targets (
    announcement_id BIGINT      NOT NULL REFERENCES system.announcements (id) ON DELETE CASCADE,
    tenant_id       BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_announcement_targets PRIMARY KEY (announcement_id, tenant_id)
);
CREATE INDEX idx_announcement_targets_tenant ON system.announcement_targets (tenant_id, announcement_id);

CREATE TABLE system.announcement_receipts (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    announcement_id BIGINT      NOT NULL REFERENCES system.announcements (id) ON DELETE CASCADE,
    user_id         BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    context_type    TEXT        NOT NULL,
    tenant_id       BIGINT      REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    read_at         TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_announcement_receipts PRIMARY KEY (id),
    CONSTRAINT ck_announcement_receipts_context CHECK (context_type IN ('platform', 'tenant')),
    CONSTRAINT ck_announcement_receipts_tenant CHECK (
        (context_type = 'platform' AND tenant_id IS NULL)
        OR (context_type = 'tenant' AND tenant_id IS NOT NULL)
    )
);
CREATE UNIQUE INDEX uidx_announcement_receipts_platform
    ON system.announcement_receipts (announcement_id, user_id) WHERE context_type = 'platform';
CREATE UNIQUE INDEX uidx_announcement_receipts_tenant
    ON system.announcement_receipts (tenant_id, announcement_id, user_id) WHERE context_type = 'tenant';

CREATE TABLE system.tenant_announcements (
    id           BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id    BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    title        TEXT        NOT NULL,
    body         TEXT        NOT NULL,
    status       TEXT        NOT NULL DEFAULT 'draft',
    publish_at   TIMESTAMPTZ,
    expires_at   TIMESTAMPTZ,
    published_by BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_by   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    version      INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_tenant_announcements PRIMARY KEY (id),
    CONSTRAINT uq_tenant_announcements_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT ck_tenant_announcements_title CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    CONSTRAINT ck_tenant_announcements_body CHECK (octet_length(body) <= 65536),
    CONSTRAINT ck_tenant_announcements_status CHECK (status IN ('draft', 'published', 'withdrawn')),
    CONSTRAINT ck_tenant_announcements_publish CHECK (status <> 'published' OR publish_at IS NOT NULL),
    CONSTRAINT ck_tenant_announcements_expiry CHECK (expires_at IS NULL OR publish_at IS NULL OR expires_at > publish_at),
    CONSTRAINT ck_tenant_announcements_version CHECK (version > 0)
);
CREATE INDEX idx_tenant_announcements_tenant_status
    ON system.tenant_announcements (tenant_id, status, publish_at DESC, id DESC);

CREATE TABLE system.tenant_announcement_receipts (
    tenant_id       BIGINT      NOT NULL,
    announcement_id BIGINT      NOT NULL,
    member_id       BIGINT      NOT NULL,
    read_at         TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_tenant_announcement_receipts PRIMARY KEY (tenant_id, announcement_id, member_id),
    CONSTRAINT fk_tenant_announcement_receipts_announcement FOREIGN KEY (tenant_id, announcement_id)
        REFERENCES system.tenant_announcements (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_tenant_announcement_receipts_member FOREIGN KEY (tenant_id, member_id)
        REFERENCES tenant.members (tenant_id, id) ON DELETE RESTRICT
);

ALTER TABLE system.announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.announcements FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_announcements_platform ON system.announcements
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);
CREATE POLICY rls_announcements_owner ON system.announcements
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE system.announcement_targets ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.announcement_targets FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_announcement_targets_platform ON system.announcement_targets
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);
CREATE POLICY rls_announcement_targets_owner ON system.announcement_targets
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE system.announcement_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.announcement_receipts FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_announcement_receipts_platform ON system.announcement_receipts
    FOR ALL TO platform_executor
    USING (context_type = 'platform') WITH CHECK (context_type = 'platform');
CREATE POLICY rls_announcement_receipts_tenant ON system.announcement_receipts
    FOR ALL TO tenant_executor
    USING (context_type = 'tenant' AND tenant_id = common.current_tenant_id())
    WITH CHECK (context_type = 'tenant' AND tenant_id = common.current_tenant_id());
CREATE POLICY rls_announcement_receipts_owner ON system.announcement_receipts
    FOR ALL TO db_owner USING (true) WITH CHECK (true);

ALTER TABLE system.tenant_announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.tenant_announcements FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_announcements_isolation ON system.tenant_announcements
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE system.tenant_announcement_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.tenant_announcement_receipts FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_announcement_receipts_isolation ON system.tenant_announcement_receipts
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());

ALTER TABLE system.announcements OWNER TO db_owner;
ALTER TABLE system.announcement_targets OWNER TO db_owner;
ALTER TABLE system.announcement_receipts OWNER TO db_owner;
ALTER TABLE system.tenant_announcements OWNER TO db_owner;
ALTER TABLE system.tenant_announcement_receipts OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE, DELETE ON system.announcements, system.announcement_targets, system.announcement_receipts TO platform_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON system.tenant_announcements, system.tenant_announcement_receipts TO tenant_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON system.announcement_receipts TO tenant_executor;
GRANT USAGE ON SEQUENCE system.announcements_id_seq, system.announcement_receipts_id_seq TO platform_executor;
GRANT USAGE ON SEQUENCE system.tenant_announcements_id_seq TO tenant_executor;
REVOKE ALL ON system.announcements, system.announcement_targets, system.announcement_receipts,
    system.tenant_announcements, system.tenant_announcement_receipts FROM PUBLIC;

INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:announcement:list', '查看公告管理', '查看平台公告管理列表', 'announcement', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:announcement:create', '创建公告', '创建平台公告草稿', 'announcement', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:announcement:publish', '发布公告', '发布平台公告', 'announcement', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:announcement:withdraw', '撤回公告', '撤回平台公告', 'announcement', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM platform.roles AS r CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner' AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code LIKE 'platform:announcement:%'
ON CONFLICT DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM platform.menus AS m WHERE m.code = 'audit'),
    'platform.announcements', '公告管理', 'page', 'announcements', '/announcements',
    'platform.announcements', 'bell', p.id, 55, TRUE, TRUE
FROM platform.permissions AS p
WHERE p.code = 'platform:announcement:list'
  AND NOT EXISTS (SELECT 1 FROM platform.menus AS m WHERE m.code = 'platform.announcements');

INSERT INTO tenant.permissions
    (code, name, description, scope_kind, is_delegable, risk_level, created_at, updated_at)
VALUES
    ('tenant:announcement:list', '查看租户公告管理', '查看租户公告管理列表', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:announcement:create', '创建租户公告', '创建租户公告草稿', 'none', true, 'normal', clock_timestamp(), clock_timestamp()),
    ('tenant:announcement:publish', '发布租户公告', '发布租户公告', 'none', true, 'high', clock_timestamp(), clock_timestamp()),
    ('tenant:announcement:withdraw', '撤回租户公告', '撤回租户公告', 'none', true, 'high', clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO tenant.role_permissions (tenant_id, role_id, permission_id, data_scope)
SELECT r.tenant_id, r.id, p.id, 'none'
FROM tenant.roles AS r CROSS JOIN tenant.permissions AS p
WHERE r.deleted_at IS NULL AND r.code IN ('tenant_owner', 'tenant_admin')
  AND p.code LIKE 'tenant:announcement:%'
ON CONFLICT DO NOTHING;

INSERT INTO tenant.menus
    (parent_id, code, name, route_path, component_key, icon, menu_type,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM tenant.menus AS m WHERE m.code = 'tenant.organization'),
    'tenant.announcements', '公告', '/announcements', 'tenant.announcements', 'bell', 'page',
    p.id, 30, TRUE, TRUE
FROM tenant.permissions AS p
WHERE p.code = 'tenant:overview:view'
  AND NOT EXISTS (SELECT 1 FROM tenant.menus AS m WHERE m.code = 'tenant.announcements');
