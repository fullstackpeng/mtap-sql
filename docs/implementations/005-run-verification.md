# 005 运行验证

- 日期：2026-12-10
- 实现批次：运行验证（五步实施顺序的第 5 批）
- 关联实现记录：[001 工程骨架](001-engineering-skeleton.md)、[002 数据库迁移](002-database-migrations.md)、[003 后端](003-backend.md)、[004 两端 Web](004-web-apps.md)

## 实现范围

对前四批产出执行实际检查，目标数据库仅为 `mtap-sql`：

- 依赖安装、数据库迁移全新安装与幂等性、开发种子。
- 后端 `node:test` + `app.inject` 契约测试。
- 两端生产构建。
- 真实运行时角色的 RLS / 默认拒绝验证。
- 数据库名称约束扫描。

不包含：浏览器页面交互手动验证、Flyway CLI 原生执行、生产环境部署验证。

## 设计依据与契约冲突

- 按 `AGENTS.md` 验证章节：数据库变更需验证全新安装与历史升级；后端用 node:test/inject；前端以生产构建通过为验收；页面交互由使用者手动验证。
- 本轮未安装 Flyway CLI，因此以 Flyway 兼容的本地执行器验证 `V/R` 语义；Flyway CLI 原生 `validate/migrate` 与历史版本升级列为未验证项。
- 修复过程中新增 `V007__security_event_user_agent.sql`，未改写已应用的 V003，符合“已发布版本脚本保持原样、新增版本延续序列”的规则。

## 落地内容

无新增生产代码；新增验证记录文档一份。验证过程中对前序批次的修正：

- 新增 `database/migrations/V007__security_event_user_agent.sql`。
- 后端 `server/package.json` 的测试脚本改为 Node 24 兼容的 glob 形式。
- 错误处理器改为保留 `AppError` 的 5xx 业务码（`DEPENDENCY_UNAVAILABLE` 不再被覆盖为 `INTERNAL_ERROR`）。
- Fastify 日志配置改用 `LogController`，消除弃用告警。
- 取消 `/api/auth/refresh` 的空 body Schema，避免无请求体时被 400 拒绝。

## 验证结果

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| 依赖安装 | `npm install` | 通过；164 包，0 漏洞；esbuild 安装脚本未自动批准告警，但构建正常 |
| 迁移全新安装 | `npm run db:migrate` | 通过；bootstrap、V001–V006、R__010/020/030 全部 APPLY |
| 迁移幂等性 | 再次 `npm run db:migrate` | 通过；全部 SKIP，无重复执行 |
| 新增版本 | V007 后再次迁移 | 通过；仅 V007 APPLY，其余 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；创建 devadmin 与 dev-tenant |
| 后端契约测试 | `npm test` | 通过；4/4，含登录→me→刷新→登出、错误密码 401、存活、就绪 503 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 迁移历史升级 | Flyway CLI | 未验证：本机未安装 Flyway CLI |
| 浏览器交互 | 手动 | 未验证：由使用者按页面反馈 |
| 页面体积基线 | 首屏 gzip ≤300 KiB | 未达标：两端约 369 KiB，需后续按需加载优化 |
| 数据库名约束 | 全仓 `mtap` 文本扫描 | 通过；仅出现 `mtap-sql`、包名 `mtap-sql-workspace` 与库内 Schema `mtap_meta`，无其他数据库名 |
| 服务启动 | `npm run dev:server` / `dev:platform` / `dev:tenant` | 通过；后端 3000、平台端 5173、租户端 5174 均返回 200 |
| 同源代理端到端 | 经 5173 的 `/api/auth/login` | 通过；返回 `OK` 与 access token |

RLS 验证（脚本 `database/tests/001_rls_checks.sql`）：

- `tenant_api` 直读 `tenant.tenants`：按预期报 `permission denied for schema tenant`。
- `tenant_executor` 无 `app.tenant_id`：可见租户数 0。
- 设置事务局部 `app.tenant_id=1` 后：可见租户数 1；`tenant_id=2` 的部门数 0。
- `common.current_tenant_id()` 对空值/非法值返回 NULL。

## 未验证项与后续

- Flyway CLI 原生 `validate/migrate`、历史版本升级、生产角色连接 hba 配置未验证。
- CSRF 双提交尚未实现；刷新/登出目前只做 Origin 校验，已在 003 记录中声明。
- MFA、邀请、订阅、系统公共能力、审计查询与导出未实现，需按阶段另起实现记录。
- 前端首屏包体积超过文档 09 的 300 KiB 目标，属于优化项，不影响本轮构建验收。
- 页面交互需使用者手动验证并反馈问题后再开新的实现记录处理。
