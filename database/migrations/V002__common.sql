-- V002：被后续版本迁移依赖的公共函数必须提前创建。

CREATE FUNCTION common.tf_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
    NEW.updated_at := clock_timestamp();
    RETURN NEW;
END
$function$;
ALTER FUNCTION common.tf_set_updated_at() OWNER TO db_owner;
REVOKE ALL ON FUNCTION common.tf_set_updated_at() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION common.tf_set_updated_at()
    TO db_owner, auth_executor, platform_executor, tenant_executor;

-- 事务局部租户上下文。调用方不能把它当作身份凭证。
-- 空值、非数字、非正数、越界一律返回 NULL，RLS 默认拒绝。
CREATE FUNCTION common.current_tenant_id()
RETURNS BIGINT
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_raw   TEXT;
    v_value BIGINT;
BEGIN
    v_raw := current_setting('app.tenant_id', true);
    IF v_raw IS NULL OR btrim(v_raw) = '' THEN
        RETURN NULL;
    END IF;
    IF btrim(v_raw) !~ '^[0-9]+$' THEN
        RETURN NULL;
    END IF;
    v_value := btrim(v_raw)::BIGINT;
    IF v_value <= 0 THEN
        RETURN NULL;
    END IF;
    RETURN v_value;
EXCEPTION
    WHEN OTHERS THEN
        RETURN NULL;
END
$function$;
ALTER FUNCTION common.current_tenant_id() OWNER TO db_owner;
REVOKE ALL ON FUNCTION common.current_tenant_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION common.current_tenant_id()
    TO db_owner, platform_executor, tenant_executor;
