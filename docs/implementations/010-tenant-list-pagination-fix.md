# 010 租户列表页标题、首屏加载与分页修正

- 日期：2026-12-10
- 实现批次：列表页修正（独立批次）
- 关联实现记录：[009 平台端租户列表页](009-tenant-list-page.md)

## 实现范围

修复用户反馈的三项问题：

1. tab 名称显示为 `platform.tenants`，应显示“租户列表”。
2. 首次进入页面无数据，必须点击“查询”才加载。
3. 没有页码、不能选择每页条数。

## 设计依据与契约冲突

- 文档 09 原本要求列表使用稳定游标、禁止 OFFSET、游标不伪装成任意页码。用户明确要求展示页码并选择每页条数，因此本批采用 offset/limit 分页并返回总数，保留 `next_cursor` 仅为兼容既有调用。
- 该冲突属于用户明确需求覆盖设计规范，记录在此：采用依据为用户对本批次页面样式的直接要求；服务端仍负责过滤、排序、总数与数据范围，不把数据范围交给前端。
- 数据库函数签名变更属于不兼容变更：旧 6 参数签名通过 Versioned `V010` 显式删除，新签名在 Repeatable `R__040` 中重建；不改写已发布的 V008/V009。
- 仍遵循 Options API、统一响应、错误映射与服务端授权约束。

## 落地内容

### 数据库

- `database/migrations/V010__drop_old_tenant_list_signature.sql`
- `database/repeatable/R__040_platform_tenant_functions.sql`（新签名追加 `p_offset`，返回 `total / limit / offset`）
- `database/README.md` 更新签名

### 后端

- `server/src/modules/platform/repository.js`
- `server/src/modules/platform/schemas.js`
- `server/src/modules/platform/routes.js`
- `server/tests/contract/platform.test.js`

### 前端

- `web-platform/src/router/viewMap.js`（新增标题映射）
- `web-platform/src/router/index.js`（动态路由使用业务标题）
- `web-platform/src/components/DataTablePage.vue`（改用 `el-pagination`）
- `web-platform/src/views/TenantList.vue`（挂载即加载、页码/每页条数、重置逻辑）

关键决策：

- 动态路由标题来自 `viewMap.js` 的 `viewMeta` 映射，不再直接显示组件 key。
- `DataTablePage.vue` 提供 `total / page / pageSize / pageSizes` 与对应事件，成为后续列表页统一样式的一部分。
- 每页条数选项固定为 10/20/50/100；服务端仍强制上限 100。

## 验证

- `npm run db:migrate`（V010 + R__040 新签名）：通过；旧 6 参数签名已删除，新签名已建立。
- `npm test`：5/5 通过，新增 `total / limit / offset` 断言。
- `npm run build -w web-platform`：通过。
- 经 5173 代理验证：`limit=10&offset=0` 返回 `total=1`、`limit=10`、`offset=0` 及租户数据。
- 未验证：浏览器实际效果，由使用者继续反馈。

## 后续

- 样式继续以 `DataTablePage.vue` 为统一外壳调整；如新增功能，另起 `011-*.md`。
