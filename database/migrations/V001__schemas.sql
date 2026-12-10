-- V001：规划中的 11 个 Schema。业务对象按模块划分，不按租户划分。
-- api_* Schema 只放对外函数，不放业务表。

CREATE SCHEMA auth AUTHORIZATION db_owner;
CREATE SCHEMA platform AUTHORIZATION db_owner;
CREATE SCHEMA tenant AUTHORIZATION db_owner;
CREATE SCHEMA product AUTHORIZATION db_owner;
CREATE SCHEMA billing AUTHORIZATION db_owner;
CREATE SCHEMA system AUTHORIZATION db_owner;
CREATE SCHEMA audit AUTHORIZATION db_owner;
CREATE SCHEMA common AUTHORIZATION db_owner;
CREATE SCHEMA api_auth AUTHORIZATION db_owner;
CREATE SCHEMA api_platform AUTHORIZATION db_owner;
CREATE SCHEMA api_tenant AUTHORIZATION db_owner;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
