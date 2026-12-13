# 049 Core 产品开户与激活校验

- 日期：2026-12-13
- 实现批次：core 产品开户集成
- 关联实现记录：[038 订阅容器与周期](038-subscriptions-periods.md)、[041 租户 RBAC 管理](041-tenant-rbac-management.md)

## 实现范围

本批实现：

- 注册固定 code=`core` 的核心产品和 `members` 配额定义。
- 开户函数增加已发布 core 套餐版本参数。
- 开户事务内自动创建 core 订阅和首个标准周期。
- 激活前置条件增加有效 core 订阅。
- 平台端新建租户选择 core 套餐版本。
- 开通审核页展示核心订阅校验。
- 修复平台执行角色接受初始邀请时缺少成员写入权限的问题。

不包含：成员配额自动计量、订阅续期与变更引导、缴费/订单、岗位与订阅联动。

## 设计依据与契约冲突

- 文档 05：新租户开户必须显式选择已发布 core 版本，并在同一事务初始化订阅；未配置可用套餐时开户失败。
- 文档 05/04：core 产品固定 code=`core`，`members` 配额为 count/gauge；商业价格和成员额度仍由平台运营通过套餐草稿发布流程配置，迁移不虚构价格。
- `create_tenant` 增加 `p_core_plan_version_id`，属于不兼容签名变更；通过 Versioned `V044` 删除旧签名，Repeatable 创建新签名。
- 开户事务中 `billing.create_initial_subscription` 创建标准周期；失败会抛出异常，整笔租户创建回滚。
- 激活校验新增 `core_subscription`，要求 subscription open 且存在覆盖当前时间的有效周期。
- 发现平台执行角色此前缺少 `tenant.members` 的 INSERT/UPDATE 权限，接受初始邀请会返回 42501；通过 `V045` 补充授权。
- 成员配额消费仍待后续接入邀请/成员变更流程。

## 落地内容

### 数据库

- `database/migrations/V043__core_product_seed.sql`
  - 注册 `core` 产品。
  - 注册 `members` 配额。
- `database/migrations/V044__create_tenant_core_subscription.sql`
  - 删除旧 `create_tenant` 签名。
- `database/migrations/V045__onboarding_member_write_grant.sql`
  - 补充 `platform_executor` 对 `tenant.members` 的 INSERT/UPDATE。
- `database/repeatable/R__041_platform_tenant_management.sql`
  - `create_tenant` 新签名与 core 订阅初始化。
- `database/repeatable/R__044_tenant_initialization.sql`
  - 激活检查增加 `core_subscription`。
- `database/repeatable/R__078_core_onboarding.sql`
  - `billing.create_initial_subscription`。
- `database/README.md`：更新开户函数签名。

### 后端

- `server/src/modules/platform/schemas.js`
  - 新建租户 Body 必填 `core_plan_version_id`。
- `server/src/modules/platform/repository.js`
  - 传递 core 套餐版本参数。
- `server/tests/platform-management.test.js`
  - 创建 core 套餐版本后开户。
  - 接受初始邀请并验证 `core_subscription=true`。
  - 激活前置检查通过。

### 前端

- `web-platform/src/views/TenantList.vue`
  - 新建租户对话框加载 core 产品已发布套餐版本。
  - 无可用版本时提示先发布 core 套餐。
- `web-platform/src/views/TenantOnboarding.vue`
  - 增加「核心订阅」校验标签。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V045、R__010–R__078 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；78 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| core 产品 | 查询 `product.products` | `core` active |
| core 配额 | 查询 `product.quotas` | `members` count/gauge |
| 开户 | 创建 core 套餐版本后新建租户 | 返回 tenant + core_subscription |
| 初始邀请 | 平台接受初始所有者邀请 | 通过，不再返回 42501 |
| 激活检查 | `GET /activation-check` | `ready=true`、`core_subscription=true` |
| 无 core 版本 | 新建租户对话框 | 显示需先发布 core 套餐版本的提示 |

验证完成后已重置数据库为干净种子状态；`core` 产品和 `members` 配额已注册，暂无商业套餐版本。

## 未验证 / 后续

- 成员配额 `members` 的邀请接受、恢复、移除计量尚未接入。
- 未实现订阅续期提醒、到期阻断和租户端开户引导。
- 没有 core 套餐时不会自动生成默认商业价格，需平台运营手工配置。
- 未执行 Flyway CLI 原生 validate/migrate。
