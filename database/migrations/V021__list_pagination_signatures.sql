-- V021：为列表函数增加分页参数（不兼容签名变更）。新签名由对应 Repeatable 文件重建。
-- 不涉及数据迁移，仅删除旧签名。

DROP FUNCTION IF EXISTS api_platform.list_roles(BYTEA, UUID);
DROP FUNCTION IF EXISTS api_platform.list_permissions(BYTEA, UUID);
DROP FUNCTION IF EXISTS api_platform.list_menus(BYTEA, UUID);
DROP FUNCTION IF EXISTS api_platform.list_invitations(BYTEA, UUID);
DROP FUNCTION IF EXISTS api_platform.list_dictionaries(BYTEA, UUID, BOOLEAN);
