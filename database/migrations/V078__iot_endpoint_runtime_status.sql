-- V078：协议端点连通状态（IP+端口检测结果）。
-- 由租户本地 Agent 定期探测端点 TCP 连通性并上报；云端仅保存状态，不直接访问租户网络。

ALTER TABLE iot.device_endpoints
    ADD COLUMN runtime_status TEXT NOT NULL DEFAULT 'unknown',
    ADD COLUMN last_status_at TIMESTAMPTZ,
    ADD COLUMN last_status_error TEXT,
    ADD COLUMN last_status_latency_ms INTEGER;

ALTER TABLE iot.device_endpoints
    ADD CONSTRAINT ck_iot_device_endpoints_runtime_status
        CHECK (runtime_status IN ('unknown', 'online', 'offline')),
    ADD CONSTRAINT ck_iot_device_endpoints_status_latency
        CHECK (last_status_latency_ms IS NULL OR last_status_latency_ms >= 0);
