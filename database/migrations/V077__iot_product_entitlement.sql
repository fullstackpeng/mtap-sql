-- V077：将 IoT 注册为独立产品并绑定租户功能权益。
-- IoT 产品包含 iot_management 功能开关；tenant:iot:* 权限绑定该功能。
-- 租户必须存在有效 IoT 订阅且套餐/覆盖启用该功能，才能看到 IoT 菜单和调用 IoT 业务接口。

INSERT INTO product.products (code, name, description, status)
VALUES (
    'iot',
    'IoT 设备管理',
    '租户本地 Node-RED 边缘设备管理产品：网关、设备、协议端点、数据点与最新值监控',
    'active'
)
ON CONFLICT (code) DO NOTHING;

INSERT INTO product.features (product_id, code, name, description, status)
SELECT
    p.id,
    'iot_management',
    'IoT 边缘设备管理',
    '启用租户端 IoT 网关、设备、协议端点、数据点和最新值功能',
    'active'
FROM product.products AS p
WHERE p.code = 'iot'
ON CONFLICT (product_id, code) DO NOTHING;

UPDATE tenant.permissions AS tp
SET feature_id = f.id,
    updated_at = clock_timestamp()
FROM product.features AS f
JOIN product.products AS p ON p.id = f.product_id AND p.code = 'iot'
WHERE f.code = 'iot_management'
  AND tp.code IN ('tenant:iot:view', 'tenant:iot:manage')
  AND tp.feature_id IS DISTINCT FROM f.id;
