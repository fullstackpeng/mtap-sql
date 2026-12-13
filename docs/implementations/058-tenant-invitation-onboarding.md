# 058 租户邀请受控开户（无邮件）

- 日期：2026-12-13
- 实现批次：P0 收尾后的能力补全，租户邀请时创建待激活全局账号
- 关联设计文档：[02 统一认证](../02-auth-design-final.md)、[04 租户与组织](../04-tenant-organization-design-final.md)
- 关联实现记录：[053 普通成员邀请](053-tenant-invitations.md)

## 实现范围

- 租户管理员邀请不存在的用户名时，可选择创建待激活全局账号。
- 待激活账号没有密码，不能登录。
- 邀请链接同时作为开户激活链接。
- 被邀请人打开链接后设置显示名称和密码，账号激活并加入租户。
- 账号仍是全局账号，不是租户私有账号。
- 继续消费 core `members` 配额并分配默认 `tenant_member` 角色。
- 暂不发送邮件，链接由邀请人复制后线下发送。

不包含：邮箱验证、邮件发送、账号找回、邀请重发邮件、待激活账号自动过期清理。

## 设计依据与契约选择

- 租户不直接设置全局账号密码，只发起待激活账号；凭证由被邀请人本人设置。
- 待激活账号沿用 `auth.users.status='pending'`，`begin_login` 只允许 active 账号，因此在激活前无法登录。
- 邀请令牌仍由 Node 生成，数据库只保存 SHA-256 摘要；`auth.account_onboardings` 只保存邀请关联和摘要。
- 同一待激活账号再次被邀请时，新邀请会 supersede 旧 onboarding 记录，旧链接失效。
- 邮箱输入暂不支持自动开户：没有邮件服务时无法验证邮箱归属，返回 `ONBOARDING_REQUIRES_USERNAME`。
- 开户完成和邀请接受在同一个数据库事务内完成；邀请、配额、成员、默认角色和开户记录要么全部成功，要么全部回滚。
- 被邀请人激活后可自动登录；如果自动登录失败，可跳转登录页使用新密码登录。

## 落地内容

### 数据库

- `database/migrations/V056__tenant_invitation_onboarding.sql`
  - `auth.account_onboardings`
  - `tenant:invitation:onboard` 权限
  - owner/admin 授权
  - 删除旧版 6 参数 `create_invitation` 签名。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner/admin 初始化开户权限。
- `database/repeatable/R__082_tenant_invitation_functions.sql`
  - `create_invitation` 增加 `p_allow_onboarding`。
  - 不存在账号时可创建待激活账号。
  - 待激活账号登记 onboarding。
- `database/repeatable/R__083_tenant_invitation_accept.sql`
  - 提取 `tenant.consume_member_invitation`。
  - 普通邀请接受与开户完成共用邀请消费逻辑。
- `database/repeatable/R__088_auth_account_onboarding.sql`
  - `auth.create_pending_account`
  - `auth.register_account_onboarding`
  - `tenant.set_onboarding_member_name`
  - `api_auth.complete_account_onboarding`
- `database/README.md`
  - 更新邀请与开户函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
  - 邀请签发传递 `allow_onboarding`。
- `server/src/modules/tenant/schemas.js`
  - 邀请请求支持 `allow_onboarding`。
- `server/src/modules/auth/repository.js`
  - `completeAccountOnboarding`
- `server/src/modules/auth/service.js`
  - Argon2id 生成密码哈希并完成开户。
- `server/src/modules/auth/routes.js`
  - `POST /api/auth/onboarding/complete`
- `server/src/modules/auth/schemas.js`
  - 开户请求体校验。
- `server/src/shared/errors.js`
  - `ONBOARDING_REQUIRED`
  - `ONBOARDING_REQUIRES_USERNAME`
  - `ONBOARDING_UNAVAILABLE`

### 前端

- `web-tenant/src/api/auth.js`
  - `completeOnboarding`
- `web-tenant/src/views/Onboarding.vue`（新增）
  - 显示名称、密码、确认密码
  - 激活后自动登录
- `web-tenant/src/router/index.js`
  - 公共 `/onboarding` 路由。
- `web-tenant/src/views/Login.vue`
  - 支持 `?username=` 预填账号。
- `web-tenant/src/views/MemberGrants.vue`
  - 邀请对话框增加“账号不存在时创建待激活全局账号”。
  - 待激活账号的邀请链接指向 `/onboarding?token=...`。
  - 结果提示待激活状态。

### 测试

- `server/tests/tenant-onboarding.test.js`（新增）
  - 邮箱输入拒绝自动开户。
  - 未开启开户时不存在账号返回 `TARGET_NOT_FOUND`。
  - 开启开户后创建 pending 账号。
  - pending 账号不能登录。
  - 完成开户后账号 active、密码写入、成员 active、默认角色、邀请 accepted、onboarding completed。
  - 重复使用令牌返回 `ONBOARDING_UNAVAILABLE`。
  - 激活后可以正常登录并读取成员身份。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V056、R__010–R__088 |
| 迁移幂等 | 通过 |
| 后端契约测试 | 19/19 通过 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器邀请待激活账号 | 成功创建，提示需要设置密码 |
| 浏览器开户页面 | 设置密码后激活成功，自动加入开发租户 |
| 激活后工作台 | 新成员以 `tenant_member` 身份进入工作台 |
| 健康检查与两端入口 | 200 |

## 未验证 / 后续

- 没有邮件服务，未验证邮箱归属；邀请链接本身是激活凭证，需邀请人安全传递。
- 待激活账号过期后不会自动清理，需要后续任务清理或被新邀请 supersede。
- 不支持邮箱自动开户；接入邮件服务后可改为“发送验证邮件 + 被邀请人设置密码”。
- 未实现邀请重发邮件、邮件模板、发送失败补偿。
- 未执行 Flyway CLI 原生 validate/migrate。
