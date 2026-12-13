# 065 平台公告与租户公告

- 日期：2026-12-13
- 实现批次：平台公告、目标租户、阅读记录与租户自主公告
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)
- 关联实现记录：[064 站内通知](064-notifications.md)

## 实现范围

- 平台公告草稿、发布、撤回。
- 平台公告受众：平台成员、全部租户、指定租户。
- 指定租户目标目录。
- 平台成员阅读平台公告并记录已读。
- 租户成员阅读平台公告和本租户公告并记录已读。
- 租户自主公告草稿、发布、撤回。
- 平台端和租户端公告页面。
- 平台公告发布/撤回写入平台审计；租户公告写入组织事件。
- 不包含：公告附件、富文本、定时任务、邮件/短信外发、跨租户阅读统计页面。

## 设计依据与契约选择

- 公告按读取时实时计算受众，不批量生成用户通知。
- 平台公告撤回后立即从普通列表隐藏，历史数据保留。
- 发布时间未到或已过期时不可见。
- 平台公告正文纯文本保存与渲染。
- 指定租户使用 `system.announcement_targets`，发布前至少一个目标。
- 平台阅读记录使用 `context_type=platform`；租户阅读平台公告使用 `context_type=tenant` 并写 tenant_id。
- 租户自主公告使用独立表和成员阅读记录表。
- 租户不能直接访问平台公告表，通过 `system.tenant_visible_platform_announcements` 受控投影读取。
- 当前页面只支持创建草稿、发布、撤回，草稿编辑 API 已实现但前端暂未提供编辑入口。

## 落地内容

### 数据库

- `database/migrations/V066__announcements.sql`
  - `system.announcements`
  - `system.announcement_targets`
  - `system.announcement_receipts`
  - `system.tenant_announcements`
  - `system.tenant_announcement_receipts`
  - 平台/租户公告权限与菜单。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner/admin 初始化公告权限。
- `database/repeatable/R__096_platform_announcements.sql`
- `database/repeatable/R__097_tenant_announcements.sql`

### 后端

- `server/src/modules/announcements/repository.js`
- `server/src/modules/announcements/routes.js`
- `server/src/app.js`
- 平台接口：
  - `GET/POST /api/platform/announcements`
  - `PATCH /api/platform/announcements/:id`
  - `POST /api/platform/announcements/:id/publish`
  - `POST /api/platform/announcements/:id/withdraw`
  - `GET /api/platform/announcement-feed`
  - `POST /api/platform/announcement-feed/:id/read`
- 租户接口：
  - `GET /api/tenant/tenants/:tid/announcements`
  - `POST /api/tenant/tenants/:tid/announcements/:source/:id/read`
  - `GET/POST /api/tenant/tenants/:tid/announcement-admin`
  - `PATCH /api/tenant/tenants/:tid/announcement-admin/:id`
  - `POST /api/tenant/tenants/:tid/announcement-admin/:id/publish`
  - `POST /api/tenant/tenants/:tid/announcement-admin/:id/withdraw`

### 前端

- `web-platform/src/api/announcements.js`
- `web-tenant/src/api/announcements.js`
- `web-platform/src/views/Announcements.vue`
- `web-tenant/src/views/Announcements.vue`
- 平台端和租户端路由及菜单。

### 测试

- `server/tests/announcements.test.js`
  - 平台公告创建、发布、阅读、撤回。
  - 全部租户公告对租户可见。
  - 租户阅读平台公告。
  - 租户自主公告创建、发布、阅读。
  - 撤回后平台公告不再出现在平台 feed。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V066、R__010–R__097 |
| 迁移幂等 | 通过；115 条记录全部 SKIP |
| 后端测试 | 24/24 通过 |
| 平台公告管理与阅读 | 通过 |
| 全部租户公告可见性 | 通过 |
| 租户自主公告 | 通过 |
| 公告撤回 | 通过 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器平台公告页 | 菜单、feed、管理列表正常，无控制台错误 |
| 浏览器租户公告页 | 菜单、公告列表、租户公告管理正常，无控制台错误 |
| Worker 运行 | 已重启并持续运行 |
| 健康检查与两端入口 | 200 |

验证完成后数据库已恢复为干净种子状态，并保留 QQ SMTP 授权码配置。

## 未验证 / 后续

- 公告前端暂未提供草稿编辑入口，更新 API 已实现。
- 未实现定时发布界面和公告附件。
- 未实现跨租户阅读统计页面。
- 未实现公告邮件/短信外发。
- 未实现公告保留期清理。
- 未执行 Flyway CLI 原生 validate/migrate。
