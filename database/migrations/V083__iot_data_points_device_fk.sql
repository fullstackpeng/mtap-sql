-- V083：补齐数据点与设备的联合外键，确保删除设备时计算点位一并级联清理。
-- 同时清理此前测试残留的孤立计算点位。

DELETE FROM iot.data_points AS dp
WHERE NOT EXISTS (
    SELECT 1 FROM iot.devices AS d
    WHERE d.tenant_id = dp.tenant_id AND d.id = dp.device_id
);

ALTER TABLE iot.data_points
    ADD CONSTRAINT fk_iot_data_points_device
    FOREIGN KEY (tenant_id, device_id)
    REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE;
