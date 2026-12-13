-- V044：开户函数增加已发布 core 套餐版本参数。
-- 旧签名由新签名替代，避免 PostgreSQL 函数重载歧义。

DROP FUNCTION IF EXISTS api_platform.create_tenant(BYTEA, UUID, TEXT, TEXT, BIGINT, BYTEA, TEXT, TEXT, TEXT);
