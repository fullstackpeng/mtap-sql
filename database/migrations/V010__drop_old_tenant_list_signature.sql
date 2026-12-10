-- V010：删除旧的 6 参数租户列表函数签名。
-- 不兼容签名变更走 Versioned；新签名由 R__040 重建。

DROP FUNCTION IF EXISTS api_platform.list_tenants(BYTEA, UUID, INTEGER, BIGINT, TEXT, TEXT);
