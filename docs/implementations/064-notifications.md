# 064 站内通知

- 日期：2026-12-13
- 实现批次：平台与租户站内通知
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)
- 关联实现记录：[063 Worker 独立凭据与死信告警](063-worker-credentials-and-dead-letter-alerts.md)

## 实现范围

- 新增平台与租户站内通知表。
- 通知仅收件人本人可读取、标记已读和归档。
- 支持未读计数、全部已读、单条已读。
- 支持分页、未读筛选和是否包含归档。
- Outbox 死信自动通知具备 `platform:outbox:list` 权限的平台成员。
- 平台端和租户端顶部铃铛接入通知抽屉和未读数。
- 不包含：公告、租户自主公告、通知邮件/短信外发、通知清理任务。

## 设计依据与契约选择

- 平台通知按 `platform.members` 收件人隔离；租户通知按 `tenant.members` 和租户隔离。
- 通知使用 `(归属键, recipient_member_id, event_key)` 唯一约束实现业务幂等。
- 管理员不能因为管理权限读取其他成员的私人通知。
- 通知正文使用纯文本渲染，不使用 `v-html`。
- 未读计数实时查询，不维护冗余计数。
- 归档同时标记已读，已归档通知默认不出现在列表。
- Outbox 死信通知的事件键包含 `event_id` 和尝试次数，避免同一事件重复通知，同时允许重放后再次死信产生新通知。
- 通知 action_type 使用白名单，当前支持跳转 Outbox 页面。

## 落地内容

### 数据库

- `database/migrations/V064__notifications.sql`
  - `system.platform_notifications`
  - `system.tenant_notifications`
  - `system.create_platform_notification`
  - `system.create_tenant_notification`
  - `system.notify_outbox_dead`
- `database/migrations/V065__notification_owner_policies.sql`
  - db_owner 通知写入策略。
- `database/repeatable/R__091_outbox_functions.sql`
  - 死信和过期租约进入 dead 时创建平台通知。
- `database/repeatable/R__094_platform_notifications.sql`
  - 平台通知列表、未读计数、已读、全部已读、归档。
- `database/repeatable/R__095_tenant_notifications.sql`
  - 租户通知列表、未读计数、已读、全部已读、归档。

### 后端

- `server/src/modules/notifications/repository.js`
- `server/src/modules/notifications/routes.js`
- `server/src/app.js`
  - 注册通知路由。
- 接口：
  - `GET /api/platform/notifications`
  - `GET /api/platform/notifications/unread-count`
  - `POST /api/platform/notifications/:id/read`
  - `POST /api/platform/notifications/read-all`
  - `POST /api/platform/notifications/:id/archive`
  - `GET /api/tenant/tenants/:tid/notifications`
  - `GET /api/tenant/tenants/:tid/notifications/unread-count`
  - `POST /api/tenant/tenants/:tid/notifications/:id/read`
  - `POST /api/tenant/tenants/:tid/notifications/read-all`
  - `POST /api/tenant/tenants/:tid/notifications/:id/archive`

### 前端

- `web-platform/src/api/notifications.js`
- `web-tenant/src/api/notifications.js`
- `web-platform/src/components/NotificationDrawer.vue`
- `web-tenant/src/components/NotificationDrawer.vue`
- `web-platform/src/layouts/AppLayout.vue`
  - 铃铛未读角标
  - 60 秒未读数刷新
  - 通知抽屉
- `web-tenant/src/layouts/AppLayout.vue`
  - 相同通知入口。

### 测试

- `server/tests/notifications.test.js`
  - 平台通知创建、未读计数、列表、已读、归档。
  - 租户通知创建、未读计数、列表、已读、归档。
- `server/tests/outbox.test.js`
  - 死信生成平台通知。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V065、R__010–R__095 |
| 迁移幂等 | 通过；112 条记录全部 SKIP |
| 后端测试 | 23/23 通过 |
| 平台通知接口 | 通过 |
| 租户通知接口 | 通过 |
| 通知本人隔离 | 通过 |
| Outbox 死信通知 | 通过 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器平台通知 | 铃铛角标、抽屉、已读/归档入口正常 |
| 浏览器租户通知 | 铃铛角标、抽屉正常 |
| Worker 运行 | 已重启并持续运行 |
| 健康检查与两端入口 | 200 |

验证完成后数据库已恢复为干净种子状态，并保留 QQ SMTP 授权码配置。

## 未验证 / 后续

- 公告与租户自主公告未实现。
- 通知未接邮件/短信外发。
- 未实现通知保留期清理和归档恢复。
- 未实现通知未读角标 WebSocket/SSE 推送，当前使用轮询。
- 未执行 Flyway CLI 原生 validate/migrate。
