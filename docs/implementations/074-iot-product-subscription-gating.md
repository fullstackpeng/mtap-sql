# 074 IoT 产品化与订阅权益门槛

- 日期：2026-12-16
- 实现批次：IoT 注册为独立产品、权限绑定功能、租户端/Agent 端订阅权益校验、开发种子补充
- 关联设计文档：[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md) 5.4/5.6、[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md) 授权顺序与菜单、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[072 IoT 边缘管理](072-iot-edge-management.md)

## 实现范围

- 将 IoT 注册为产品目录中的独立产品 `iot`，包含功能开关 `iot_management`。
- 将租户权限 `tenant:iot:view`、`tenant:iot:manage` 绑定到 `iot / iot_management` 功能。
- 租户端所有 IoT 业务接口在 RBAC 通过后，还必须通过订阅功能权益校验；无有效订阅/功能关闭时返回 `403 FEATURE_NOT_ENABLED`，所有者也不能绕过。
- 租户端菜单与 `me/permissions` 按订阅权益过滤：未订阅 IoT 时不显示 IoT 菜单，权限列表不返回 IoT 权限。
- Agent 注册、心跳、配置拉取、配置回执、遥测上报同步校验租户 IoT 权益，订阅暂停/过期时拒绝服务。
- 开发种子 `seed-dev.mjs` 为开发租户初始化 IoT 开发套餐与订阅，保证本地开发与集成测试可直接使用。
- 本地开发环境通过平台 API 创建并发布 `iot_standard` 套餐版本（启用 `iot_management`），为 `dev-tenant` 开通 IoT 订阅，使现有本地 IoT 联调和 Agent 继续可用。

不包含：

- 租户端自助购买/自助订阅页面（沿用设计 05：平台人工开通/续期/变更，无支付网关）。
- 基于 IoT 设备数/数据点数的配额限制与计量（本批只落实产品功能开关权益）。
- 前端页面改动：平台端现有产品管理、套餐版本、订阅管理页面已支持该产品或新订阅；租户端现有“当前订阅/权益与用量”自动展示 IoT 订阅。

## 设计依据与契约选择

- 授权顺序遵循阶段六：认证会话 → 租户成员 → 订阅权益 → RBAC → 数据隔离；权益检查在 `tenant.require_permission` 内统一执行，调用方不感知额外门槛。
- 功能解析使用现有 `billing.resolve_feature` / `billing.require_feature`，解析规则保持“覆盖优先于套餐、缺失默认拒绝、有效周期与租户 active 约束”。
- 菜单过滤遵循阶段六：仅返回有权限且有权益的页面及其有效祖先。
- 订阅开通遵循阶段五：通过平台订阅管理/接口完成，不虚构租户自助支付；本地开发套餐仅作为运行数据配置，不写入生产迁移。

## 落地内容

### 数据库

- `database/migrations/V077__iot_product_entitlement.sql`
  - 插入产品 `iot`（`IoT 设备管理`）与功能 `iot_management`（`IoT 边缘设备管理`）。
  - 更新 `tenant.permissions`，将 `tenant:iot:view`、`tenant:iot:manage` 的 `feature_id` 绑定到 `iot_management`。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - `tenant.require_permission` 增加权限绑定的功能权益校验；未通过返回 `FEATURE_NOT_ENABLED`。
- `database/repeatable/R__073_tenant_menu_functions.sql`
  - `tenant.menu_tree_for_member` 的菜单权限计算增加功能权益过滤。
  - `api_tenant.list_my_permissions` 过滤未满足权益的权限，并去重排序。
- `database/repeatable/R__105_iot_functions.sql`
  - `api_tenant.agent_register_gateway`、`agent_heartbeat`、`agent_get_config`、`agent_ack_config`、`agent_telemetry` 在解析网关并设置租户上下文后校验 `billing.require_feature(tenant, 'iot', 'iot_management')`。
- `database/scripts/seed-dev.mjs`
  - 开发种子增加 IoT 开发套餐 `iot_dev`、发布版本与 `iot_management` 功能权益，并为开发租户创建/复用 IoT 订阅与有效周期。

### 后端

- `server/src/shared/errors.js`
  - 新增 `FEATURE_NOT_ENABLED` 映射为 403。
- `server/tests/iot.test.js`
  - 增加订阅权益拒绝用例：临时暂停开发租户 IoT 订阅，验证 IoT API 返回 403 `FEATURE_NOT_ENABLED`、Agent 配置接口返回 403、菜单与权限列表隐藏 IoT；恢复后菜单重新可见且订阅有效。

### 运行数据（本地开发）

- 通过平台接口创建并发布 IoT 套餐 `iot_standard`（版本启用 `iot_management` 功能）。
- 为 `dev-tenant` 开通 IoT 标准周期订阅；当前订阅状态 `active`，租户端 IoT 菜单与 Agent 均正常工作。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V077、R__070、R__073、R__105 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；全部 SKIP |
| IoT 订阅权益测试 | `DEV_PASSWORD=... node --test server/tests/iot.test.js` | 1/1 通过；含暂停订阅拒绝与恢复 |
| 相关订阅/RBAC 测试 | `node --test server/tests/tenant-rbac.test.js server/tests/subscription.test.js server/tests/tenant-subscription.test.js` | 全部通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 26/26 通过 |
| 运行时租户菜单/权限 | 调用 `/me/menus`、`/me/permissions`（`dev-tenant` 已订阅 IoT） | 返回 `tenant.iot` 菜单及 `tenant:iot:view/manage` |
| 平台产品目录 | `GET /api/platform/products?keyword=iot` | 产品 `iot:active`，功能 1，套餐 1 |
| 本地 Agent 联调 | 暂停/恢复订阅期间心跳与配置拉取 | 恢复后网关 `local-test` 在线，版本 `6/6`，`applied` |
| 权限功能绑定 | psql 查询 `tenant.permissions` | `tenant:iot:view/manage` 的 `feature_id` 均为 `iot_management` ID |

## 未验证 / 后续

- **浏览器手工验收**：平台端产品/套餐/订阅页面操作与租户端订阅后菜单出现、未订阅时菜单隐藏需手工确认。
- **租户自助订阅**：当前按设计由平台端开通订阅；如后续需要租户自助申请/购买，需要新增订阅申请流程与权限设计。
- **IoT 配额**：尚未定义设备数、端点数或数据点数配额；后续可增加 `product.quotas` 并在网关/设备创建接口消费配额。
- **订阅暂停后的 Agent 行为**：Agent 会持续轮询并记录 403 错误，恢复订阅后自动继续同步；未实现本地暂停上报 UI 提示。
