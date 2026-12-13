-- V036：租户端订阅列表增加服务端分页。
-- 旧的三参数签名由新五参数签名替代，避免重载歧义。

DROP FUNCTION IF EXISTS api_tenant.list_subscriptions(BYTEA, UUID, BIGINT);
