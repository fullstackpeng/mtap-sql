# 009 平台端租户列表页（可复用列表样式首版）

- 日期：2026-12-10
- 实现批次：列表页首版（独立批次）
- 关联实现记录：[008 平台端与租户端内容差异化](008-role-specific-content.md)
- 关联设计文档：[03 平台 RBAC](../03-platform-rbac-design-final.md)、[04 租户与组织](../04-tenant-organization-design-final.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

本批做一个可持续调整的列表页首版，并把它抽象为后续列表页可复用的样式：

- 数据库：`platform:tenant:list` 内置权限种子；`api_platform.list_tenants` 函数（平台会话校验 + 权限校验 + 关键字/状态过滤 + 游标分页）。
- 后端：`GET /api/platform/tenants`，固定参数化调用，统一响应与错误映射。
- 前端：可复用 `DataTablePage.vue` 列表页容器（标题、筛选区、表格、选择、分页、空态/加载态、刷新）；`TenantList.vue` 作为第一个使用它的页面。
- 平台端菜单“租户列表”启用，动态路由加入白名单。

不包含：新增/编辑/停用租户的操作、详情抽屉之外的批量操作、其他列表页面；这些等样式确认后复用本批组件再实现。

## 设计依据与契约冲突

- 文档 03：平台端租户治理权限码为 `platform:tenant:*`；先实现 `platform:tenant:list`，由 `platform_owner` 持有。
- 文档 04：`api_platform.list_tenants` 为平台端租户列表入口；租户标识通过服务端会话与权限解析，不信任客户端身份。
- 文档 09：列表页需有查询/重置、稳定游标、加载/空态/错误重试；列表游标不能伪装成任意页码；数据范围由后端过滤。
- 文档 10：分页默认 20、最大 100；稳定游标；错误映射 401/403/422；BIGINT 以字符串传输。
- 本批游标使用租户 `id`（单调递增、稳定），请求参数为 `cursor`，返回 `next_cursor`；不使用 OFFSET。
- 前端 409/无权限等按钮行为由服务端最终授权，`v-permission` 仅控制展示。

## 落地内容

### 数据库

- `database/migrations/V008__tenant_list_permission.sql`
- `database/migrations/V009__platform_tenant_read_policy.sql`（平台执行角色的显式租户 SELECT RLS 策略；不授予 API 登录角色直读）
- `database/repeatable/R__040_platform_tenant_functions.sql`
- `database/README.md` 补充新函数签名

### 后端

- `server/src/modules/platform/repository.js`
- `server/src/modules/platform/schemas.js`
- `server/src/modules/platform/routes.js`
- `server/src/shared/errors.js` 补充 `PERMISSION_DENIED -> 403`
- `server/tests/contract/platform.test.js`

### 前端

- `web-platform/src/components/DataTablePage.vue`（可复用列表页容器）
- `web-platform/src/views/TenantList.vue`
- `web-platform/src/api/platform.js`
- `web-platform/src/router/viewMap.js`、`src/router/index.js`
- `web-platform/src/stores/auth.js`
- `web-platform/src/layouts/AppLayout.vue`

关键决策：

- `DataTablePage.vue` 通过插槽暴露筛选区、工具栏、表格列和行操作，后续列表页只需替换数据加载与列定义，不复制页面外壳。
- 租户列表首版交互：关键字搜索、状态筛选、刷新、上一页/下一页游标、多选、详情抽屉；无后端能力的操作统一提示“暂未实现”。
- 状态标签颜色使用 Element Plus 语义色；所有示例数据标注仅用于说明，实际列表来自数据库。

## 验证

- `npm run db:migrate`（V008/V009 + R__040）：通过；V008 权限种子、V009 平台 RLS 策略、R__040 函数均已应用。
- `npm test`：5/5 通过，新增租户列表游标分页契约测试通过。
- `npm run build -w web-platform`：通过；TenantList 已作为独立 chunk 输出。
- 经 5173 同源代理端到端验证：`GET /api/platform/tenants?limit=20` 返回 `dev-tenant`，游标字段正常。
- 未验证：浏览器样式与交互，由使用者持续调整并反馈，样式确认后再复制到其他列表页。
- 验证中修复：平台执行角色缺少租户表显式 SELECT RLS 策略导致列表为空，已通过 V009 处理，未改写 V005。

## 后续

- 样式调整持续在本批对应的 `TenantList.vue` / `DataTablePage.vue` 上迭代；如改为新功能范围，另起 `010-*.md`。
- 其他列表页复用 `DataTablePage.vue`，但每个页面仍需有自己的实现记录。
