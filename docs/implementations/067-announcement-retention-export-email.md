# 067 公告保留期清理、阅读导出与邮件外发

- 日期：2026-12-13
- 实现批次：公告保留期、阅读明细导出、公告邮件外发
- 关联实现记录：[066 公告收尾](066-announcement-completion.md)

## 实现范围

- 公告保留期清理。
- Worker 每日自动清理。
- 平台管理员手动触发清理。
- 平台公告阅读明细导出。
- 租户公告阅读明细导出。
- 平台公告邮件外发。
- 租户公告邮件外发。
- 导出权限、外发权限与审计事件。

不包含：短信外发、公告附件、富文本、导出文件持久化、异步文件任务。

## 设计依据与契约选择

- 撤回公告或过期公告保留 365 天后清理。
- 永久公告（无过期时间）不自动清理。
- 清理平台公告和租户公告及对应阅读记录；外键级联处理目标租户和阅读记录。
- Worker 每 24 小时执行一次清理，平台管理员可手动触发。
- 阅读明细导出为 JSON 数据，由前端生成 CSV 下载；当前规模可接受，后续数据量增大再改为异步文件任务。
- 平台导出包含平台上下文和租户上下文；租户导出只包含本租户公告。
- 公告邮件通过 Outbox + Worker 异步发送。
- 公告邮件按当前受众和已验证邮箱解析收件人；重复点击不会重复入队。
- 邮件只发送标题、正文摘要和公告页面链接，不包含令牌或敏感数据。
- 短信未实现，需要供应商账号、签名和模板审核。

## 落地内容

### 数据库

- `database/migrations/V067__announcement_export_cleanup_permissions.sql`
  - `platform:announcement:export`
  - `platform:announcement:cleanup`
  - `tenant:announcement:export`
- `database/migrations/V068__tenant_announcement_owner_policies.sql`
  - db_owner 清理租户公告的 RLS 策略。
- `database/migrations/V069__announcement_email_permissions.sql`
  - `platform:announcement:send_email`
  - `tenant:announcement:send_email`
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化导出与邮件权限。
- `database/repeatable/R__099_announcement_retention_export.sql`
  - `system.cleanup_announcements`
  - `system.announcement_read_details`
  - `api_platform.export_announcement_reads`
  - `api_platform.cleanup_announcements`
  - `api_tenant.export_tenant_announcement_reads`
- `database/repeatable/R__100_announcement_email.sql`
  - `system.enqueue_announcement_email_jobs`
  - `system.validate_announcement_email`
  - `api_platform.send_announcement_email`
  - `api_tenant.send_tenant_announcement_email`

### 后端

- `server/src/modules/announcements/repository.js`
  - 导出、清理、发送邮件。
- `server/src/modules/announcements/routes.js`
  - `GET /api/platform/announcements/:id/read-details`
  - `POST /api/platform/announcements/cleanup`
  - `POST /api/platform/announcements/:id/send-email`
  - `GET /api/tenant/tenants/:tid/announcement-admin/:id/read-details`
  - `POST /api/tenant/tenants/:tid/announcement-admin/:id/send-email`
- `server/src/modules/outbox/repository.js`
  - `validateAnnouncementEmail`
- `server/src/modules/mail/templates.js`
  - 公告邮件模板。
- `server/src/modules/mail/service.js`
  - `sendAnnouncementEmail`
- `server/src/worker.js`
  - 领取 `email.announcement` 事件。
  - 每日清理公告。

### 前端

- `web-platform/src/api/announcements.js`
  - 导出、清理、发送邮件。
- `web-tenant/src/api/announcements.js`
  - 导出、发送邮件。
- `web-platform/src/views/Announcements.vue`
  - 导出阅读 CSV。
  - 清理过期公告。
  - 发送公告邮件。
- `web-tenant/src/views/Announcements.vue`
  - 导出阅读 CSV。
  - 发送公告邮件。

### 测试

- `server/tests/announcements.test.js`
  - 平台公告阅读明细导出。
  - 租户公告阅读明细导出。
  - 超保留期平台/租户公告清理。
  - 公告邮件入队（事务回滚，不实际发信）。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V069、R__010–R__100 |
| 迁移幂等 | 通过；121 条记录全部 SKIP |
| 后端测试 | 24/24 通过 |
| 保留期清理 | 平台和租户公告均删除 |
| 阅读明细导出 | 平台/租户数据通过 |
| 公告邮件入队 | 通过，不实际发信 |
| Worker 清理 | 启动时执行清理并输出结果 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 健康检查与两端入口 | 200 |

验证完成后数据库已恢复为干净种子状态，并保留 QQ SMTP 授权码配置。

## 仍待处理

- **附件和富文本未实现**：需要先完成文件模块、对象存储、病毒扫描和配额；富文本建议只做安全 Markdown。
- **短信外发未实现**：需要短信服务商账号、签名、模板审核和手机号验证。
- 阅读明细导出为同步 JSON + 前端 CSV；大数据量时应改为异步文件任务。
- 公告邮件批量发送受现有邮件限流影响，大租户会经历排队重试。
- 未实现公告邮件发送统计页面。
- 未执行 Flyway CLI 原生 validate/migrate。
