-- V007：认证安全事件补充 user_agent 列，供 finish_login / refresh_session 结构化写入。
-- 不修改已发布的 V003，迁移序列继续向前。

ALTER TABLE audit.security_events ADD COLUMN user_agent TEXT;
