# 066 公告收尾：编辑、定时、过期与阅读统计

- 日期：2026-12-13
- 实现批次：公告能力补全
- 关联实现记录：[065 平台公告与租户公告](065-announcements.md)

## 实现范围

- 平台公告草稿编辑。
- 租户公告草稿编辑。
- 前端支持设置发布时间和过期时间。
- 发布时校验过期时间，禁止发布已过期公告。
- 指定租户 ID 在写入前统一校验，避免部分写入和无效目标。
- 平台公告阅读统计接口和页面。
- 租户阅读统计按租户聚合，不暴露个人阅读记录。
- 公告统计显示平台阅读人数、租户阅读人数和租户维度成员/已读数量。

## 设计依据与契约选择

- 已发布公告正文不可修改，仅草稿可编辑。
- 发布时间未到、过期或撤回时公告不可见。
- 发布已过期公告返回 `INVALID_ARGUMENT`。
- 指定租户必须是 active 租户，重复或无效 ID 拒绝。
- 平台跨租户阅读统计使用 db_owner 聚合辅助函数，只返回租户维度计数，不向平台输出个人阅读明细。
- 前端不提供附件、富文本或 HTML 渲染，正文保持纯文本。

## 落地内容

### 数据库

- `database/repeatable/R__096_platform_announcements.sql`
  - 创建/更新前统一校验目标租户。
  - 发布时检查过期时间。
- `database/repeatable/R__097_tenant_announcements.sql`
  - 更新时检查发布时间/过期时间关系。
  - 发布时检查过期时间。
- `database/repeatable/R__098_announcement_stats.sql`
  - `system.announcement_tenant_read_stats`
  - `api_platform.get_announcement_stats`

### 后端

- `server/src/modules/announcements/repository.js`
  - `statsPlatform`
- `server/src/modules/announcements/routes.js`
  - `GET /api/platform/announcements/:id/stats`

### 前端

- `web-platform/src/api/announcements.js`
  - `getAnnouncementStats`
- `web-platform/src/views/Announcements.vue`
  - 草稿编辑
  - 发布时间/过期时间
  - 阅读统计抽屉
- `web-tenant/src/views/Announcements.vue`
  - 草稿编辑
  - 发布时间/过期时间

### 测试

- `server/tests/announcements.test.js`
  - 平台公告草稿编辑和版本递增。
  - 编辑后发布。
  - 全部租户公告阅读统计。
  - 无效目标租户拒绝。
  - 定时公告发布后暂不可见。
  - 已过期公告禁止发布。
  - 平台公告撤回。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V066、R__010–R__098 |
| 迁移幂等 | 通过；116 条记录全部 SKIP |
| 后端测试 | 24/24 通过 |
| 平台公告草稿编辑 | 通过 |
| 租户公告草稿编辑 | 前端入口与构建通过 |
| 指定租户校验 | 通过 |
| 定时公告 | 发布后未到时间不可见 |
| 过期公告发布 | 返回 `INVALID_ARGUMENT` |
| 公告阅读统计 | 平台/租户阅读人数与租户明细通过 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器平台公告页 | 新建、编辑、发布、统计抽屉正常 |
| 浏览器租户公告页 | 页面正常 |
| Worker 运行 | 已重启并持续运行 |
| 健康检查与两端入口 | 200 |

验证完成后数据库已恢复为干净种子状态，并保留 QQ SMTP 授权码配置。

## 未验证 / 后续

- 未实现公告附件和富文本，按设计保持纯文本。
- 未实现公告邮件/短信外发。
- 未实现公告保留期清理。
- 未实现公告阅读明细导出。
- 未执行 Flyway CLI 原生 validate/migrate。
