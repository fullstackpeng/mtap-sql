# 002 数据库迁移

- 日期：2026-12-10
- 实现批次：数据库迁移（五步实施顺序的第 2 批）
- 关联设计文档：[01 数据库基础](../01-database-foundation-final.md)、[02 统一认证](../02-auth-design-final.md)、[03 平台 RBAC](../03-platform-rbac-design-final.md)、[04 租户与组织](../04-tenant-organization-design-final.md)、[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)

## 实现范围

在唯一数据库 `mtap-sql` 上建立最小可运行纵切所需的数据库层：

- Bootstrap：9 个数据库角色（超管不参与运行时）。
- Versioned 迁移 V001–V007：11 个 Schema、公共函数、认证核心表、平台 RBAC 表及内置种子、租户核心表及 RLS、权限结构，以及 V007 补充安全事件 `user_agent` 列。
- Repeatable 函数：`common` 之外的内部读取/校验函数与 `api_auth`、`api_platform`、`api_tenant` 的首轮 API 函数。
- 本地开发迁移执行器与开发种子脚本（独立于生产迁移）。
- 函数签名清单与 RLS 验证 SQL。

不包含：产品/订阅/计费、系统公共能力、审计六表、Outbox、完整 MFA/邀请/刷新rotation之外的能力。

## 设计依据与契约冲突

- 采用文档 01 的“11 Schema、9 角色、Versioned + Repeatable”框架；表/约束/RLS/权限走 Versioned，业务与 API 函数走 Repeatable。
- 文档 01 规定“版本迁移依赖的新函数须提前创建”；因此 `common.tf_set_updated_at`、`common.current_tenant_id` 放入 V002，早于依赖它们的表触发器与 RLS 策略。
- 文档 01 规定“函数创建与 GRANT 在同一事务”；API 函数的 `REVOKE PUBLIC EXECUTE / GRANT EXECUTE` 与函数定义放在同一个 Repeatable 文件中。V006 只负责 Schema USAGE、表级 GRANT 与非函数对象权限。
- 文档未给出 `api_*` 函数的完整签名。本批为最小闭环确定首轮签名，并记录在 `database/README.md`；后续不兼容变更按 Versioned 处理。
- Flyway CLI 本机未安装。本批提供 Flyway 兼容命名与 `flyway.toml`，另提供 `database/scripts/migrate.mjs` 供本地全新安装；生产仍按 Flyway 执行。

## 落地内容

- `database/bootstrap/roles.sql`
- `database/migrations/V001__schemas.sql` ～ `V006__grants.sql`
- `database/repeatable/R__010_auth_functions.sql`、`R__020_platform_functions.sql`、`R__030_tenant_functions.sql`
- `database/scripts/migrate.mjs`、`database/scripts/seed-dev.mjs`
- `database/tests/001_rls_checks.sql`
- `database/README.md`、`database/flyway.toml`

关键实施决策：

- ID 统一 `BIGINT GENERATED ALWAYS AS IDENTITY`，JSON 中 BIGINT 显式转 TEXT。
- 租户表 `ENABLE + FORCE ROW LEVEL SECURITY`，默认拒绝；`common.current_tenant_id()` 为 STABLE，解析 `app.tenant_id` 事务局部 GUC，非法值返回 NULL。
- 租户成员引导函数由 `db_owner` 拥有，配合 `db_owner` 的显式 SELECT 策略解决 FORCE RLS 下的自举问题；该函数不授予任何 API 登录角色。
- 所有 `SECURITY DEFINER` 函数固定 `search_path = pg_catalog, pg_temp`，业务对象全限定，撤销 PUBLIC EXECUTE。
- 运行时角色只有对应 API Schema 的 USAGE 与单函数 EXECUTE，不直接读写业务表。

## 验证

已在 005「运行验证」批次实际执行，结果见 [005 运行验证](005-run-verification.md)：

- `mtap-sql` 全新安装：bootstrap → V001…V007 → R__010/020/030，全部通过。
- 重复执行迁移全部 SKIP，幂等性通过。
- 真实 `tenant_executor`：无上下文可见租户 0；设置 `app.tenant_id=1` 后可见租户 1、跨租户部门 0。
- `tenant_api` 直读 `tenant.tenants` 被拒绝；非法 GUC 返回 NULL。
- 未验证：Flyway CLI 原生 validate/migrate 与历史版本升级。

## 后续

- 003：后端按本批函数签名实现路由与仓库层。
- 005：在 `mtap-sql` 上实际执行迁移与验证。
