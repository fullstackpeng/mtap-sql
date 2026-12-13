-- V031：配额不足时删除本次幂等预留，允许调用方修正后使用同一操作键重试。
GRANT DELETE ON billing.quota_operations TO tenant_executor;
