# 053 P0 普通成员邀请与邀请配额

- 日期：2026-12-13
- 实现批次：P0 第 3 步，普通成员邀请签发、撤销、接受与成员配额消费
- 关联设计文档：[04 租户与组织](../04-tenant-organization-design-final.md)、[05 产品订阅 V1.1](../05-product-subscription-design-final-v1.1.md)、[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)
- 关联实现记录：[050 成员配额与状态](050-member-quota-and-status.md)、[052 MFA 与近期认证](052-mfa-webauthn.md)

## 实现范围

本批实现：

- 租户成员邀请签发、列表、撤销。
- 邀请链接接受与成员激活。
- 接受邀请时消费 core `members` 配额。
- 被移除成员通过新邀请重新加入。
- 默认分配 `tenant_member` 最小角色。
- 邀请、接受事件写入 `tenant.organization_events`。
- 租户端成员授权页邀请入口、邀请列表和邀请链接复制。
- 租户端登录页识别 `?invite=` 链接，登录后自动接受邀请。

不包含：邮件发送、账号自助开户、邀请邮件模板、邀请重发计时、审计页面读取组织事件、所有者交接。

## 设计依据与契约选择

- 文档 04：邀请绑定已有全局账号，不按邮箱字符串临时绑定；普通邀请只允许 active 租户；接受、成员激活、部门校验与事件同事务完成；普通邀请不自动授予管理员。
- 文档 05：接受邀请或恢复 removed 成员时增加 core `members` 用量；移除成员时释放。
- 文档 06：邀请签发、列表、撤销使用独立权限 `tenant:invitation:create/list/revoke`，仅 owner/admin 默认拥有。
- 默认最小角色选择 `tenant_member`，不自动授予 `tenant_admin` 或 `tenant_owner`。
- 邀请令牌由 Node 生成 32 随机字节，数据库只保存 SHA-256 摘要；因邮件服务尚未实现，邀请链接由发起人复制后线下发送。
- 邀请有效期固定 24 小时。
- 邀请接受入口在无租户上下文时，通过事务局部 GUC 只允许读取/更新目标账号自己的邀请；找到邀请后再设置目标租户上下文。
- `suspended` 成员不能被邀请绕过，返回 `MEMBER_SUSPENDED`；已 active 成员返回 `ALREADY_MEMBER`。

## 落地内容

### 数据库

- `database/migrations/V051__tenant_organization_events.sql`
  - `tenant.organization_events`
  - 租户隔离 RLS、平台只读策略、索引与授权。
- `database/migrations/V052__tenant_invitation_permissions.sql`
  - `tenant:invitation:list/create/revoke`
  - 现有 owner/admin 角色授权。
- `database/migrations/V053__tenant_invitation_accept_policy.sql`
  - 无租户上下文时按 `app.invitation_target_user_id` 限定目标账号邀请。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner/admin 初始化邀请权限。
- `database/repeatable/R__082_tenant_invitation_functions.sql`
  - `tenant.record_organization_event`
  - `api_tenant.create_invitation`
  - `api_tenant.list_invitations`
  - `api_tenant.revoke_invitation`
- `database/repeatable/R__083_tenant_invitation_accept.sql`
  - `billing.consume_invitation_member_quota`
  - `api_auth.accept_tenant_invitation`
- `database/scripts/seed-dev.mjs`
  - 增加 `devmember` 开发账号。
  - 为 `dev-tenant` 创建 core 套餐版本、core 订阅、成员配额和初始用量。
- `database/README.md`
  - 邀请与接受函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
  - `listInvitations`、`createInvitation`、`revokeInvitation`
- `server/src/modules/tenant/routes.js`
  - `GET /api/tenant/tenants/:tid/invitations`
  - `POST /api/tenant/tenants/:tid/invitations`
  - `DELETE /api/tenant/tenants/:tid/invitations/:iid`
- `server/src/modules/tenant/schemas.js`
  - 邀请请求、分页与状态校验。
- `server/src/modules/auth/repository.js`
  - `acceptTenantInvitation`
- `server/src/modules/auth/service.js`
  - 邀请接受服务。
- `server/src/modules/auth/routes.js`
  - `POST /api/auth/tenant-invitations/accept`
- `server/src/modules/auth/schemas.js`
  - 邀请令牌请求体。
- `server/src/shared/errors.js`
  - `TARGET_NOT_FOUND`、`TARGET_INACTIVE`、`ALREADY_MEMBER`、`MEMBER_SUSPENDED`。
- `server/tests/tenant-invitation.test.js`
  - 签发、列表、撤销、接受、重复接受、默认角色、配额、组织事件、暂停成员阻断。

### 前端

- `web-tenant/src/api/tenant.js`
  - 邀请列表、签发、撤销。
- `web-tenant/src/api/auth.js`
  - 邀请接受。
- `web-tenant/src/views/MemberGrants.vue`
  - “邀请成员”入口。
  - 邀请列表、状态筛选、撤销。
  - 邀请链接结果对话框与复制。
- `web-tenant/src/views/Login.vue`
  - 识别 `?invite=`。
  - 登录或 MFA 完成后自动接受邀请并切换到目标租户。
- `web-tenant/src/router/index.js`
  - 登录链接携带 invite 时允许已登录用户进入登录页处理邀请。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V053、R__010–R__083 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；90 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；devadmin、devmember、core 订阅与成员配额就绪 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；14/14，无跳过 |
| 邀请签发 | 成员授权页邀请 devmember | 成功，返回一次性邀请链接 |
| 邀请撤销 | 撤销 pending 邀请后再接受 | 接受返回 409 `INVITATION_UNAVAILABLE` |
| 邀请接受 | devmember 通过邀请链接登录 | 成功加入 dev-tenant |
| 默认角色 | 接受后查询成员角色 | 仅 `tenant_member` |
| 邀请配额 | 接受前后查询 quota_usage | members 用量 +1 |
| 重复接受 | 同一令牌再次接受 | 409 `INVITATION_UNAVAILABLE` |
| 邀请绕过暂停 | suspended 成员再次邀请 | 409 `MEMBER_SUSPENDED` |
| 组织事件 | 接受后查询 organization_events | 存在 `invitation.create`、`invitation.accept` |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 浏览器邀请入口 | 租户端成员授权页 | 邀请对话框、邀请列表、链接复制正常 |
| 浏览器邀请接受 | 打开邀请链接登录 devmember | 提示“已加入租户「开发租户」” |
| 健康检查 | `/health/live`、`/health/ready` | 200 |
| 前端入口 | `5173`、`5174` | 200 |

验证完成后数据库已恢复为干净种子状态；devmember 账号保留，但未加入租户，邀请与配额用量恢复为初始状态。

## 未验证 / 后续

- 未实现邮件发送，邀请链接需要发起人线下复制发送。
- 未实现邀请重发、过期提醒和通知。
- 未实现被邀请账号不存在时的受控开户流程；当前只允许邀请已有全局账号。
- 未实现租户审计页面读取 `organization_events`；事件已写入。
- 邀请接受后默认角色固定为 `tenant_member`，尚未提供租户级默认角色配置。
- 未验证高并发重复接受同一邀请；已通过行锁与状态检查避免正常并发重复消费。
- 未执行 Flyway CLI 原生 validate/migrate。
