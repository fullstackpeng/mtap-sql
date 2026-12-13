# 044 分页审计修复与成员数据范围

- 日期：2026-12-13
- 实现批次：平台/租户分页排查修复 + 成员列表数据范围适配
- 关联实现记录：[035 列表分页补全](035-list-pagination.md)、[043 租户端动态菜单](043-tenant-dynamic-menu.md)

## 实现范围

本批包含两部分：

1. 对平台端、租户端列表页做分页与信息完整性排查，修复树状页面错误分页、缺失 total、未分页列表等问题。
2. 为租户成员列表接入首个数据范围资源适配器，使 `self / department / department_tree / custom_departments / all` 真正参与成员查询。

不包含：部门、岗位、其他业务资源的数据范围适配；core 产品开户集成。

## 分页与信息审计结果

| 页面 | 原状态 | 本批处理 |
| --- | --- | --- |
| 平台租户列表 | DataTablePage 服务端分页 | 无需修改 |
| 平台成员列表 | DataTablePage 服务端分页 | 无需修改 |
| 平台产品列表 | 服务端分页 | 无需修改 |
| 平台套餐列表 | 服务端分页 | 无需修改 |
| 平台订阅列表 | 服务端分页 | 无需修改 |
| 平台角色列表 | 服务端分页，已有 total | 增加描述列 |
| 平台权限目录 | 服务端分页，已有 total | 增加说明列 |
| 平台邀请列表 | 服务端分页，已有 total | 无需修改 |
| 平台开通审核 | 服务端分页，已有 total | 无需修改 |
| 平台菜单目录 | 树状页面错误使用分页，父子节点可能被截断 | 移除分页，完整拉取后建树 |
| 平台数据字典 | 分页条存在但后端不返回 total | 后端补充 total |
| 平台套餐版本抽屉 | 固定只取前 100 条 | 增加服务端分页 |
| 平台审计/安全事件 | 游标分页 | 无需修改 |
| 租户当前订阅 | 无分页，后端一次返回全部 | 增加服务端分页 |
| 租户角色列表 | 服务端分页 | 增加描述列 |
| 租户成员授权 | 服务端分页 | 无需修改 |
| 租户授权事件 | 服务端分页 | 无需修改 |
| 平台功能/配额、权益调整 | 按产品/订阅整体配置，不按记录分页 | 保持现状，避免破坏配置完整性 |
| 租户权益与用量 | 按订阅卡片整体展示 | 保持现状，当前订阅数量有限 |

## 设计依据与契约冲突

- 文档 09：列表使用稳定分页；树状目录、配置型集合不应伪装成可分页列表。
- 菜单目录是树，分页会截断父子关系，因此改为一次加载全部菜单后在内存建树。
- 字典 `total` 缺失属于后端契约不完整，Repeatable 函数补充 `total`，不改变函数签名。
- 租户订阅列表原无分页，本批通过 Versioned `V036` 删除旧三参数签名，再由 Repeatable 创建五参数签名，避免 PostgreSQL 函数重载歧义。
- 文档 06 要求数据范围参与查询；本批先实现成员资源适配器。`tenant:member:list` 由 `none` 改为 `record`，内置角色初始范围设为 `all`，保持原有行为。

## 落地内容

### 数据库

- `database/repeatable/R__042_platform_dictionary_functions.sql`
  - `list_dictionaries` 返回 `total`。
- `database/migrations/V036__tenant_subscription_pagination.sql`
  - 删除旧 `api_tenant.list_subscriptions(BYTEA, UUID, BIGINT)`。
- `database/repeatable/R__071_tenant_subscription_functions.sql`
  - 新签名 `list_subscriptions(..., p_limit, p_offset)`，返回 `total/limit/offset`。
- `database/migrations/V037__tenant_member_scope.sql`
  - `tenant:member:list` 改为 `record` 范围。
  - owner/admin/auditor 的成员列表范围设为 `all`。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时成员列表范围为 `all`。
  - 新增 `tenant.member_in_scope`，支持全部数据范围类型。
- `database/repeatable/R__072_tenant_rbac_management.sql`
  - `list_members` 按数据范围过滤计数和列表。
- `database/README.md`：更新租户订阅函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
  - 租户订阅接口接收 `limit/offset`。
- `server/tests/contract/platform.test.js`
  - 新增字典 `total` 断言。
- `server/tests/tenant-subscription.test.js`
  - 断言租户订阅分页 total/limit。
- `server/tests/tenant-rbac.test.js`
  - 断言 `tenant:member:list` 为 record 范围。

### 前端

- `web-platform/src/views/MenuList.vue`
  - 移除分页，循环加载全部菜单后建树。
- `web-platform/src/views/PlanList.vue`
  - 套餐版本抽屉增加分页。
- `web-platform/src/views/PermissionList.vue`
- `web-platform/src/views/RoleList.vue`
- `web-platform/src/views/Dictionaries.vue`（沿用后端 total）
- `web-tenant/src/views/Subscription.vue`
  - 增加分页。
- `web-tenant/src/api/subscription.js`
  - `listSubscriptions` 接收分页参数。
- `web-tenant/src/views/RoleList.vue`
  - 增加描述列。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V037、R__010–R__073 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；65 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；owner 成员列表范围为 `all` |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 菜单目录 | 浏览器访问 `/menus` | 无分页，23 条菜单完整展示 |
| 数据字典 | 浏览器访问 `/dictionaries` | 分页条显示 `共 2 条` |
| 租户订阅 | 接口 `?limit=100&offset=0` | 返回 total/limit，符合分页契约 |
| 成员范围 | 迁移后查权限目录 | `tenant:member:list.scope_kind = record` |
| 成员列表 | owner 查询租户成员 | owner 为 `all` 范围，列表正常 |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 未创建第二成员和自定义角色在浏览器中验证 `self / department / department_tree / custom_departments` 的实际过滤效果；函数与迁移已落地。
- 部门、岗位及其他业务资源仍需各自实现固定资源适配器。
- 平台功能/配额、权益调整、租户权益页面保持整体配置展示，未按行分页；若数据规模增长需再评估。
- 未执行 Flyway CLI 原生 validate/migrate。
