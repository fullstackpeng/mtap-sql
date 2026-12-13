-- V063：Outbox Worker 独立数据库角色与函数权限。

GRANT USAGE ON SCHEMA system TO worker_api;
-- Outbox 与邮件内部函数由后续 Repeatable 创建并授予 worker_api。
