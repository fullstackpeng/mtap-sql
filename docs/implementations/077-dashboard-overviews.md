# 077 平台运营概览与租户工作台真实数据改造

- 日期：2026-12-18
- 实现批次：平台端运营概览、租户端工作台概览改为真实统计数据与当前项目内容
- 关联设计文档：[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[072 IoT 边缘管理](072-iot-edge-management.md)、[074 IoT 产品化与订阅权益门槛](074-iot-product-subscription-gating.md)

## 实现范围

- 平台端“运营概览”移除静态示例数据，改为真实平台统计：
  - 租户总数、活跃/待开通/本月新增；
  - 有效订阅、订阅总数、7 天内到期；
  - IoT 网关在线、设备、端点在线、点位；
  - 待处理事项（待开通租户、即将到期订阅、Outbox 死信）；
  - 近 7 天新增租户/新增订阅趋势图；
  - 最近创建租户列表、最近操作/安全事件列表。
- 租户端“工作台概览”移除静态示例数据，改为当前租户真实数据：
  - 当前租户状态、有效订阅产品与最近到期时间；
  - 成员数/活跃成员/成员配额用量、部门数与组织层级；
  - 当前有效订阅数量、活跃产品及套餐名称；
  - IoT 在线网关/设备/端点在线/点位及已采集数量（未订阅 IoT 时显示未订阅）；
  - 近 7 天成员新增与租户操作事件趋势图；
  - 我的租户列表（真实 auth.tenants）与最近操作审计（组织/RBAC/订阅事件）。
- “我的租户”切换租户后自动刷新工作台数据。
- 两个页面保留原有视觉风格与响应式布局，图表改为按真实数据动态计算坐标。
- 页面中的“示例数据”标记全部移除。

不包含：

- 历史长期趋势、按月统计、成本/营收统计。
- 平台端新增权限编码（平台概览复用 `platform:menu:list`，租户概览复用 `tenant:overview:view`）。
- 实时 WebSocket 推送；页面通过刷新按钮重新获取数据。

## 设计依据与契约选择

- 平台概览与租户概览各新增一个只读聚合 SQL 函数，减少前端多次请求，并保证统计口径由数据库统一计算。
- 平台概览只返回聚合统计与最近少量列表，不暴露平台成员敏感信息；事件操作者仅返回显示名。
- 租户概览要求 `tenant:overview:view`，所有查询在租户 RLS 上下文下执行；IoT 统计只在 `billing.resolve_feature(tenant,'iot','iot_management')` 为真时返回真实统计，否则显示未订阅。
- 趋势图固定返回最近 7 个 UTC 自然日，无数据日期返回 0。
- 两项概览接口不新增权限种子，分别复用现有菜单/工作台权限。

## 落地内容

### 数据库

- `database/repeatable/R__107_overview_functions.sql`
  - `api_platform.get_platform_overview(BYTEA, UUID)`：权限 `platform:menu:list`；返回 `{stats, trend, recent_tenants, recent_events}`。
  - `api_tenant.get_tenant_overview(BYTEA, UUID, BIGINT)`：权限 `tenant:overview:view`；返回 `{tenant, subscriptions, stats, trend, recent_events}`。
  - 两个函数均 REVOKE PUBLIC，仅授予对应 `platform_api` / `tenant_api`。

### 后端

- 新增 `server/src/modules/overview/repository.js`、`server/src/modules/overview/routes.js`：
  - `GET /api/platform/overview`
  - `GET /api/tenant/tenants/:tid/overview`
- `server/src/app.js` 注册概览路由。
- 新增 `server/tests/overview.test.js`：校验平台/租户概览返回结构、7 天趋势与关键统计字段。

### 前端

- 新增 `web-platform/src/api/overview.js`、`web-tenant/src/api/overview.js`。
- 重写 `web-platform/src/views/Home.vue`：
  - 真实统计卡片、动态 7 天趋势 SVG、最近租户表、最近事件表、刷新与加载态。
- 重写 `web-tenant/src/views/Home.vue`：
  - 真实租户 hero（状态、订阅产品、最近到期）、成员/部门/订阅/IoT 统计卡片、动态 7 天趋势、我的租户、最近操作审计；切换租户自动刷新。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 R__107 |
| 接口联调 | 调用平台与租户概览接口（devadmin） | 返回真实统计数据；平台 7 天趋势/最近租户/最近事件正常，租户返回成员、部门、订阅、IoT 与趋势/事件数据 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 概览接口测试 | `DEV_PASSWORD=... node --test server/tests/overview.test.js` | 1/1 通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 27/27 通过 |

## 未验证 / 后续

- **浏览器手工验收**：平台运营概览与租户工作台页面展示、图表缩放、租户切换刷新需手工确认。
- **统计口径扩展**：当前趋势为最近 7 天新增与事件数；后续可按需增加 30 天趋势、按产品维度营收/到期分布、IoT 离线告警汇总等。
- **平台概览权限**：复用 `platform:menu:list`；如后续将运营概览开放给更多角色，可单独引入 `platform:overview:view` 权限编码。
