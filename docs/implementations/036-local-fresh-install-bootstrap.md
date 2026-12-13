# 036 本地全新安装与启动修复

- 日期：2026-12-13
- 实现批次：本地开发环境初始化（依赖、数据库、种子、服务启动）
- 关联设计文档：[01 数据库基础](../01-database-foundation-final.md)、[AGENTS.md](../../AGENTS.md)

## 实现范围

本批处理刚克隆仓库后的本地运行闭环：

- 使用 Node.js 24 安装 workspace 依赖。
- 在本地 PostgreSQL 18 上创建唯一数据库 `mtap-sql`，执行 bootstrap、Versioned、Repeatable 迁移，再执行开发种子。
- 修复全新安装时两处 Versioned 迁移依赖顺序错误，使空数据库可以一次迁移成功。
- 为 `pg.Pool` 补充空闲连接错误监听，避免数据库重启或连接被终止时进程直接退出。
- 启动后端（3000）、平台端（5173）、租户端（5174）并做 HTTP 验证。

不包含：Flyway CLI 原生执行、历史环境在线升级、页面交互手工验收、生产部署配置。

## 设计依据与契约冲突

- 按 `AGENTS.md`：唯一数据库为 `mtap-sql`；表/约束/RLS/种子走 Versioned，函数走 Repeatable；已发布版本脚本保持原样。
- 全新安装发现两处历史遗留的顺序问题：
  1. `V017` 在表级 DDL 中 `GRANT EXECUTE ON FUNCTION api_platform.require_member_permission`，但该函数只在 Repeatable `R__047` 中创建。Repeatable 晚于全部 Versioned 执行，空库迁移到 V017 必然失败。
  2. `V019` 的内置菜单「安全事件」引用 `platform:audit:security`，该权限在 `V020` 才创建；空库迁移时外键子查询得到 NULL，触发 `ck_menus_page`。
- 为遵守“不修改已发布版本脚本”，本批新增两个补丁版本，把依赖提前到使用点之前：
  - `V016.1`：提前创建同一签名的 `api_platform.require_member_permission` 并授权；随后 `R__047` 仍会 `CREATE OR REPLACE` 覆盖为最终实现。
  - `V018.1`：提前注册 `platform:audit:security` 权限及角色关联；`V020` 继续通过 `ON CONFLICT` 幂等写入。
- 影响说明：全新安装可直接按版本顺序执行。若已有环境已应用 V017/V019 并使用 Flyway，首次纳入这两个补丁版本需要允许 out-of-order（`-outOfOrder=true`）；本仓库当前无生产迁移历史，本地开发执行器按文件名顺序执行，不受影响。

## 落地内容

- 数据库迁移（新增）：
  - `database/migrations/V016.1__platform_member_permission_bootstrap.sql`
  - `database/migrations/V018.1__platform_audit_security_permission.sql`
- 后端（修改）：
  - `server/src/plugins/db.js`：为三个连接池注册 `error` 事件监听，记录 `db.pool_error` 警告，防止 idle client 被数据库终止时触发未捕获异常导致进程退出。
- 本地环境（未纳入版本控制）：
  - 由 `.env.example` 生成根目录 `.env`。
  - `npm install` 安装 workspace 依赖。
  - 通过 nvm 安装并使用 Node.js `v24.13.1`（仓库要求 `>=22`；系统默认曾是 v20.20.0）。
- 未改动既有 V001–V021、R__010–R__052 脚本内容。

## 验证

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| 依赖安装 | `npm install` | 通过，164 包，0 漏洞 |
| 空库创建 | `CREATE DATABASE "mtap-sql"` | 通过 |
| 全新迁移 | `npm run db:migrate` | 通过；bootstrap、V001–V021（含 V016.1/V018.1）、R__010–R__052 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；40 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；`devadmin` / `dev-tenant` |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；6/6，无跳过 |
| 前端生产构建 | `npm run build` | 通过；两端均成功，平台端有 >500 kB chunk 既有告警 |
| 后端存活/就绪 | `GET /health/live`、`GET /health/ready` | 200 / 200 |
| 平台端与租户端 | `GET http://127.0.0.1:5173/`、`http://127.0.0.1:5174/` | 200 / 200 |
| 同源代理登录 | 经 5173 调用 `/api/auth/login` | 返回 `OK` 与 access token |
| 登录态接口 | 经 5173 调用 `/api/platform/me` | 返回成员与 11 个菜单 |

验证顺序说明：首次迁移暴露上述两处顺序错误后新增补丁版本；随后删除并重建 `mtap-sql`，使用空库完整重跑迁移、种子、测试与构建，确认修复可复现。

## 后续

- 未安装 Flyway CLI，未执行 Flyway 原生 `validate/migrate` 与历史版本升级验证。
- 若后续存在已部署数据库，需单独评估 V016.1/V018.1 的 out-of-order 纳入方式，或改为新的顺序修复版本。
- 页面交互与业务功能仍需使用者手动验收。
