-- V061：Outbox 运维权限与平台菜单。

INSERT INTO platform.permissions
    (code, name, description, module, risk_level, is_delegable, created_at, updated_at)
VALUES
    ('platform:outbox:list', '查看 Outbox 队列', '查看异步事件队列与尝试记录', 'outbox', 'normal', true, clock_timestamp(), clock_timestamp()),
    ('platform:outbox:replay', '重放 Outbox 事件', '人工重放死信事件', 'outbox', 'high', false, clock_timestamp(), clock_timestamp())
ON CONFLICT (code) DO NOTHING;

INSERT INTO platform.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM platform.roles AS r
CROSS JOIN platform.permissions AS p
WHERE r.code = 'platform_owner'
  AND r.is_enabled AND r.deleted_at IS NULL
  AND p.code IN ('platform:outbox:list', 'platform:outbox:replay')
ON CONFLICT DO NOTHING;

INSERT INTO platform.menus
    (parent_id, code, name, kind, route_name, route_path, component_key, icon,
     permission_id, sort_order, is_visible, is_enabled)
SELECT
    (SELECT m.id FROM platform.menus AS m WHERE m.code = 'audit'),
    'platform.outbox', 'Outbox 队列', 'page', 'outbox', '/outbox',
    'platform.outbox', 'rfid', p.id, 50, TRUE, TRUE
FROM platform.permissions AS p
WHERE p.code = 'platform:outbox:list'
  AND NOT EXISTS (SELECT 1 FROM platform.menus AS m WHERE m.code = 'platform.outbox');
