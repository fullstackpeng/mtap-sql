-- V006：权限结构。运行时角色只拿必要对象权限；函数级 GRANT 与函数定义同处 Repeatable 文件。

GRANT USAGE ON SCHEMA auth, platform, tenant, audit, common
    TO auth_executor, platform_executor, tenant_executor;
GRANT USAGE ON SCHEMA product, billing, system
    TO platform_executor, tenant_executor;

GRANT USAGE ON SCHEMA api_auth TO auth_api;
GRANT USAGE ON SCHEMA api_platform TO platform_api;
GRANT USAGE ON SCHEMA api_tenant TO tenant_api;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA auth TO auth_executor;
GRANT SELECT ON ALL TABLES IN SCHEMA auth TO platform_executor, tenant_executor;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA platform TO platform_executor;
GRANT SELECT ON platform.permissions, platform.roles, platform.role_permissions TO auth_executor;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA tenant TO tenant_executor;
GRANT SELECT ON tenant.tenants, tenant.members, tenant.departments TO platform_executor;

GRANT SELECT, INSERT ON audit.security_events
    TO auth_executor, platform_executor, tenant_executor;

GRANT USAGE ON ALL SEQUENCES IN SCHEMA auth TO auth_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA platform TO platform_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA tenant TO tenant_executor;

REVOKE ALL ON ALL TABLES IN SCHEMA auth, platform, tenant, audit, system, product, billing FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA auth, platform, tenant, common, audit FROM PUBLIC;
