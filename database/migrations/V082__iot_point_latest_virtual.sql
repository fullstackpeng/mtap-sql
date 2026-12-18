-- V082：最新值表允许计算点位（无协议端点）。

ALTER TABLE iot.point_latest ALTER COLUMN endpoint_id DROP NOT NULL;
