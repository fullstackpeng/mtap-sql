-- V028：权益覆盖与配额对账权限，启用「权益调整」菜单。
-- 两项均为高风险、不可委派，仅 platform_owner 默认拥有。

INSERT INTO platform.permissions
    (code, name, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:subscription:override', '调整订阅权益覆盖', 'subscription', 'high', false, clock_timestamp(), clock_timestamp()),
    ('platform:subscription:reconcile', '对账配额用量', 'subscription', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id, created_at)
SELECT r.id, p.id, clock_timestamp()
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND p.code IN ('platform:subscription:override', 'platform:subscription:reconcile')
ON CONFLICT DO NOTHING;

UPDATE platform.menus AS m
SET permission_id = p.id,
    is_enabled = true,
    updated_at = clock_timestamp()
FROM platform.permissions AS p
WHERE m.code = 'platform.entitlements'
  AND p.code = 'platform:subscription:override';
