-- V071：文件存储、公告附件与附件绑定。
-- 简化范围（相对设计 7.5）：本批不做病毒扫描队列，文件在服务端写入成功后直接为 ready；
-- 仍保留设计中的状态白名单、对象键由服务端生成、租户隔离和引用表约束。

CREATE TABLE system.file_storages (
    id                BIGINT GENERATED ALWAYS AS IDENTITY,
    name              TEXT        NOT NULL,
    provider          TEXT        NOT NULL,
    is_default        BOOLEAN     NOT NULL DEFAULT false,
    is_enabled        BOOLEAN     NOT NULL DEFAULT true,
    config            JSONB       NOT NULL DEFAULT '{}'::JSONB,
    secret_ciphertext BYTEA,
    secret_hint       TEXT,
    version           INTEGER     NOT NULL DEFAULT 1,
    created_by        BIGINT      REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_file_storages PRIMARY KEY (id),
    CONSTRAINT uq_file_storages_name UNIQUE (name),
    CONSTRAINT ck_file_storages_provider CHECK (provider IN ('local', 's3')),
    CONSTRAINT ck_file_storages_config CHECK (jsonb_typeof(config) = 'object'),
    CONSTRAINT ck_file_storages_version CHECK (version > 0),
    CONSTRAINT ck_file_storages_secret CHECK (secret_ciphertext IS NULL OR octet_length(secret_ciphertext) >= 28)
);
CREATE UNIQUE INDEX uidx_file_storages_default ON system.file_storages (is_default)
    WHERE is_default AND is_enabled;
CREATE INDEX idx_file_storages_provider ON system.file_storages (provider, is_enabled, id);

CREATE TRIGGER trg_file_storages_set_updated_at
    BEFORE UPDATE ON system.file_storages
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

CREATE TABLE system.platform_files (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    storage_id    BIGINT      NOT NULL REFERENCES system.file_storages (id) ON DELETE RESTRICT,
    object_key    TEXT        NOT NULL,
    original_name TEXT        NOT NULL,
    content_type  TEXT        NOT NULL,
    size_bytes    BIGINT      NOT NULL,
    sha256        BYTEA       NOT NULL,
    status        TEXT        NOT NULL DEFAULT 'ready',
    uploaded_by   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    deleted_at    TIMESTAMPTZ,
    version       INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_platform_files PRIMARY KEY (id),
    CONSTRAINT uq_platform_files_object_key UNIQUE (object_key),
    CONSTRAINT ck_platform_files_name CHECK (char_length(btrim(original_name)) BETWEEN 1 AND 255),
    CONSTRAINT ck_platform_files_type CHECK (char_length(btrim(content_type)) BETWEEN 1 AND 255),
    CONSTRAINT ck_platform_files_size CHECK (size_bytes > 0 AND size_bytes <= 52428800),
    CONSTRAINT ck_platform_files_sha CHECK (octet_length(sha256) = 32),
    CONSTRAINT ck_platform_files_status CHECK (status IN ('pending', 'scanning', 'ready', 'rejected', 'deleting', 'deleted')),
    CONSTRAINT ck_platform_files_version CHECK (version > 0),
    CONSTRAINT ck_platform_files_deleted CHECK (status <> 'deleted' OR deleted_at IS NOT NULL)
);
CREATE INDEX idx_platform_files_storage ON system.platform_files (storage_id, created_at DESC, id DESC);

CREATE TABLE system.tenant_files (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id     BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    storage_id    BIGINT      NOT NULL REFERENCES system.file_storages (id) ON DELETE RESTRICT,
    object_key    TEXT        NOT NULL,
    original_name TEXT        NOT NULL,
    content_type  TEXT        NOT NULL,
    size_bytes    BIGINT      NOT NULL,
    sha256        BYTEA       NOT NULL,
    status        TEXT        NOT NULL DEFAULT 'ready',
    uploaded_by   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    deleted_at    TIMESTAMPTZ,
    version       INTEGER     NOT NULL DEFAULT 1,
    CONSTRAINT pk_tenant_files PRIMARY KEY (id),
    CONSTRAINT uq_tenant_files_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_tenant_files_object_key UNIQUE (object_key),
    CONSTRAINT ck_tenant_files_name CHECK (char_length(btrim(original_name)) BETWEEN 1 AND 255),
    CONSTRAINT ck_tenant_files_type CHECK (char_length(btrim(content_type)) BETWEEN 1 AND 255),
    CONSTRAINT ck_tenant_files_size CHECK (size_bytes > 0 AND size_bytes <= 52428800),
    CONSTRAINT ck_tenant_files_sha CHECK (octet_length(sha256) = 32),
    CONSTRAINT ck_tenant_files_status CHECK (status IN ('pending', 'scanning', 'ready', 'rejected', 'deleting', 'deleted')),
    CONSTRAINT ck_tenant_files_version CHECK (version > 0),
    CONSTRAINT ck_tenant_files_deleted CHECK (status <> 'deleted' OR deleted_at IS NOT NULL)
);
CREATE INDEX idx_tenant_files_tenant ON system.tenant_files (tenant_id, created_at DESC, id DESC);

CREATE TABLE system.platform_announcement_files (
    announcement_id BIGINT      NOT NULL REFERENCES system.announcements (id) ON DELETE CASCADE,
    file_id         BIGINT      NOT NULL REFERENCES system.platform_files (id) ON DELETE RESTRICT,
    sort_order      INTEGER     NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_platform_announcement_files PRIMARY KEY (announcement_id, file_id)
);
CREATE INDEX idx_platform_announcement_files_file ON system.platform_announcement_files (file_id);

CREATE TABLE system.tenant_announcement_files (
    tenant_id       BIGINT      NOT NULL,
    announcement_id BIGINT      NOT NULL,
    file_id         BIGINT      NOT NULL,
    sort_order      INTEGER     NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_tenant_announcement_files PRIMARY KEY (tenant_id, announcement_id, file_id),
    CONSTRAINT fk_tenant_announcement_files_announcement FOREIGN KEY (tenant_id, announcement_id)
        REFERENCES system.tenant_announcements (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_tenant_announcement_files_file FOREIGN KEY (tenant_id, file_id)
        REFERENCES system.tenant_files (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX idx_tenant_announcement_files_file ON system.tenant_announcement_files (tenant_id, file_id);

ALTER TABLE system.tenant_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.tenant_files FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_files_isolation ON system.tenant_files
    USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT)
    WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT);

ALTER TABLE system.tenant_announcement_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE system.tenant_announcement_files FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_tenant_announcement_files_isolation ON system.tenant_announcement_files
    USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT)
    WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::BIGINT);

ALTER TABLE system.file_storages OWNER TO db_owner;
ALTER TABLE system.platform_files OWNER TO db_owner;
ALTER TABLE system.tenant_files OWNER TO db_owner;
ALTER TABLE system.platform_announcement_files OWNER TO db_owner;
ALTER TABLE system.tenant_announcement_files OWNER TO db_owner;

GRANT SELECT, INSERT, UPDATE ON system.file_storages TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON system.platform_files TO platform_executor;
GRANT SELECT, INSERT ON system.platform_announcement_files TO platform_executor;
GRANT SELECT ON system.tenant_announcement_files TO platform_executor;
GRANT USAGE ON SEQUENCE system.file_storages_id_seq, system.platform_files_id_seq TO platform_executor;

GRANT SELECT, INSERT, UPDATE ON system.tenant_files TO tenant_executor;
GRANT SELECT, INSERT, DELETE ON system.tenant_announcement_files TO tenant_executor;
GRANT USAGE ON SEQUENCE system.tenant_files_id_seq TO tenant_executor;

REVOKE ALL ON system.file_storages FROM PUBLIC;
REVOKE ALL ON system.platform_files FROM PUBLIC;
REVOKE ALL ON system.tenant_files FROM PUBLIC;
REVOKE ALL ON system.platform_announcement_files FROM PUBLIC;
REVOKE ALL ON system.tenant_announcement_files FROM PUBLIC;
