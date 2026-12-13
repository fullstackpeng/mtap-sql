# 050 成员配额计量与成员状态

- 日期：2026-12-13
- 实现批次：core 成员配额计量 + 租户成员暂停/恢复/移除
- 关联实现记录：[049 Core 产品开户与激活校验](049-core-onboarding.md)、[047 成员调部门与登录页体验](047-member-department-and-login.md)

## 实现范围

本批实现：

- 初始所有者接受邀请时消费 core `members` 配额。
- 租户成员暂停、恢复、移除。
- 移除成员时释放 core `members` 配额。
- 移除成员时清理角色、岗位、部门关联。
- 成员授权页状态操作。
- 专用开户配额函数，避免给平台执行角色普通业务 consume_quota 权限。

不包含：普通成员邀请接受、成员重新加入完整流程、配额月度耗尽阻断、配额对账定时任务。

## 设计依据与契约冲突

- 文档 05：core 产品固定 `members` 配额，gauge/count；接受邀请/恢复 removed 时增加，移除时减少；暂停/恢复 suspended 不改变。
- 本批覆盖初始所有者邀请接受和现有成员移除；普通邀请接受尚未实现。
- pending 租户的初始所有者属于明确 onboarding 例外，因此使用专用 `billing.consume_onboarding_member_quota`，不放开普通 `billing.consume_quota` 的 pending 访问。
- 移除成员要求无 owner 身份；owner 仍受 `OWNER_PROTECTED` 保护。
- 移除成员时释放配额失败会回滚操作，避免出现成员已移除但配额未释放。
- 成员状态变更锁组织 guard 并使用成员 version 乐观锁。

## 落地内容

### 数据库

- `database/migrations/V046__tenant_member_status_permissions.sql`
  - `tenant:member:suspend/resume/remove`
  - owner/admin 授予
- `database/migrations/V048__onboarding_quota_least_privilege.sql`
  - 撤销平台执行角色对普通 `billing.consume_quota` 的执行权限。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner/admin 获得成员状态权限。
- `database/repeatable/R__045_tenant_onboarding.sql`
  - 接受初始邀请前消费 core 成员配额。
- `database/repeatable/R__079_tenant_member_status.sql`
  - `api_tenant.change_member_status`
- `database/repeatable/R__080_onboarding_member_quota.sql`
  - `billing.consume_onboarding_member_quota`
- `database/README.md`：补充成员状态函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
- `server/src/modules/tenant/schemas.js`
  - `POST /api/tenant/tenants/:tid/members/:mid/suspend|resume|remove`
- `server/tests/platform-management.test.js`
  - core 套餐版本配置 members 配额 10。
  - 接受初始邀请后激活检查 ready。
- `server/tests/tenant-rbac.test.js`
  - 岗位与成员部门流程保持通过。

### 前端

- `web-tenant/src/api/rbac.js`
  - `memberStatusAction`
- `web-tenant/src/views/MemberGrants.vue`
  - 成员状态下拉：暂停、恢复、移除。
  - 移除后刷新成员列表。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V048、R__010–R__080 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；82 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 初始所有者配额 | core 套餐 members 限额 10，接受邀请 | 消费成功，激活检查 ready |
| 成员状态接口 | 暂停/恢复/移除 | 状态流转与事件记录正常 |
| 移除占用 | owner 成员移除 | 返回 `OWNER_PROTECTED` |
| 成员页面 | 浏览器查看成员授权页 | 状态操作入口正常渲染 |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 普通成员邀请接受尚未实现，因此邀请新增成员的配额消费未验证。
- 移除成员释放配额的浏览器完整流程未手工点击验证，接口与事务已实现。
- 成员从 removed 重新加入仍需要新邀请流程，不在本批范围。
- 配额耗尽对成员邀请/恢复的阻断提示仍需与邀请页面一起完善。
- 未执行 Flyway CLI 原生 validate/migrate。
