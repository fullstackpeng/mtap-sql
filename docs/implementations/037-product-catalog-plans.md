# 037 产品目录与套餐版本

- 日期：2026-12-13
- 实现批次：产品与套餐第一批（目录、功能/配额、套餐版本）
- 关联设计文档：[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md)、[03 平台 RBAC](../03-platform-rbac-design-final.md)、[08 日志与审计](../08-logging-audit-design-final.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

本批实现平台端「产品与套餐」目录侧最小闭环：

- 产品、功能、配额、套餐、不可变套餐版本、版本功能与版本配额共 7 张表。
- 产品/功能/配额的创建、编辑、启用、退休。
- 套餐与套餐版本的创建、草稿权益编辑、发布、退休。
- 产品/套餐权限种子、菜单启用与真实权限绑定。
- 平台端「产品管理」「功能与配额」「套餐版本」三个页面。
- 后端 `product` 模块与契约测试。

不包含：`billing` 订阅、周期、权益覆盖、配额用量与租户端读取；这些属于后续批次。

## 设计依据与契约冲突

- 表结构、状态机、不可变版本和接口清单以文档 05 第 5.2/5.6 节为准。
- 产品目录为全局对象，不设 `tenant_id`；未启用 RLS。`platform_executor` 通过函数校验权限后访问，`platform_api` 不直读表。
- 文档字段表未列并发 `version` 字段，但前端规范要求版本冲突提示。本批在 `products / features / quotas / plans / plan_versions` 上增加 `version INTEGER`，所有更新校验版本，冲突返回 `VERSION_CONFLICT`。
- 文档未单列套餐读取权限。本批复用 `platform:product:list` 控制产品、功能、配额、套餐和版本的读取，避免增加同义权限。
- 退休产品、退休套餐为高风险且不可委派权限，仅 `platform_owner` 默认拥有；`operations_admin` 获得目录日常维护与套餐发布能力。
- 发布套餐版本、退休产品/套餐/版本要求近期认证。MFA 尚未上线，沿用现有 15 分钟 `authenticated_at` 替代，失败返回 `STALE_CREDENTIAL`。
- `V019` 中产品菜单原本使用 `platform:menu:list` 占位。本批通过新迁移更新为 `platform:product:list` 并启用，不修改已发布脚本。
- 产品/套餐目录变更写入 `audit.platform_operations`；订阅事件留待后续写入 `billing.subscription_events`，同一业务事件不重复写两张表。

## 落地内容

### 数据库

- `database/migrations/V022__product_catalog.sql`
  - `product.products / features / quotas / plans / plan_versions / plan_features / plan_quotas`
  - 联合外键、编码唯一、状态与金额/周期约束、索引、`updated_at` 触发器。
  - 已发布版本不可变触发器：价格、周期、版本号、归属不可改；`published → retired` 唯一允许的状态变化。
  - 权益行只允许在草稿版本增删改的触发器。
  - `platform_executor` 表级权限与序列权限。
- `database/migrations/V023__product_permissions_menus.sql`
  - 新增 `platform:product:*`、`platform:plan:*` 权限并分配 owner / operations_admin。
  - 产品、功能与配额、套餐版本菜单绑定 `platform:product:list` 并启用。
  - 订阅与权益菜单保持停用。
- `database/repeatable/R__060_product_functions.sql`
  - `audit.write_platform_operation` 内部审计写入。
  - `list_products / get_product / create_product / update_product / activate_product / retire_product`
  - `create_feature / update_feature / retire_feature`
  - `create_quota / update_quota / retire_quota`
- `database/repeatable/R__061_plan_functions.sql`
  - `list_plans / create_plan / update_plan / activate_plan / retire_plan`
  - `list_plan_versions / create_plan_version / get_plan_version`
  - `replace_plan_entitlements / publish_plan_version / retire_plan_version`
- `database/README.md`：补充上述函数签名。

### 后端

- `server/src/modules/product/repository.js`：固定 SQL 调用，无动态函数名。
- `server/src/modules/product/schemas.js`：请求/响应 JSON Schema，ID、金额、配额均按字符串或整数校验。
- `server/src/modules/product/routes.js`：产品、功能、配额、套餐、版本路由。
- `server/src/app.js`：注册 `registerProductRoutes`。
- `server/src/shared/errors.js`：新增 `PRODUCT_NOT_FOUND / FEATURE_NOT_FOUND / QUOTA_NOT_FOUND / PLAN_NOT_FOUND / PLAN_VERSION_NOT_FOUND / VERSION_IMMUTABLE`。
- `server/tests/product.test.js`：完整目录与发布流程、发布后不可变、版本冲突、退休流程。

### 前端

- `web-platform/src/api/product.js`
- `web-platform/src/views/ProductList.vue`：产品列表、创建/编辑、启用、退休、跳转功能配额与套餐。
- `web-platform/src/views/FeatureQuotaList.vue`：按产品查看/维护功能与配额，单位与计量方式不可在编辑时修改。
- `web-platform/src/views/PlanList.vue`：套餐列表、版本抽屉、草稿版本创建、功能/配额编辑、发布、退休。
- `web-platform/src/router/index.js`：注册 `/products`、`/features`、`/plans`，权限守卫使用菜单 component key。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V023、R__010–R__061 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；44 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；7/7，无跳过 |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 租户端生产构建 | `npm run build -w web-tenant` | 通过 |
| 菜单与权限 | `GET /api/platform/me` | owner 获得产品/套餐权限及三个菜单 |
| 浏览器冒烟 | 登录 → 产品管理 → 功能与配额 → 套餐版本 → 版本详情 | 页面加载正常，无控制台错误 |
| 审计写入 | 查询 `audit.platform_operations` | 产品/功能/配额/套餐/版本事件均成功写入 |

接口流程实测：创建产品 → 启用 → 创建功能/配额 → 创建套餐 → 启用套餐 → 创建草稿版本 → 保存权益 → 发布 → 发布后编辑返回 `VERSION_IMMUTABLE` → 退休版本/套餐/产品。

验证完成后已再次删除并重建 `mtap-sql`，执行迁移与开发种子，使本地库回到干净种子状态；产品目录为空，便于使用者从页面创建第一条数据。

## 未验证 / 后续

- 未实现订阅、周期、权益覆盖、配额用量和租户端订阅页面。
- 未把 core 产品与租户开户流程打通；文档 05 的开户 core 订阅校验留待订阅批次。
- 未执行 Flyway CLI 原生 validate/migrate。
- 页面交互仅做浏览器冒烟，复杂表单与多用户并发编辑需使用者手工验收。
- 产品/套餐读取权限未自动授予 `auditor`，如业务需要应单独评估。
- 当前列表为 offset 分页，与近期列表修复保持一致；尚未做游标分页。
