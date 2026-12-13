# 038 订阅容器与周期

- 日期：2026-12-13
- 实现批次：产品与套餐第二批（订阅生命周期）
- 关联设计文档：[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md)、[08 日志与审计](../08-logging-audit-design-final.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

本批实现平台端订阅管理最小闭环：

- 订阅容器、订阅周期、订阅事件、平台写接口幂等记录 4 张表。
- 按租户开通订阅、标准周期/试用周期、续期、换套餐（下期/立即）、暂停、恢复、关闭、取消未来周期。
- 订阅列表、订阅详情（周期与事件）页面。
- 订阅权限种子与菜单启用。
- 后端 `billing` 模块与契约测试。

不包含：权益覆盖、配额用量、租户端订阅查询、core 产品开户集成、支付/发票。

## 设计依据与契约冲突

- 表结构、周期不重叠、动态有效状态、锁顺序以文档 05 第 5.3/5.5/5.6 节为准。
- `billing.subscription_periods` 使用 `btree_gist` 与 `tstzrange` 排他约束，禁止同一订阅有效周期重叠。
- 订阅容器状态与有效状态分离：容器 `open/suspended/closed`，查询时按周期动态推导 `trialing/active/scheduled/expired/suspended/closed`。
- 平台写接口全部要求 `idempotency_key`，使用 `billing.management_requests` 保存结果；同键同参数返回原结果，同键不同参数返回 `IDEMPOTENCY_CONFLICT`。失败结果同样保存，避免重试反复执行。
- 锁顺序采用：`platform.rbac_guard → tenant.organization_guards → tenant.tenants → billing.subscriptions → billing.subscription_periods`。新增 `V026` 为 `platform_executor` 补充组织 guard 的访问权限和 RLS 策略。
- 立即换套餐会截断当前周期并拒绝已有未来周期；普通换套餐从当前排期的最后结束时间开始。关闭订阅会取消未来周期并截断当前周期。
- 试用周期金额固定为 0；同一租户同一产品只允许一次试用，使用 `trial_used_at` 记录。
- 订阅变更写入 `billing.subscription_events`，不重复写 `audit.platform_operations`；产品目录事件仍走平台操作审计。

## 落地内容

### 数据库

- `database/migrations/V024__billing_subscriptions.sql`
  - `billing.subscriptions`
  - `billing.subscription_periods`（`btree_gist` 排他约束）
  - `billing.subscription_events`
  - `billing.management_requests`
  - RLS：租户角色按 `app.tenant_id` 隔离；平台执行角色通过函数权限校验后访问。
  - 表/序列权限、索引、更新时间触发器。
- `database/migrations/V025__subscription_permissions_menus.sql`
  - 新增 `platform:subscription:list/create/renew/change/suspend/resume/close` 权限。
  - `platform_owner` 全部；`operations_admin` 除关闭外的运营权限。
  - 启用「订阅列表」菜单并绑定 `platform:subscription:list`；「权益调整」保持停用。
- `database/migrations/V026__subscription_guard_access.sql`
  - 授予 `platform_executor` 访问 `tenant.organization_guards` 的权限，并增加平台 RLS 策略。
- `database/repeatable/R__062_subscription_functions.sql`
  - 幂等辅助：`billing.begin_management_request / finish_management_request / fail_management_request`
  - 事件辅助：`billing.write_subscription_event`
  - 有效状态：`billing.effective_status`
  - 对外函数：`create_subscription / renew_subscription / change_subscription_plan / change_subscription_status / cancel_subscription_period / list_tenant_subscriptions / get_subscription`
- `database/README.md`：补充订阅函数签名。

### 后端

- `server/src/modules/billing/repository.js`
- `server/src/modules/billing/schemas.js`
- `server/src/modules/billing/routes.js`
- `server/src/app.js`：注册 `registerBillingRoutes`
- `server/src/shared/errors.js`：新增订阅、周期、幂等冲突错误码。
- `server/tests/subscription.test.js`：开通、幂等、重复周期、续期、取消未来周期、立即换套餐、暂停/恢复/关闭、试用、无试用版本拒绝。

接口：

- `GET /api/platform/tenants/:id/subscriptions`
- `POST /api/platform/tenants/:id/subscriptions`
- `GET /api/platform/subscriptions/:id`
- `POST /api/platform/subscriptions/:id/renew`
- `POST /api/platform/subscriptions/:id/change-plan`
- `POST /api/platform/subscriptions/:id/suspend|resume|close`
- `POST /api/platform/subscription-periods/:id/cancel`

### 前端

- `web-platform/src/api/billing.js`
- `web-platform/src/views/SubscriptionList.vue`
  - 租户切换、订阅列表、状态筛选。
  - 开通订阅：产品、已发布套餐版本、标准/试用周期。
  - 续期、换套餐（下期/立即）、暂停、恢复、关闭。
  - 详情抽屉：周期列表、取消未来周期、订阅事件。
- `web-platform/src/router/index.js`：注册 `/subscriptions`，权限守卫使用 `platform.subscriptions`。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V026、R__010–R__062 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；48 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；8/8，无跳过 |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 浏览器冒烟 | 登录 → 「订阅管理」→ 打开「开通订阅」 | 页面与表单正常加载，无控制台错误 |
| 接口流程 | 开通 → 同键重放 → 异参冲突 → 续期 → 取消未来周期 → 立即换套餐 → 暂停/恢复/关闭 | 全部按预期返回 |

补充验证：

- 同 idempotency key 重放返回原周期；同 key 改 `period_type` 返回 `IDEMPOTENCY_CONFLICT`。
- 同一产品已有有效周期再次开通返回 `PERIOD_OVERLAP`。
- 续期周期从当前排期结束时间开始，取消后状态为 `cancelled`。
- 立即换套餐截断当前周期并创建新周期，旧周期保留历史。
- 关闭后再次续期返回 `STATE_CONFLICT`。
- 试用周期 `period_type=trial`、金额 `0.0000`；无试用天数的版本申请试用返回 `PRECONDITION_FAILED`。
- 订阅事件写入 `billing.subscription_events`，详情页可读取。

验证完成后已再次删除并重建 `mtap-sql`，执行迁移与开发种子，使本地库回到干净种子状态；当前无订阅数据，便于使用者从页面开通第一条订阅。

## 未验证 / 后续

- 未实现权益覆盖、配额用量、配额对账、租户端订阅/权益接口。
- 未把 core 产品订阅接入租户开户与激活流程；目前开户租户仍需在订阅页手工开通。
- 未实现支付、订单、发票、自动扣款。
- 未执行 Flyway CLI 原生 validate/migrate；`btree_gist` 在生产迁移账号下的安装权限需部署前确认。
- 页面复杂交互（多租户切换、并发编辑、危险操作确认）仍需使用者手工验收。
- 当前订阅列表为 offset 分页；后续如有大数据量需求再评估游标分页。
