-- V029：配额消费/释放需要锁定订阅行；SELECT ... FOR SHARE 需要 UPDATE 权限。
-- 仅授予 tenant_executor，API 登录角色仍不能直接访问 billing 表。

GRANT UPDATE ON billing.subscriptions TO tenant_executor;
