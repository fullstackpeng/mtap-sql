# 040 租户 RBAC 基础与租户端订阅

- 日期：2026-12-13
- 实现批次：第六阶段第一纵向切片（租户 RBAC 基础 + 租户端订阅读取）
- 关联设计文档：[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)、[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md)、[09 前端设计](../09-frontend-design-final.md)

## 实现范围

本批实现：

- 租户 RBAC 基础表：角色、权限目录、成员角色、角色权限、自定义部门范围、菜单、RBAC 事件。
- 内置角色种子：`tenant_owner / tenant_admin / tenant_member / tenant_auditor`。
- 现有租户回填、新租户角色初始化、所有者角色同步。
- 租户权限校验函数 `tenant.require_permission`。
- 租户端订阅读接口：
  - `api_tenant.list_subscriptions`
  - `api_tenant.get_entitlements`
  - `api_tenant.get_quota_usage`
- 租户端「当前订阅」「权益与用量」页面。
- 修复平台/租户刷新 Cookie 同时存在时按 Origin 选择受众的问题。

不包含：租户角色/成员/部门管理接口与页面、数据范围适配器、租户动态菜单前端接入、core 产品开户集成。

## 设计依据与契约冲突

- 表结构、内置角色、权限默认拒绝和 RLS 以文档 06 第 6.2/6.3/6.5 节为准。
- 文档要求 `tenant.permissions.feature_id` 绑定第五阶段 core 产品功能。当前 core 产品与功能目录尚未建立，本批暂时允许 `feature_id` 为 NULL，只校验权限码；第 6.3 节要求的权益门槛待 core 功能上线后补齐。该偏差已记录，不把订阅读取权限伪装为完整功能授权。
- 本批只注册已实现的 `tenant:subscription:list`、`tenant:subscription:usage`，未注册成员、部门、岗位、角色管理等未实现权限。
- 租户菜单已落库，但租户端前端仍使用静态菜单入口；动态菜单/路由白名单接入留待后续批次。
- 新租户角色在 `tenant.initialize_tenant` 内初始化；初始所有者接受邀请后调用 `tenant.sync_owner_role` 绑定唯一 owner 角色。开发种子同样调用这两个函数。
- 租户端接口每次重新验证 access token、租户成员身份和权限码；`app.tenant_id` 只作为 RLS 行过滤条件，不作为身份凭证。
- 平台端与租户端可能运行在同一主机的不同端口，刷新 Cookie 会同时存在。原逻辑优先选择平台 Cookie，导致租户端刷新返回 403。本批改为先按 Origin 选择对应受众，再回退 Cookie 优先级。

## 落地内容

### 数据库

- `database/migrations/V032__tenant_rbac.sql`
  - `tenant.roles`
  - `tenant.permissions`
  - `tenant.member_roles`
  - `tenant.role_permissions`
  - `tenant.role_permission_departments`
  - `tenant.menus`
  - `tenant.rbac_events`
  - RLS、索引、权限、更新时间触发器。
- `database/migrations/V033__tenant_rbac_seed.sql`
  - 订阅读权限种子
  - 现有租户内置角色回填
  - owner/admin 订阅权限
  - 所有者/成员角色绑定
  - 租户端订阅菜单
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - `tenant.initialize_roles`
  - `tenant.sync_owner_role`
  - `tenant.require_permission`
- `database/repeatable/R__071_tenant_subscription_functions.sql`
  - `api_tenant.list_subscriptions`
  - `api_tenant.get_entitlements`
  - `api_tenant.get_quota_usage`
- `database/repeatable/R__044_tenant_initialization.sql`
  - 开户初始化时创建内置角色。
- `database/repeatable/R__045_tenant_onboarding.sql`
  - 初始所有者接受邀请后同步 owner 角色。
- `database/scripts/seed-dev.mjs`
  - 开发种子创建/复用租户后初始化角色并同步所有者。
- `database/README.md`：补充租户函数签名。

### 后端

- `server/src/modules/tenant/repository.js`、`routes.js`
  - `GET /api/tenant/tenants/:tid/subscriptions`
  - `GET /api/tenant/tenants/:tid/entitlements`
  - `GET /api/tenant/tenants/:tid/quota-usage`
- `server/src/modules/auth/service.js`
  - 刷新/注销按 Origin 选择平台或租户受众 Cookie。
- `server/tests/tenant-subscription.test.js`
  - 平台开通订阅后，租户端读取订阅、权益、用量。
  - 无令牌 401、平台令牌访问租户接口 403。

### 前端

- `web-tenant/src/api/subscription.js`
- `web-tenant/src/views/Subscription.vue`
- `web-tenant/src/views/Entitlements.vue`
- `web-tenant/src/router/index.js`：注册 `/subscription`、`/entitlements`
- `web-tenant/src/layouts/AppLayout.vue`：启用「当前订阅」「权益与用量」菜单
- `web-tenant/src/stores/auth.js`：登录后自动选择第一个可访问租户

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V033、R__010–R__071 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；59 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；创建 `devadmin`/`dev-tenant` 及内置角色，owner 角色绑定成功 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；10/10，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 租户端页面 | 登录租户端 → 当前订阅 → 权益与用量 | 订阅、周期、功能、配额、用量正常展示 |
| 刷新会话 | 租户端直接刷新 `/entitlements` | 无 403，会话恢复成功 |
| 权限边界 | 无令牌访问租户订阅接口 | 401 |
| 受众边界 | 平台令牌访问租户订阅接口 | 403 `AUDIENCE_MISMATCH` |

补充验证：

- `dev-tenant` 迁移/种子后存在四种内置角色，`tenant_owner` 已绑定成员 1。
- owner/admin 拥有 `tenant:subscription:list` 和 `tenant:subscription:usage`。
- 租户端读取只返回当前租户订阅和权益，不返回平台覆盖授权的操作者、原因或平台报价策略。

验证完成后已重置数据库为干净种子状态；当前 `dev-tenant` 已初始化四种内置角色并绑定 owner，租户端无订阅数据。

## 未验证 / 后续

- 未实现租户角色、成员角色分配、部门数据范围、权限管理和 RBAC 事件查询接口/页面。
- 未完成数据范围 `self/department/department_tree/custom_departments/all` 的资源适配器。
- 未接入租户动态菜单与前端路由白名单；当前使用静态菜单。
- 未建立 core 产品功能目录，`tenant.permissions.feature_id` 暂为 NULL；权益门槛待补。
- 未把 core 产品订阅接入开户流程；开户仍只初始化角色与组织，订阅由平台手工开通。
- 未执行 Flyway CLI 原生 validate/migrate。
