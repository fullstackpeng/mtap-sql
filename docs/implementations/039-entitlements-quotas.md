# 039 权益覆盖与配额用量

- 日期：2026-12-13
- 实现批次：产品与套餐第三批（权益覆盖、配额用量、平台权益调整）
- 关联设计文档：[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md)、[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)、[08 日志与审计](../08-logging-audit-design-final.md)、[09 前端设计](../09-frontend-design-final.md)

## 实现范围

本批实现：

- 功能覆盖与配额覆盖（限时、绝对值替换、不可重叠、最长 90 天）。
- 配额用量 `gauge` / UTC 月桶记录，以及需要重试的配额幂等操作。
- 内部权益解析：`resolve_feature`、`resolve_quota`、`require_feature`。
- 内部配额消费/释放：`consume_quota`、`release_quota`。
- 平台端订阅权益视图、覆盖签发/撤销、gauge 配额对账。
- 「权益调整」页面和权限/菜单。
- 后端 `billing` 模块扩展与契约测试。

不包含：租户端订阅/权益/用量 HTTP 接口、core 产品开户集成、支付/发票、配额定期核对任务。

## 设计依据与契约冲突

- 覆盖与用量表、解析顺序、配额事务和锁顺序以文档 05 第 5.4/5.5 节为准。
- 覆盖使用 `tstzrange` 排他约束，同一订阅同一功能/配额的有效覆盖不可重叠；撤销后不参与约束。
- 覆盖为绝对值替换，最长 90 天；要求近期认证（当前沿用 15 分钟 `authenticated_at` 替代 MFA）、原因和幂等键。
- `gauge` 使用固定桶 `1970-01-01`；`monthly_counter` 使用 UTC 月初。月度计数不从当前资源数重建，对账只允许 `gauge`。
- 配额消费先 `FOR SHARE` 锁订阅，再按 `quota_id`、`bucket_start` 锁用量行；幂等操作键先占位，成功后回写结果。
- 覆盖/对账写入 `billing.subscription_events`，不复制到 `audit.platform_operations`。
- 文档 05 要求租户端接口使用 `tenant:subscription:list` / `tenant:subscription:usage`，这两个权限属于第六阶段租户 RBAC。当前仓库尚未实现第六阶段 RBAC 表与授权，因此本批**未开放租户端 HTTP 接口**，只落地内部解析/配额函数，供后续租户业务和第六阶段接入。
- 文档 05 要求开户时选择 core 套餐并在同一事务初始化订阅；当前 `create_tenant` 仍未增加该参数，本批未改动第四阶段开户契约，留待单独的跨阶段批次。

## 落地内容

### 数据库

- `database/migrations/V027__billing_entitlements_quota.sql`
  - `billing.feature_overrides`
  - `billing.quota_overrides`
  - `billing.quota_usage`
  - `billing.quota_operations`
  - 排他约束、RLS、索引、权限；向 `tenant_executor` 开放产品目录只读以解析权益。
- `database/migrations/V028__entitlement_permissions_menus.sql`
  - `platform:subscription:override`、`platform:subscription:reconcile`（高风险、不可委派、owner）
  - 启用「权益调整」菜单并绑定覆盖权限。
- `database/migrations/V029__quota_subscription_lock_privilege.sql`
- `database/migrations/V030__quota_operation_update_privilege.sql`
- `database/migrations/V031__quota_operation_delete_privilege.sql`
  - 配额消费锁定订阅、回写幂等结果、配额不足时清理预留所需的执行角色权限。
- `database/repeatable/R__063_entitlement_quota_functions.sql`
  - `billing.resolve_feature / resolve_quota / require_feature`
  - `billing.consume_quota / release_quota`
- `database/repeatable/R__064_platform_entitlement_functions.sql`
  - `api_platform.get_subscription_entitlements`
  - `api_platform.create_entitlement_override`
  - `api_platform.revoke_entitlement_override`
  - `api_platform.reconcile_quota_usage`
- `database/README.md`：补充上述函数签名。

### 后端

- `server/src/modules/billing/{repository,schemas,routes}.js` 扩展：
  - `GET /api/platform/subscriptions/:id/entitlements`
  - `POST /api/platform/subscriptions/:id/overrides`
  - `POST /api/platform/subscriptions/:id/overrides/:kind/:overrideId/revoke`
  - `POST /api/platform/subscriptions/:id/reconcile`
- `server/src/shared/errors.js`：新增 `OVERRIDE_OVERLAP / NO_ACTIVE_PERIOD / QUOTA_EXCEEDED`。
- `server/tests/entitlements.test.js`：覆盖、重叠拒绝、撤销、对账、内部消费/释放/超限。

### 前端

- `web-platform/src/api/billing.js`：权益与配额接口。
- `web-platform/src/views/Entitlements.vue`
  - 租户/订阅选择，订阅权益视图。
  - 功能权益、资源配额、覆盖记录三个页签。
  - 功能/配额覆盖对话框，撤销覆盖，gauge 配额对账。
- `web-platform/src/router/index.js`：注册 `/entitlements`。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V031、R__010–R__064 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；55 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；9/9，无跳过 |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 浏览器冒烟 | 登录 → 「权益调整」 | 页面、租户/订阅选择、三个页签正常，无控制台错误 |
| 平台权益接口 | 查询权益 → 功能覆盖关闭 → 配额覆盖扩容 → 撤销 → 对账 | 来源、最终值、用量均按预期变化 |
| 覆盖重叠 | 同目标同时间再次签发 | 返回 `OVERRIDE_OVERLAP` |
| 内部配额 | `tenant_executor` + `app.tenant_id` 调用 `consume_quota/release_quota` | 正常消费/释放；超限返回 `QUOTA_EXCEEDED`；幂等重放返回原结果 |

验证后已重置数据库为干净种子状态；当前无订阅、覆盖或用量数据，便于使用者从页面创建第一条数据。

## 未验证 / 后续

- 未开放租户端 `/api/tenant/subscriptions`、`/entitlements`、`/quota-usage`；需先实现第六阶段租户 RBAC。
- 未将 core 产品、开户和激活流程串联；当前仍由平台手工开通订阅。
- 未实现月度配额跨月自动切桶的定时核对任务；函数已按 UTC 月生成桶。
- 未实现配额定期对账任务、业务资源创建/释放与配额的自动集成。
- 未执行 Flyway CLI 原生 validate/migrate；生产需确认 `btree_gist` 与配额执行角色权限。
- 页面复杂交互（日期选择、覆盖撤销、对账）需使用者手工验收。
