# 060 邀请邮件重发、限流与发送记录

- 日期：2026-12-13
- 实现批次：邮件可靠性第一阶段
- 关联实现记录：[059 邮件服务与数据库配置](059-mail-settings.md)

## 实现范围

- 租户邀请支持邮件重发。
- 重发轮换邀请令牌与开户令牌，旧链接失效。
- 邀请邮件发送记录入库。
- 租户与收件人级发送频率限制。
- 租户端邀请列表增加“重发”操作。
- 发送失败仍保留复制链接兜底。

不包含：Outbox Worker、自动重试、退信处理、邮件模板管理、邮件发送统计页面。

## 设计依据与契约选择

- 重发使用新令牌，不重复发送旧令牌，降低链接泄露风险。
- 重发只允许 pending 且未过期邀请；已过期邀请先标记 expired。
- 待激活账号重发时同步轮换 `auth.account_onboardings` 令牌。
- 邮件限流优先保护租户和收件人：
  - 同一租户 10 分钟最多 20 次非 skipped 发送；
  - 同一收件人 1 小时最多 5 次非 skipped 发送。
- skipped 记录用于展示失败原因，不占用限流额度。
- 发送记录不保存令牌、授权码或邮件正文。

## 落地内容

### 数据库

- `database/migrations/V059__mail_send_logs.sql`
  - `system.mail_send_logs`
  - `system.allow_mail_send`
  - `system.record_mail_send`
- `database/repeatable/R__090_tenant_invitation_resend.sql`
  - `auth.rotate_account_onboarding_token`
  - `api_tenant.resend_invitation`

### 后端

- `server/src/modules/mail/repository.js`
  - 允许发送检查与发送记录。
- `server/src/modules/mail/service.js`
  - 邀请邮件发送前限流。
  - 发送成功/失败/跳过写入记录。
- `server/src/modules/tenant/repository.js`
  - `resendInvitation`
- `server/src/modules/tenant/routes.js`
  - `POST /api/tenant/tenants/:tid/invitations/:iid/resend`
  - 创建邀请和重发邀请均返回 `email_sent`、`email_reason`。

### 前端

- `web-tenant/src/api/tenant.js`
  - `resendInvitation`
- `web-tenant/src/views/MemberGrants.vue`
  - pending 邀请增加“重发”按钮。
  - 重发后复用邀请结果对话框展示新链接和邮件状态。

### 测试

- `server/tests/tenant-invitation.test.js`
  - 重发返回新令牌。
  - 重发后旧邀请状态仍受撤销流程控制。
  - 组织事件包含 `invitation.resend`。
- `server/tests/mail-settings.test.js`
  - 租户级限流。
  - 收件人级限流。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V059、R__010–R__090 |
| 迁移幂等 | 通过；102 条记录全部 SKIP |
| 后端测试 | 20/20 通过 |
| 邀请重发 | 通过，返回新令牌 |
| 重发事件 | 通过 |
| 租户邮件限流 | `TENANT_RATE_LIMITED` |
| 收件人邮件限流 | `RECIPIENT_RATE_LIMITED` |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |

## 未验证 / 后续

- 尚未验证浏览器“重发”按钮与真实 QQ 邮件重发；接口与构建已通过。
- 同步发送仍可能增加接口耗时。
- 未实现 Outbox、自动重试、退信处理。
- 未实现邮件发送记录查询页面。
- 未实现可配置限流阈值。
- 未执行 Flyway CLI 原生 validate/migrate。
