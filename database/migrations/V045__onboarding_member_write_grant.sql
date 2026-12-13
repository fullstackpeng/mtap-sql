-- V045：开户接受初始邀请需要平台执行角色写入租户成员。
GRANT INSERT, UPDATE ON tenant.members TO platform_executor;
