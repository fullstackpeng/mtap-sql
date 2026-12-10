# 001 工程骨架

- 日期：2026-12-10
- 实现批次：工程骨架（五步实施顺序的第 1 批）
- 关联设计文档：[01 数据库基础](../01-database-foundation-final.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

本批只建立仓库级工程骨架，不实现任何业务表、API 或页面：

- 根 `package.json`：npm workspaces，统一脚本入口。
- `.gitignore`、`.env.example`：依赖/构建产物忽略与本地环境变量样例。
- 目录约定：`database/`、`server/`、`web-platform/`、`web-tenant/`、`packages/web-shared/`、`deploy/`。
- 数据库唯一目标：`mtap-sql`；所有连接串只指向该库。

不包含：数据库迁移、后端代码、前端页面、依赖安装与运行验证。

## 设计依据与契约冲突

- 采用文档 01 的 `saas-platform/` 顶层目录思路，但仓库名固定为 `mtap-sql`。
- 采用文档 09 的两端独立应用 + `packages/web-shared/` 结构；采用文档 10 的 `server/` 结构。
- 文档 09 提到两端 lint/单测/E2E，但 `AGENTS.md` 明确前端不引入自动化框架或 CI 测试任务；本批不引入前端测试框架，验收以生产构建为准。
- 本批不产生契约冲突。

## 落地内容

新增文件：

- `package.json`
- `.gitignore`
- `.env.example`

新增空目录（由后续批次填充）：`database/`、`server/`、`web-platform/`、`web-tenant/`、`packages/web-shared/`、`deploy/`。

## 验证

- `npm install`：通过，164 包，0 漏洞；仅有 esbuild 安装脚本未自动批准告警，未影响构建。
- 两端生产构建在 005 批次通过；依赖安装结果见 [005 运行验证](005-run-verification.md)。
- 本批未引入新的测试框架或 CI 任务。

## 后续

- 002：数据库迁移（角色、Schema、核心表、RLS、API 函数、迁移执行器）。
- 003：后端（Fastify、三连接池、认证与最小业务路由）。
- 004：两端 Web（登录、主框架、动态菜单白名单、同源代理）。
- 005：运行验证（安装依赖、迁移、种子、测试、构建、报告未验证项）。
