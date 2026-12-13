-- V023：产品目录与套餐版本权限种子，并启用产品与套餐菜单。
-- 仅注册已实现功能；订阅/权益权限留待订阅批次。
-- 产品读取复用 platform:product:list；订阅菜单保持停用。

INSERT INTO platform.permissions
    (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:product:list', '查看产品目录', 'product', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:product:create', '创建产品', 'product', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:product:update', '编辑产品与功能配额', 'product', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:product:retire', '退休产品', 'product', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:plan:create', '创建套餐', 'plan', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:plan:update', '编辑套餐与草稿版本', 'plan', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:plan:publish', '发布套餐版本', 'plan', 'high', true, clock_timestamp(), clock_timestamp()),
    ('platform:plan:retire', '退休套餐', 'plan', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND p.code IN (
      'platform:product:list', 'platform:product:create',
      'platform:product:update', 'platform:product:retire',
      'platform:plan:create', 'platform:plan:update',
      'platform:plan:publish', 'platform:plan:retire'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'operations_admin'
  AND p.code IN (
      'platform:product:list', 'platform:product:create',
      'platform:product:update', 'platform:plan:create',
      'platform:plan:update', 'platform:plan:publish'
  )
ON CONFLICT DO NOTHING;

-- 菜单此前使用 platform:menu:list 占位；改为真实目录读取权限。
UPDATE platform.menus AS m
SET permission_id = p.id,
    is_enabled = true,
    updated_at = clock_timestamp()
FROM platform.permissions AS p
WHERE m.code IN ('platform.products', 'platform.features', 'platform.plans')
  AND p.code = 'platform:product:list';

-- 订阅与权益页面仍未实现，明确保持停用。
UPDATE platform.menus
SET is_enabled = false,
    updated_at = clock_timestamp()
WHERE code IN ('platform.subscriptions', 'platform.entitlements');
