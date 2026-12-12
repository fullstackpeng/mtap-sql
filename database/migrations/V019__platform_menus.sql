-- V019：平台菜单目录（文档 03 第 3.7 节）。菜单由迁移维护，稳定编码不复用。

CREATE TABLE platform.menus (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    parent_id      BIGINT REFERENCES platform.menus (id) ON DELETE RESTRICT,
    code           TEXT        NOT NULL,
    name           TEXT        NOT NULL,
    kind           TEXT        NOT NULL,
    route_name     TEXT,
    route_path     TEXT,
    component_key  TEXT,
    icon           TEXT,
    permission_id  BIGINT REFERENCES platform.permissions (id) ON DELETE RESTRICT,
    sort_order     INTEGER     NOT NULL DEFAULT 0,
    is_visible     BOOLEAN     NOT NULL DEFAULT true,
    is_enabled     BOOLEAN     NOT NULL DEFAULT true,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_menus PRIMARY KEY (id),
    CONSTRAINT uq_menus_code UNIQUE (code),
    CONSTRAINT ck_menus_kind CHECK (kind IN ('group', 'page')),
    CONSTRAINT ck_menus_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_menus_group CHECK (
        (kind = 'group' AND route_name IS NULL AND route_path IS NULL AND component_key IS NULL)
        OR kind = 'page'
    ),
    CONSTRAINT ck_menus_page CHECK (
        kind = 'group' OR (
            route_name IS NOT NULL AND route_path IS NOT NULL
            AND component_key IS NOT NULL AND permission_id IS NOT NULL
        )
    ),
    CONSTRAINT ck_menus_icon CHECK (icon IS NULL OR icon IN (
        'overview','dashboard','setting','db','rfid','wms','search','bell',
        'moon','fullscreen','user','menu','sun','fullscreenExit'
    ))
);
CREATE UNIQUE INDEX uidx_menus_page_route_name ON platform.menus (route_name)
    WHERE kind = 'page' AND route_name IS NOT NULL;
CREATE UNIQUE INDEX uidx_menus_page_route_path ON platform.menus (route_path)
    WHERE kind = 'page' AND route_path IS NOT NULL;
CREATE INDEX idx_menus_parent_sort ON platform.menus (parent_id, sort_order, id);

CREATE TRIGGER trg_menus_set_updated_at
    BEFORE UPDATE ON platform.menus
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

GRANT SELECT ON platform.menus TO platform_executor;
REVOKE ALL ON platform.menus FROM PUBLIC;
ALTER TABLE platform.menus OWNER TO db_owner;

-- 内置菜单：先插分组，再插页面（保证 parent_id 可解析）。
INSERT INTO platform.menus (code, name, kind, icon, sort_order)
VALUES
    ('tenants', '租户管理', 'group', 'wms', 20),
    ('members', '平台成员', 'group', 'user', 30),
    ('rbac', '角色权限', 'group', 'setting', 40),
    ('product', '产品与套餐', 'group', 'db', 50),
    ('subscription', '订阅管理', 'group', 'dashboard', 60),
    ('audit', '审计与系统', 'group', 'rfid', 70)
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon, permission_id, sort_order, is_enabled)
SELECT
    (SELECT m.id FROM platform.menus AS m WHERE m.code = s.parent_code),
    s.code, s.name, s.kind, s.route_name, s.route_path, s.component_key, s.icon,
    (SELECT p.id FROM platform.permissions AS p WHERE p.code = s.permission_code),
    s.sort_order, s.is_enabled
FROM (VALUES
    ('platform.overview', NULL, '运营概览', 'page', 'platform.overview', '/', 'platform.overview', 'overview', 'platform:menu:list', 10, true),
    ('platform.tenants', 'tenants', '租户列表', 'page', 'platform.tenants', '/platform/tenants', 'platform.tenants', 'wms', 'platform:tenant:list', 10, true),
    ('platform.onboarding', 'tenants', '开通审核', 'page', 'onboarding', '/tenants/onboarding', 'platform.onboarding', 'rfid', 'platform:tenant:activate', 20, true),
    ('platform.members', 'members', '成员列表', 'page', 'members', '/members', 'platform.members', 'user', 'platform:member:list', 10, true),
    ('platform.invitations', 'members', '邀请管理', 'page', 'invitations', '/invitations', 'platform.invitations', 'bell', 'platform:member:invite', 20, true),
    ('platform.roles', 'rbac', '角色管理', 'page', 'roles', '/roles', 'platform.roles', 'setting', 'platform:role:list', 10, true),
    ('platform.permissions', 'rbac', '权限目录', 'page', 'permissions', '/permissions', 'platform.permissions', 'db', 'platform:permission:list', 20, true),
    ('platform.menus', 'rbac', '菜单目录', 'page', 'menus', '/menus', 'platform.menus', 'menu', 'platform:menu:list', 30, true),
    ('platform.products', 'product', '产品管理', 'page', 'products', '/products', 'platform.products', 'db', 'platform:menu:list', 10, false),
    ('platform.features', 'product', '功能与配额', 'page', 'features', '/features', 'platform.features', 'dashboard', 'platform:menu:list', 20, false),
    ('platform.plans', 'product', '套餐版本', 'page', 'plans', '/plans', 'platform.plans', 'wms', 'platform:menu:list', 30, false),
    ('platform.subscriptions', 'subscription', '订阅列表', 'page', 'subscriptions', '/subscriptions', 'platform.subscriptions', 'dashboard', 'platform:menu:list', 10, false),
    ('platform.entitlements', 'subscription', '权益调整', 'page', 'entitlements', '/entitlements', 'platform.entitlements', 'setting', 'platform:menu:list', 20, false),
    ('platform.audit', 'audit', '审计日志', 'page', 'audit', '/audit', 'platform.audit', 'rfid', 'platform:audit:list', 10, true),
    ('platform.audit.security', 'audit', '安全事件', 'page', 'audit-security', '/audit/security', 'platform.audit.security', 'bell', 'platform:audit:security', 15, true),
    ('platform.dictionaries', 'audit', '数据字典', 'page', 'dictionaries', '/dictionaries', 'platform.dictionaries', 'db', 'platform:dictionary:list', 20, true),
    ('platform.parameters', 'audit', '系统参数', 'page', 'parameters', '/parameters', 'platform.parameters', 'setting', 'platform:menu:list', 30, false)
) AS s(code, parent_code, name, kind, route_name, route_path, component_key, icon, permission_code, sort_order, is_enabled)
WHERE NOT EXISTS (SELECT 1 FROM platform.menus AS m WHERE m.code = s.code);