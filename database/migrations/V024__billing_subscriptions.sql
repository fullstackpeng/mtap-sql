-- V024：订阅容器、订阅周期、订阅事件与平台写接口幂等记录（文档 05 第 5.3/5.5/5.6 节）。
-- 订阅是租户数据，启用 FORCE RLS；有效周期使用 btree_gist 排他约束禁止重叠。

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE billing.subscriptions (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id     BIGINT      NOT NULL REFERENCES tenant.tenants (id) ON DELETE RESTRICT,
    product_id    BIGINT      NOT NULL REFERENCES product.products (id) ON DELETE RESTRICT,
    status        TEXT        NOT NULL DEFAULT 'open',
    trial_used_at TIMESTAMPTZ,
    version       INTEGER     NOT NULL DEFAULT 1,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_subscriptions PRIMARY KEY (id),
    CONSTRAINT uq_subscriptions_tenant_product UNIQUE (tenant_id, product_id),
    CONSTRAINT uq_subscriptions_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT uq_subscriptions_tenant_product_id UNIQUE (tenant_id, product_id, id),
    CONSTRAINT ck_subscriptions_status CHECK (status IN ('open', 'suspended', 'closed')),
    CONSTRAINT ck_subscriptions_version CHECK (version > 0)
);
CREATE INDEX idx_subscriptions_tenant_status ON billing.subscriptions (tenant_id, status, id);

CREATE TABLE billing.subscription_periods (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    plan_version_id BIGINT      NOT NULL,
    period_type     TEXT        NOT NULL,
    status          TEXT        NOT NULL DEFAULT 'valid',
    starts_at       TIMESTAMPTZ NOT NULL,
    ends_at         TIMESTAMPTZ NOT NULL,
    quoted_amount   NUMERIC(18, 4) NOT NULL,
    currency        TEXT        NOT NULL,
    cancelled_at    TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by      BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_subscription_periods PRIMARY KEY (id),
    CONSTRAINT uq_subscription_periods_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT fk_subscription_periods_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_subscription_periods_plan_version FOREIGN KEY (product_id, plan_version_id)
        REFERENCES product.plan_versions (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_subscription_periods_type CHECK (period_type IN ('trial', 'standard')),
    CONSTRAINT ck_subscription_periods_status CHECK (status IN ('valid', 'cancelled')),
    CONSTRAINT ck_subscription_periods_range CHECK (ends_at > starts_at),
    CONSTRAINT ck_subscription_periods_amount CHECK (quoted_amount >= 0),
    CONSTRAINT ck_subscription_periods_trial_amount CHECK (period_type <> 'trial' OR quoted_amount = 0),
    CONSTRAINT ck_subscription_periods_currency CHECK (currency ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_subscription_periods_cancelled CHECK (
        (status = 'cancelled' AND cancelled_at IS NOT NULL)
        OR (status = 'valid' AND cancelled_at IS NULL)
    )
);
CREATE INDEX idx_subscription_periods_tenant ON billing.subscription_periods (tenant_id, subscription_id, starts_at DESC);
CREATE INDEX idx_subscription_periods_plan_version ON billing.subscription_periods (plan_version_id);
ALTER TABLE billing.subscription_periods
    ADD CONSTRAINT ex_subscription_periods_valid_overlap
    EXCLUDE USING gist (
        subscription_id WITH =,
        tstzrange(starts_at, ends_at, '[)') WITH &&
    ) WHERE (status = 'valid');

CREATE TABLE billing.subscription_events (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id       BIGINT      NOT NULL,
    product_id      BIGINT      NOT NULL,
    subscription_id BIGINT      NOT NULL,
    event_type      TEXT        NOT NULL,
    actor_user_id   BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    actor_kind      TEXT        NOT NULL DEFAULT 'user',
    request_id      UUID        NOT NULL,
    before_data     JSONB,
    after_data      JSONB,
    reason          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_subscription_events PRIMARY KEY (id),
    CONSTRAINT fk_subscription_events_subscription FOREIGN KEY (tenant_id, product_id, subscription_id)
        REFERENCES billing.subscriptions (tenant_id, product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_subscription_events_actor CHECK (actor_kind IN ('user', 'system'))
);
CREATE INDEX idx_subscription_events_subscription
    ON billing.subscription_events (tenant_id, subscription_id, created_at DESC, id DESC);
CREATE INDEX idx_subscription_events_request ON billing.subscription_events (request_id);

CREATE TABLE billing.management_requests (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    actor_user_id   BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    operation       TEXT        NOT NULL,
    idempotency_key UUID        NOT NULL,
    request_hash    BYTEA       NOT NULL,
    result          JSONB,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_management_requests PRIMARY KEY (id),
    CONSTRAINT uq_management_requests_key UNIQUE (actor_user_id, operation, idempotency_key),
    CONSTRAINT ck_management_requests_hash CHECK (octet_length(request_hash) = 32)
);

CREATE TRIGGER trg_subscriptions_set_updated_at
    BEFORE UPDATE ON billing.subscriptions
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE billing.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.subscriptions FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_subscriptions_tenant ON billing.subscriptions
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_subscriptions_platform ON billing.subscriptions
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE billing.subscription_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.subscription_periods FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_subscription_periods_tenant ON billing.subscription_periods
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_subscription_periods_platform ON billing.subscription_periods
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

ALTER TABLE billing.subscription_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing.subscription_events FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_subscription_events_tenant ON billing.subscription_events
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
CREATE POLICY rls_subscription_events_platform ON billing.subscription_events
    FOR ALL TO platform_executor USING (true) WITH CHECK (true);

GRANT SELECT, INSERT, UPDATE ON billing.subscriptions TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON billing.subscription_periods TO platform_executor;
GRANT SELECT, INSERT ON billing.subscription_events TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON billing.management_requests TO platform_executor;
GRANT SELECT ON billing.subscriptions, billing.subscription_periods, billing.subscription_events TO tenant_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA billing TO platform_executor, tenant_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA billing FROM PUBLIC;

ALTER TABLE billing.subscriptions OWNER TO db_owner;
ALTER TABLE billing.subscription_periods OWNER TO db_owner;
ALTER TABLE billing.subscription_events OWNER TO db_owner;
ALTER TABLE billing.management_requests OWNER TO db_owner;
