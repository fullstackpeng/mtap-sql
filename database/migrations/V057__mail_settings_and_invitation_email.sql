-- V057：数据库存储 SMTP 配置、平台邮件设置权限与邀请邮箱开户字段。

CREATE TABLE system.mail_settings (
    id                       SMALLINT    NOT NULL DEFAULT 1,
    enabled                  BOOLEAN     NOT NULL DEFAULT FALSE,
    smtp_host                TEXT        NOT NULL DEFAULT 'smtp.qq.com',
    smtp_port                INTEGER     NOT NULL DEFAULT 465,
    smtp_secure              BOOLEAN     NOT NULL DEFAULT TRUE,
    smtp_user                TEXT,
    smtp_secret_ciphertext   BYTEA,
    from_name                TEXT        NOT NULL DEFAULT 'mtap 平台',
    from_address             TEXT,
    reply_to                 TEXT,
    tenant_app_url           TEXT        NOT NULL DEFAULT 'http://127.0.0.1:5174',
    last_test_at             TIMESTAMPTZ,
    last_test_status         TEXT,
    last_test_error          TEXT,
    version                  INTEGER     NOT NULL DEFAULT 1,
    updated_by               BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at               TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at               TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_mail_settings PRIMARY KEY (id),
    CONSTRAINT ck_mail_settings_singleton CHECK (id = 1),
    CONSTRAINT ck_mail_settings_port CHECK (smtp_port BETWEEN 1 AND 65535),
    CONSTRAINT ck_mail_settings_test_status
        CHECK (last_test_status IS NULL OR last_test_status IN ('success', 'failure')),
    CONSTRAINT ck_mail_settings_version CHECK (version > 0)
);

CREATE TRIGGER trg_mail_settings_set_updated_at
    BEFORE UPDATE ON system.mail_settings
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

INSERT INTO system.mail_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

ALTER TABLE system.mail_settings OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE ON system.mail_settings TO platform_executor;
REVOKE ALL ON system.mail_settings FROM PUBLIC;

INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:mail:read', '查看邮件设置', '查看 SMTP 配置（不含授权码）', 'mail', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:mail:update', '修改邮件设置', '修改 SMTP 配置与授权码', 'mail', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:mail:test', '测试邮件发送', '使用当前 SMTP 配置发送测试邮件', 'mail', 'normal', true, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code IN ('platform:mail:read', 'platform:mail:update', 'platform:mail:test')
ON CONFLICT DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM platform.menus AS m WHERE m.code = 'audit'),
    'platform.mail.settings', '邮件设置', 'page', 'mail-settings', '/mail-settings',
    'platform.mail.settings', 'bell', p.id, 40, TRUE, TRUE
FROM platform.permissions AS p
WHERE p.code = 'platform:mail:read'
  AND NOT EXISTS (SELECT 1 FROM platform.menus AS m WHERE m.code = 'platform.mail.settings');

DROP FUNCTION IF EXISTS api_tenant.create_invitation(BYTEA, UUID, BIGINT, TEXT, BIGINT, BYTEA, BOOLEAN);
DROP FUNCTION IF EXISTS auth.create_pending_account(TEXT, TEXT, BIGINT, UUID);
