-- V037：成员列表启用数据范围。
-- tenant:member:list 从 none 改为 record；现有内置角色使用 all，保持当前行为。

UPDATE tenant.permissions
SET scope_kind = 'record',
    updated_at = clock_timestamp()
WHERE code = 'tenant:member:list';

UPDATE tenant.role_permissions AS rp
SET data_scope = 'all'
FROM tenant.roles AS r, tenant.permissions AS p
WHERE rp.tenant_id = r.tenant_id
  AND rp.role_id = r.id
  AND rp.permission_id = p.id
  AND p.code = 'tenant:member:list'
  AND r.code IN ('tenant_owner', 'tenant_admin', 'tenant_auditor');
