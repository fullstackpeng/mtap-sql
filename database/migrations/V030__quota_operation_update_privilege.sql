-- V030：配额操作幂等行在成功时需要回写 result_used，并支持 FOR UPDATE 重放。
GRANT UPDATE ON billing.quota_operations TO tenant_executor;
