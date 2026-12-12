# 033 审计日志与安全事件

- 日期：2026-12-12
- 实现批次：审计查看闭环（独立批次）
- 关联实现记录：[032 菜单目录树状展示](032-menu-directory-tree-view.md)

## 实现范围

按用户选择实现"审计日志 + 安全事件":

- 数据库 V020:建 `audit.platform_operations`(只追加、固定事件编码约束、索引),新增 `platform:audit:security`、`platform:audit:cross_tenant` 权限并授权 owner/auditor。
- 数据库 R__052:`api_platform.list_audit_events` 用固定 UNION ALL 投影三张来源表(`platform_operations`、`security_events`、`platform.rbac_events`),`list_security_events` 只读安全事件;均按权限校验、7 天默认窗口、31 天上限、keyset 分页、limit≤200。
- 后端:`GET /api/platform/audit/events`、`GET /api/platform/audit/security`。
- 前端:审计日志页(时间范围/事件类型/结果筛选、详情抽屉)、安全事件页(同类筛选与详情),V019 菜单种子启用两项,V020 给 auditor 补 audit:list。

## 设计依据与契约冲突

- 文档 08 第 8.3/8.4/8.7 节:统一查询固定投影、不重复写入、keyset 分页、时间窗口限制、安全事件仅平台权限;本批遵循。
- 文档 08 第 8.6 节:复用既有 `platform:audit:list` 语义,不创建同义重复项;新增 security/cross_tenant 独立权限。
- 文档 08 第 8.11 节:详情 JSON 以纯文本渲染;本批用 `<pre>` 而非 `v-html`,符合契约。
- 审计员只读:页面无写操作,按钮按权限展示;服务端函数再次校验权限。
- 跨租户审计、导出、保全、归档、系统参数未实现,权限 `platform:audit:cross_tenant` 已注册但没有页面/接口,记为未验证项。
- 无跨阶段冲突。

## 落地内容

- `database/migrations/V020__audit_platform_operations.sql`（新增）
- `database/migrations/V019__platform_menus.sql`（启用审计日志/安全事件菜单）
- `database/repeatable/R__052_audit_query.sql`（新增）
- `server/src/app.js`、`server/src/modules/audit/{repository,routes}.js`（新增）
- `web-platform/src/api/audit.js`（新增）
- `web-platform/src/views/{AuditLog,SecurityEvents}.vue`（新增）
- `web-platform/src/router/index.js`

数据库迁移版本：V020 + V019 更新 + R__052，本地库已应用。

## 验证

- `npm run build`:通过，1740 modules，6.24s。
- `npm test`（server）:6 pass / 0 fail。
- 真实 HTTP:`/api/platform/audit/events` 与 `/api/platform/audit/security` 均 200,分别返回 5 条、总数 366/360。修复了 PL/pgSQL 中 CTE 跨语句不可见的问题(合并为单条带窗口函数 SQL)。
- 无头浏览器 mock（不登录、不创建会话，仅清理专属 user-data-dir 进程）:两页标题正确、各 1 行数据;侧栏"审计与系统"下出现"审计日志/安全事件"。

## 未验证 / 后续

- 未安装 Flyway CLI,V020/R__052 已用 psql 应用到本地库,未做全新安装/历史升级验证。
- 业务操作尚未写入 `audit.platform_operations`(现有事件仍在 security_events 与 rbac_events),统一查询能显示,但平台操作事件目录接入是后续工作。
- 跨租户审计、导出任务、保全管理、系统参数、归档/分区维护未实现。
- 租户端审计未改动。
