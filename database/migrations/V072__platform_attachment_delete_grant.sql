-- V072：补齐公告附件绑定所需的删除权限。
-- 平台管理员在草稿阶段替换附件时需要先删除旧绑定。

GRANT DELETE ON system.platform_announcement_files TO platform_executor;
