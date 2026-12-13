-- V027：权益覆盖、配额用量与配额幂等操作（文档 05 第 5.4/5.5 节）。
-- 覆盖是绝对值替换，不是增量；有效范围不得重叠。配额用量按 gauge/UTC 月桶记录。

CREATE TABLE billing.feature_overrides (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    feature_id      BIGINT      NOT NULL,
    is_enabled      BOOLEAN     NOT NULL,
    starts_at       TIMESTAMPTZ NOT NULL,
    ends_at         TIMESTAMPTZ NOT NULL,
    reason          TEXT        NOT NULL,
    created_by      BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    revoked_at      TIMESTAMPTZ,
    revoked_by      BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_feature_overrides PRIMARY KEY (id),
    CONSTRAINT fk_feature_overrides_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_feature_overrides_feature FOREIGN KEY (product_id, feature_id)
        REFERENCES product.features (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_feature_overrides_range CHECK (ends_at > starts_at),
    CONSTRAINT ck_feature_overrides_reason CHECK (char_length(btrim(reason)) BETWEEN 1 AND 300),
    CONSTRAINT ck_feature_overrides_revoked CHECK (
        (revoked_at IS NULL AND revoked_by IS NULL)
        OR (revoked_at IS NOT NULL AND revoked_by IS NOT NULL)
    )
);
CREATE INDEX idx_feature_overrides_active
    ON billing.feature_overrides (tenant_id, subscription_id, ends_at)
    WHERE revoked_at IS NULL;
ALTER TABLE billing.feature_overrides
    ADD CONSTRAINT ex_feature_overrides_no_overlap
    EXCLUDE USING gist (
        subscription_id WITH =,
        feature_id WITH =,
        tstzrange(starts_at, ends_at, '[)') WITH &&
    ) WHERE (revoked_at IS NULL);

CREATE TABLE billing.quota_overrides (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    quota_id        BIGINT      NOT NULL,
    limit_value     BIGINT,
    is_unlimited    BOOLEAN     NOT NULL,
    starts_at       TIMESTAMPTZ NOT NULL,
    ends_at         TIMESTAMPTZ NOT NULL,
    reason          TEXT        NOT NULL,
    created_by      BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    revoked_at      TIMESTAMPTZ,
    revoked_by      BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_quota_overrides PRIMARY KEY (id),
    CONSTRAINT fk_quota_overrides_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_quota_overrides_quota FOREIGN KEY (product_id, quota_id)
        REFERENCES product.quotas (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_quota_overrides_range CHECK (ends_at > starts_at),
    CONSTRAINT ck_quota_overrides_limit CHECK (
        (is_unlimited AND limit_value IS NULL)
        OR (NOT is_unlimited AND limit_value IS NOT NULL AND limit_value >= 0)
    ),
    CONSTRAINT ck_quota_overrides_reason CHECK (char_length(btrim(reason)) BETWEEN 1 AND 300),
    CONSTRAINT ck_quota_overrides_revoked CHECK (
        (revoked_at IS NULL AND revoked_by IS NULL)
        OR (revoked_at IS NOT NULL AND revoked_by IS NOT NULL)
    )
);
CREATE INDEX idx_quota_overrides_active
    ON billing.quota_overrides (tenant_id, subscription_id, ends_at)
    WHERE revoked_at IS NULL;
ALTER TABLE billing.quota_overrides
    ADD CONSTRAINT ex_quota_overrides_no_overlap
    EXCLUDE USING gist (
        subscription_id WITH =,
        quota_id WITH =,
        tstzrange(starts_at, ends_at, '[)') WITH &&
    ) WHERE (revoked_at IS NULL);

CREATE TABLE billing.quota_usage (
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    quota_id        BIGINT      NOT NULL,
    bucket_start    DATE        NOT NULL,
    used_value      BIGINT      NOT NULL DEFAULT 0,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_quota_usage PRIMARY KEY (tenant_id, subscription_id, quota_id, bucket_start),
    CONSTRAINT fk_quota_usage_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_quota_usage_quota FOREIGN KEY (product_id, quota_id)
        REFERENCES product.quotas (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_quota_usage_used CHECK (used_value >= 0)
);
CREATE INDEX idx_quota_usage_tenant_quota ON billing.quota_usage (tenant_id, quota_id, bucket_start);

CREATE TABLE billing.quota_operations (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    quota_id        BIGINT      NOT NULL,
    operation_key   UUID        NOT NULL,
    bucket_start    DATE        NOT NULL,
    delta           BIGINT      NOT NULL,
    request_hash    BYTEA       NOT NULL,
    result_used     BIGINT      NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_quota_operations PRIMARY KEY (id),
    CONSTRAINT uq_quota_operations_key UNIQUE (tenant_id, subscription_id, quota_id, operation_key),
    CONSTRAINT fk_quota_operations_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_quota_operations_quota FOREIGN KEY (product_id, quota_id)
        REFERENCES product.quotas (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_quota_operations_delta CHECK (delta <> 0),
    CONSTRAINT ck_quota_operations_hash CHECK (octet_length(request_hash) = 32),
    CONSTRAINT ck_quota_operations_result CHECK (result_used >= 0)
);
CREATE INDEX idx_quota_operations_created ON billing.quota_operations (created_at);

ALTER TABLE billing.feature_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.feature_overrides FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_feature_overrides_tenant ON billing.feature_overrides
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_feature_overrides_platform ON billing.feature_overrides
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE billing.quota_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.quota_overrides FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_quota_overrides_tenant ON billing.quota_overrides
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_quota_overrides_platform ON billing.quota_overrides
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE billing.quota_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.quota_usage FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_quota_usage_tenant ON billing.quota_usage
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_quota_usage_platform ON billing.quota_usage
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE billing.quota_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.quota_operations FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_quota_operations_tenant ON billing.quota_operations
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_quota_operations_platform ON billing.quota_operations
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

-- 解析函数与配额操作归 tenant_executor；需要读产品目录定义。
GRANT SELECT ON product.products, product.features, product.quotas, product.plans,
    product.plan_versions, product.plan_features, product.plan_quotas
    TO tenant_executor;

GRANT SELECT, INSERT, UPDATE ON billing.feature_overrides TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON billing.quota_overrides TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON billing.quota_usage TO platform_executor, tenant_executor;
GRANT SELECT, INSERT ON billing.quota_operations TO platform_executor, tenant_executor;
GRANT SELECT ON billing.feature_overrides, billing.quota_overrides TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA billing TO platform_executor, tenant_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA billing FROM PUBLIC;

ALTER TABLE billing.feature_overrides OWNER TO db_owner;
ALTER TABLE billing.quota_overrides OWNER TO db_owner;
ALTER TABLE billing.quota_usage OWNER TO db_owner;
ALTER TABLE billing.quota_operations OWNER TO db_owner;
