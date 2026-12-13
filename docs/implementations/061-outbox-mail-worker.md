# 061 Outbox 异步邮件 Worker

- 日期：2026-12-13
- 实现批次：Outbox + 独立邮件 Worker
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)
- 关联实现记录：[060 邀请邮件重发、限流与发送记录](060-invitation-mail-resend.md)

## 实现范围

- 新增 `system.outbox_events`、`system.outbox_attempts`。
- 邀请邮件改为入队后由独立 Worker 发送。
- 队列入队、领取、完成、重试、过期回收。
- 失败退避重试与最大尝试次数。
- Worker 发送前校验邀请令牌仍为当前令牌。
- 邀请令牌在 Outbox payload 中使用 AES-256-GCM 加密，不保存明文。
- 邮件发送记录和限流继续复用。
- 租户端邀请结果显示“已加入发送队列”。

不包含：独立 Worker 数据库角色/服务凭据、队列运维页面、人工重放接口、退信处理。

## 架构

```text
租户创建/重发邀请
  → 生成邀请令牌
  → 检查邮件配置可用
  → 加密邀请令牌
  → 写 system.outbox_events
  → 返回邀请链接兜底

Worker
  → 回收过期租约
  → SKIP LOCKED 领取事件
  → 校验邀请令牌仍有效
  → 解密令牌
  → SMTP 发送
  → 记录 mail_send_logs
  → 成功/重试/死信
```

## 安全设计

- Outbox payload 不保存邀请令牌明文，只保存 AES-GCM 密文和令牌摘要。
- Worker 发送前调用 `system.validate_invitation_token`，校验：
  - 邀请为 pending；
  - 令牌摘要仍匹配；
  - 未过期；
  - 租户 active；
  - 目标账号 active/pending。
- 重发邀请会轮换令牌，旧队列事件校验失败后进入死信，不会发送旧链接。
- Worker 不通过 HTTP 暴露领取/完成函数。
- 当前 Worker 使用 `platform_api` 连接池；独立 Worker 服务凭据与拆分数据库角色仍待后续硬化。

## 数据库

- `database/migrations/V060__outbox_events.sql`
  - `system.outbox_events`
  - `system.outbox_attempts`
  - db_owner 邀请引导读取策略。
- `database/repeatable/R__091_outbox_functions.sql`
  - `system.enqueue_event`
  - `system.claim_outbox_events`
  - `system.complete_outbox_event`
  - `system.recover_expired_outbox_events`
  - `system.validate_invitation_token`

## 后端

- `server/src/modules/outbox/repository.js`
- `server/src/worker.js`
  - 领取、处理、重试、回收循环。
- `server/src/modules/mail/service.js`
  - `queueTenantInvitation`
  - `isReady`
- `server/src/modules/tenant/routes.js`
  - 创建/重发邀请改为入队。
  - 返回 `email_queued`、`email_sent`、`email_reason`。
- `server/package.json`
  - `npm run worker`
- 根 `package.json`
  - `npm run worker`

## 前端

- `web-tenant/src/views/MemberGrants.vue`
  - 邮件已入队时展示“邀请邮件已加入发送队列”。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V060、R__010–R__091 |
| 迁移幂等 | 通过；104 条记录全部 SKIP |
| 后端测试 | 21/21 通过 |
| Outbox 入队 | 通过 |
| Outbox 领取 | 通过 |
| 成功完成 | 状态 succeeded |
| 重试完成 | 状态 pending，可用时间退避 |
| 达到最大尝试 | 状态 dead |
| 过期租约回收 | 状态 pending |
| 邮件队列入队 | 通过，生成 `email.tenant_invitation` 事件 |
| Worker 启动 | 输出 `outbox worker started` |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |

## 未验证 / 后续

- 未在最终数据库重置后使用真实 QQ 授权码验证 Worker 真实发送；需重新配置授权码后验证。
- 未实现独立 Worker 服务凭据或独立数据库登录角色。
- 未实现队列运维页面、人工重放、死信告警。
- 未实现退信处理和供应商幂等键传递。
- 同步测试邮件仍由 API 直接发送，不走队列。
- 未执行 Flyway CLI 原生 validate/migrate。
