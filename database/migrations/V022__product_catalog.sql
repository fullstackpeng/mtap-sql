-- V022：产品目录、功能、配额、套餐与不可变套餐版本（文档 05 第 5.2 节）。
-- 产品目录为全局对象，不使用 tenant_id；编码发布后不可修改或复用。
-- 已发布套餐版本不可变：价格、周期和权益行只能通过草稿编辑，发布后仅允许退休。

CREATE TABLE product.products (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    status      TEXT        NOT NULL DEFAULT 'draft',
    version     INTEGER     NOT NULL DEFAULT 1,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_products PRIMARY KEY (id),
    CONSTRAINT uq_products_code UNIQUE (code),
    CONSTRAINT ck_products_code CHECK (code ~ '^[a-z][a-z0-9_]{0,63}$'),
    CONSTRAINT ck_products_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_products_status CHECK (status IN ('draft', 'active', 'retired')),
    CONSTRAINT ck_products_version CHECK (version > 0)
);
CREATE INDEX idx_products_status_id ON product.products (status, id);

CREATE TABLE product.features (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    product_id  BIGINT      NOT NULL REFERENCES product.products (id) ON DELETE RESTRICT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    status      TEXT        NOT NULL DEFAULT 'active',
    version     INTEGER     NOT NULL DEFAULT 1,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_features PRIMARY KEY (id),
    CONSTRAINT uq_features_product_code UNIQUE (product_id, code),
    CONSTRAINT uq_features_product_id UNIQUE (product_id, id),
    CONSTRAINT ck_features_code CHECK (code ~ '^[a-z][a-z0-9_]{0,63}$'),
    CONSTRAINT ck_features_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_features_status CHECK (status IN ('active', 'retired')),
    CONSTRAINT ck_features_version CHECK (version > 0)
);
CREATE INDEX idx_features_product_status ON product.features (product_id, status, id);

CREATE TABLE product.quotas (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    product_id  BIGINT      NOT NULL REFERENCES product.products (id) ON DELETE RESTRICT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    unit        TEXT        NOT NULL,
    meter_type  TEXT        NOT NULL,
    description TEXT,
    status      TEXT        NOT NULL DEFAULT 'active',
    version     INTEGER     NOT NULL DEFAULT 1,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_quotas PRIMARY KEY (id),
    CONSTRAINT uq_quotas_product_code UNIQUE (product_id, code),
    CONSTRAINT uq_quotas_product_id UNIQUE (product_id, id),
    CONSTRAINT ck_quotas_code CHECK (code ~ '^[a-z][a-z0-9_]{0,63}$'),
    CONSTRAINT ck_quotas_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_quotas_unit CHECK (unit IN ('count', 'bytes', 'requests')),
    CONSTRAINT ck_quotas_meter_type CHECK (meter_type IN ('gauge', 'monthly_counter')),
    CONSTRAINT ck_quotas_status CHECK (status IN ('active', 'retired')),
    CONSTRAINT ck_quotas_version CHECK (version > 0)
);
CREATE INDEX idx_quotas_product_status ON product.quotas (product_id, status, id);

CREATE TABLE product.plans (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    product_id  BIGINT      NOT NULL REFERENCES product.products (id) ON DELETE RESTRICT,
    code        TEXT        NOT NULL,
    name        TEXT        NOT NULL,
    description TEXT,
    status      TEXT        NOT NULL DEFAULT 'draft',
    version     INTEGER     NOT NULL DEFAULT 1,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    updated_by  BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_plans PRIMARY KEY (id),
    CONSTRAINT uq_plans_product_code UNIQUE (product_id, code),
    CONSTRAINT uq_plans_product_id UNIQUE (product_id, id),
    CONSTRAINT ck_plans_code CHECK (code ~ '^[a-z][a-z0-9_]{0,63}$'),
    CONSTRAINT ck_plans_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_plans_status CHECK (status IN ('draft', 'active', 'retired')),
    CONSTRAINT ck_plans_version CHECK (version > 0)
);
CREATE INDEX idx_plans_product_status ON product.plans (product_id, status, id);

CREATE TABLE product.plan_versions (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    product_id    BIGINT      NOT NULL,
    plan_id       BIGINT      NOT NULL,
    version_no    INTEGER     NOT NULL,
    status        TEXT        NOT NULL DEFAULT 'draft',
    currency      TEXT        NOT NULL DEFAULT 'CNY',
    price_amount  NUMERIC(18, 4) NOT NULL,
    duration_days INTEGER     NOT NULL,
    trial_days    INTEGER     NOT NULL DEFAULT 0,
    published_at  TIMESTAMPTZ,
    version       INTEGER     NOT NULL DEFAULT 1,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    created_by    BIGINT REFERENCES auth.users (id) ON DELETE RESTRICT,
    CONSTRAINT pk_plan_versions PRIMARY KEY (id),
    CONSTRAINT uq_plan_versions_plan_no UNIQUE (plan_id, version_no),
    CONSTRAINT uq_plan_versions_product_id UNIQUE (product_id, id),
    CONSTRAINT fk_plan_versions_plan FOREIGN KEY (product_id, plan_id)
        REFERENCES product.plans (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_plan_versions_no CHECK (version_no > 0),
    CONSTRAINT ck_plan_versions_status CHECK (status IN ('draft', 'published', 'retired')),
    CONSTRAINT ck_plan_versions_currency CHECK (currency ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_plan_versions_price CHECK (price_amount >= 0),
    CONSTRAINT ck_plan_versions_duration CHECK (duration_days BETWEEN 1 AND 3660),
    CONSTRAINT ck_plan_versions_trial CHECK (trial_days BETWEEN 0 AND 90),
    CONSTRAINT ck_plan_versions_version CHECK (version > 0),
    CONSTRAINT ck_plan_versions_published CHECK (
        (status = 'draft' AND published_at IS NULL)
        OR (status IN ('published', 'retired') AND published_at IS NOT NULL)
    )
);
CREATE INDEX idx_plan_versions_product_status ON product.plan_versions (product_id, status, id);
CREATE INDEX idx_plan_versions_plan_no ON product.plan_versions (plan_id, version_no DESC);

CREATE TABLE product.plan_features (
    product_id      BIGINT  NOT NULL,
    plan_version_id BIGINT  NOT NULL,
    feature_id      BIGINT  NOT NULL,
    is_enabled      BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_plan_features PRIMARY KEY (plan_version_id, feature_id),
    CONSTRAINT fk_plan_features_version FOREIGN KEY (product_id, plan_version_id)
        REFERENCES product.plan_versions (product_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_plan_features_feature FOREIGN KEY (product_id, feature_id)
        REFERENCES product.features (product_id, id) ON DELETE RESTRICT
);
CREATE INDEX idx_plan_features_feature ON product.plan_features (feature_id);

CREATE TABLE product.plan_quotas (
    product_id      BIGINT  NOT NULL,
    plan_version_id BIGINT  NOT NULL,
    quota_id        BIGINT  NOT NULL,
    limit_value     BIGINT,
    is_unlimited    BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_plan_quotas PRIMARY KEY (plan_version_id, quota_id),
    CONSTRAINT fk_plan_quotas_version FOREIGN KEY (product_id, plan_version_id)
        REFERENCES product.plan_versions (product_id, id) ON DELETE CASCADE,
    CONSTRAINT fk_plan_quotas_quota FOREIGN KEY (product_id, quota_id)
        REFERENCES product.quotas (product_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_plan_quotas_limit CHECK (
        (is_unlimited AND limit_value IS NULL)
        OR (NOT is_unlimited AND limit_value IS NOT NULL AND limit_value >= 0)
    )
);
CREATE INDEX idx_plan_quotas_quota ON product.plan_quotas (quota_id);

CREATE TRIGGER trg_products_set_updated_at
    BEFORE UPDATE ON product.products
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_features_set_updated_at
    BEFORE UPDATE ON product.features
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_quotas_set_updated_at
    BEFORE UPDATE ON product.quotas
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_plans_set_updated_at
    BEFORE UPDATE ON product.plans
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_plan_versions_set_updated_at
    BEFORE UPDATE ON product.plan_versions
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

-- 已发布版本不可变：价格、周期、版本号与产品/套餐归属不可修改；
-- 发布后仅允许 published → retired；retired 后禁止任何更新或删除。
CREATE FUNCTION product.tf_guard_plan_version()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'draft' THEN
            RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
        END IF;
        RETURN OLD;
    END IF;

    IF OLD.status = 'retired' THEN
        RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
    END IF;

    IF OLD.status = 'published' THEN
        IF NEW.status <> 'retired' THEN
            RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
        END IF;
        IF NEW.product_id <> OLD.product_id
           OR NEW.plan_id <> OLD.plan_id
           OR NEW.version_no <> OLD.version_no
           OR NEW.currency <> OLD.currency
           OR NEW.price_amount <> OLD.price_amount
           OR NEW.duration_days <> OLD.duration_days
           OR NEW.trial_days <> OLD.trial_days
           OR NEW.published_at <> OLD.published_at THEN
            RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
        END IF;
    END IF;

    IF OLD.status = 'draft' AND NEW.status = 'retired' AND NEW.published_at IS NULL THEN
        RAISE EXCEPTION 'PLAN_VERSION_INVALID_TRANSITION' USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END
$function$;
ALTER FUNCTION product.tf_guard_plan_version() OWNER TO db_owner;
REVOKE ALL ON FUNCTION product.tf_guard_plan_version() FROM PUBLIC;

CREATE TRIGGER trg_plan_versions_guard
    BEFORE UPDATE OR DELETE ON product.plan_versions
    FOR EACH ROW EXECUTE FUNCTION product.tf_guard_plan_version();

-- 权益行只允许在草稿版本上增删改；已发布/已退休版本由触发器拒绝。
CREATE FUNCTION product.tf_guard_plan_entitlement()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_version_id BIGINT;
    v_status     TEXT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_version_id := OLD.plan_version_id;
    ELSE
        v_version_id := NEW.plan_version_id;
        IF TG_OP = 'UPDATE' AND NEW.plan_version_id <> OLD.plan_version_id THEN
            RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
        END IF;
    END IF;

    SELECT v.status INTO v_status
    FROM product.plan_versions AS v
    WHERE v.id = v_version_id;

    IF v_status IS DISTINCT FROM 'draft' THEN
        RAISE EXCEPTION 'PLAN_VERSION_IMMUTABLE' USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END
$function$;
ALTER FUNCTION product.tf_guard_plan_entitlement() OWNER TO db_owner;
REVOKE ALL ON FUNCTION product.tf_guard_plan_entitlement() FROM PUBLIC;

CREATE TRIGGER trg_plan_features_guard
    BEFORE INSERT OR UPDATE OR DELETE ON product.plan_features
    FOR EACH ROW EXECUTE FUNCTION product.tf_guard_plan_entitlement();
CREATE TRIGGER trg_plan_quotas_guard
    BEFORE INSERT OR UPDATE OR DELETE ON product.plan_quotas
    FOR EACH ROW EXECUTE FUNCTION product.tf_guard_plan_entitlement();

GRANT SELECT, INSERT, UPDATE ON product.products, product.features, product.quotas, product.plans
    TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON product.plan_versions TO platform_executor;
GRANT SELECT, INSERT, UPDATE, DELETE ON product.plan_features, product.plan_quotas TO platform_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA product TO platform_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA product FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA product FROM PUBLIC;

ALTER TABLE product.products OWNER TO db_owner;
ALTER TABLE product.features OWNER TO db_owner;
ALTER TABLE product.quotas OWNER TO db_owner;
ALTER TABLE product.plans OWNER TO db_owner;
ALTER TABLE product.plan_versions OWNER TO db_owner;
ALTER TABLE product.plan_features OWNER TO db_owner;
ALTER TABLE product.plan_quotas OWNER TO db_owner;
