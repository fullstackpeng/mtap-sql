-- V016：create_tenant 增加初始所有者参数（不兼容签名变更，旧签名由 R__041 重建）。
-- 这样开户事务可在同一函数内完成 guard、根部门与初始邀请初始化。

DROP FUNCTION IF EXISTS api_platform.create_tenant(BYTEA, UUID, TEXT, TEXT, TEXT, TEXT, TEXT);
