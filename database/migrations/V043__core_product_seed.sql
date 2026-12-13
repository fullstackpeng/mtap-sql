-- V043：注册核心产品与成员配额定义。
-- 不在迁移中虚构商业价格；核心套餐版本由平台运营通过套餐草稿发布流程配置。

INSERT INTO product.products (code, name, description, status)
VALUES ('core', '核心产品', '租户基础产品，开户必须选择已发布的 core 套餐版本', 'active')
ON CONFLICT (code) DO NOTHING;

INSERT INTO product.quotas (product_id, code, name, unit, meter_type, description)
SELECT p.id, 'members', '成员数', 'count', 'gauge', '租户活跃与暂停成员数量'
FROM product.products AS p
WHERE p.code = 'core'
ON CONFLICT (product_id, code) DO NOTHING;
