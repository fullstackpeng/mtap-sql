-- V048：开户只使用专用 onboarding 配额函数，撤销普通 consume_quota 的平台执行权限。
DO $revoke$
BEGIN
    IF to_regprocedure('billing.consume_quota(bigint,text,text,uuid,bigint,bytea)') IS NOT NULL THEN
        EXECUTE 'REVOKE EXECUTE ON FUNCTION billing.consume_quota(bigint,text,text,uuid,bigint,bytea) FROM platform_executor';
    END IF;
END
$revoke$;
