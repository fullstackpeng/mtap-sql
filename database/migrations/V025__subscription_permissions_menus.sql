-- V025：订阅权限种子与订阅菜单启用（文档 05 第 5.6 节）。
-- 权益覆盖/配额权限与「权益调整」菜单留待第三批。

INSERT INTO platform.permissions
    (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:subscription:list', '查看租户订阅', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:create', '开通订阅', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:renew', '续期订阅', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:change', '变更订阅套餐', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:suspend', '暂停订阅', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:resume', '恢复订阅', 'subscription', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:close', '关闭订阅', 'subscription', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND p.code IN (
      'platform:subscription:list', 'platform:subscription:create',
      'platform:subscription:renew', 'platform:subscription:change',
      'platform:subscription:suspend', 'platform:subscription:resume',
      'platform:subscription:close'
  )
ON CONFLICT DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'operations_admin'
  AND p.code IN (
      'platform:subscription:list', 'platform:subscription:create',
      'platform:subscription:renew', 'platform:subscription:change',
      'platform:subscription:suspend', 'platform:subscription:resume'
  )
ON CONFLICT DO NOTHING;

UPDATE platform.menus AS m
SET permission_id = p.id,
    is_enabled = true,
    updated_at = clock_timestamp()
FROM platform.permissions AS p
WHERE m.code = 'platform.subscriptions'
  AND p.code = 'platform:subscription:list';

UPDATE platform.menus
SET is_enabled = false,
    updated_at = clock_timestamp()
WHERE code = 'platform.entitlements';
