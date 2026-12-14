# 070 安全 Markdown、异步导出、邮件统计与附件预览

- 日期：2026-12-14
- 实现批次：公告正文安全 Markdown、阅读明细异步导出、邮件发送统计、附件在线预览
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md) 7.5/7.6/7.7、[09 前端设计](../09-frontend-design-final.md)
- 关联实现记录：[067 公告保留期](067-announcement-retention-export-email.md)、[069 公告与附件](069-announcement-ux-and-file-attachments.md)

## 实现范围

- 公告正文支持安全 Markdown 子集：标题、列表、引用、粗体、斜体、删除线、行内代码、代码块、分隔线、http(s)/mailto 链接。
- 服务端在写入前移除原始 HTML 标签并过滤不安全链接目标；数据库只保存 Markdown 源码，不保存 HTML。
- 前端渲染器先整体转义 HTML 再解析子集，不使用 `v-html` 直接输出用户原文；编辑器提供实时预览。
- 公告阅读明细改为异步导出：创建导出任务 → Outbox → Worker 生成 CSV → 使用文件存储登记 → 前端轮询并下载。
- 平台/租户公告新增邮件发送统计：按 Outbox 事件聚合待发送、发送中、已发送、失败数量，收件地址脱敏。
- 附件支持在线预览：图片、PDF、文本/Markdown/CSV；Office 等格式提示下载。
- 存储对象读写逻辑抽取为 `object-store`，供上传服务和 Worker 复用。

不包含：短信、富文本 HTML、Office 在线预览、导出任务自动清理、导出完成站内通知、真实 S3 联调。

## 设计依据与契约选择

- Markdown 子集不引入外部渲染依赖；前端渲染器对原始文本先转义，再识别受限语法，避免 HTML/脚本注入。
- 服务端 `sanitizeAnnouncementMarkdown` 移除 `<tag>` 形式原始 HTML，链接仅允许 `http://`、`https://`、`mailto:`，其余目标替换为 `#`。
- 邮件模板发送 Markdown 的纯文本投影，避免把 Markdown 标记原样发到邮件。
- 异步导出沿用阶段七 Outbox + 独立 Worker，不引入消息中间件：
  - `system.export_jobs` 保存任务状态与文件引用。
  - 任务创建与 Outbox 入队在同一数据库事务内完成。
  - Worker 使用 `worker_api` 领取 `announcement.export` 事件，读取阅读明细、生成 CSV、写入默认存储，并登记为平台/租户文件。
  - 任务状态 `queued → processing → ready/failed`；Worker 失败时回写失败原因并按 Outbox 退避重试。
  - CSV 使用 UTF-8 BOM 与 CRLF，包含公式注入防护（以 `= + - @` 开头的单元格加前置单引号）。
- 邮件统计只聚合 Outbox 元数据，不保存 SMTP 响应；收件人仅返回掩码，错误只返回错误码。
- 附件预览通过已授权下载接口获取 Blob：图片与 PDF 使用对象 URL，文本直接读取；关闭弹窗时释放 URL。
- **RLS 注意**：`FORCE ROW LEVEL SECURITY` 同样约束表所有者。Worker 通过 `db_owner` 函数读写任务、租户文件与租户附件，因此新增限定 `TO db_owner` 的放行策略，而不是放宽业务策略。

## 落地内容

### 数据库

- `database/migrations/V073__announcement_export_jobs.sql`
  - `system.export_jobs`、状态约束、所有者/租户 RLS 与索引。
- `database/migrations/V074__export_worker_owner_policies.sql`
  - `export_jobs`、`tenant_files`、`tenant_announcement_files` 的 `db_owner` RLS 策略。
- `database/repeatable/R__102_async_exports.sql`
  - `api_platform.create_announcement_export`
  - `api_platform.get_announcement_export`
  - `api_tenant.create_tenant_announcement_export`
  - `api_tenant.get_tenant_announcement_export`
  - `system.get_export_job` / `start_export_job` / `fail_export_job` / `finish_export_job`
  - `system.tenant_announcement_read_details`
  - Worker 所需的 `enqueue_event`、阅读明细与任务函数授权。
- `database/repeatable/R__103_announcement_email_stats.sql`
  - `system.announcement_email_stats`
  - `api_platform.get_announcement_email_stats`
  - `api_tenant.get_tenant_announcement_email_stats`

### 后端

- `server/src/shared/markdown.js`：Markdown 落库前过滤与邮件纯文本投影。
- `server/src/modules/announcements/routes.js`：创建/更新公告时统一过滤正文；新增导出与邮件统计路由。
- `server/src/modules/announcements/repository.js`：导出任务、任务查询、邮件统计。
- `server/src/modules/files/object-store.js`：存储解析、对象键、写入、读取、删除、连通性测试（从文件服务抽取）。
- `server/src/modules/files/service.js`：改用 `object-store`；上传/下载行为保持不变。
- `server/src/modules/exports/repository.js`：导出任务 Worker SQL。
- `server/src/modules/exports/worker.js`：CSV 生成、对象写入、任务完成/失败、失败对象清理。
- `server/src/worker.js`：领取并处理 `announcement.export` 事件。
- `server/src/modules/mail/templates.js`：公告邮件按 Markdown 纯文本投影。

新增接口：

- `POST /api/platform/announcements/:id/exports`
- `GET /api/platform/announcement-exports/:jobId`
- `GET /api/platform/announcements/:id/email-stats`
- `POST /api/tenant/tenants/:tid/announcement-admin/:id/exports`
- `GET /api/tenant/tenants/:tid/announcement-exports/:jobId`
- `GET /api/tenant/tenants/:tid/announcement-admin/:id/email-stats`

### 前端

- `web-platform/src/utils/markdown.js`、`web-tenant/src/utils/markdown.js`：转义优先的安全渲染器。
- `web-platform/src/views/Announcements.vue`、`web-tenant/src/views/Announcements.vue`：
  - Markdown 编辑提示与实时预览。
  - 公告正文按 Markdown 渲染。
  - 导出按钮改为提交异步任务、轮询状态并下载。
  - 新增“邮件统计”抽屉。
  - 附件新增“预览”入口与图片/PDF/文本预览弹窗。
- `web-platform/src/api/announcements.js`、`web-tenant/src/api/announcements.js`：导出任务与邮件统计 API。
- `web-platform/src/utils/announcements.js`、`web-tenant/src/utils/announcements.js`：预览类型判断。

### 测试

- `server/tests/file-storage.test.js` 扩展：
  - Markdown 原始 HTML 被移除、格式化语法保留。
  - 平台/租户导出任务创建、Worker 处理、任务查询、CSV 下载内容。
  - 平台/租户邮件统计接口返回零任务。
  - 原有附件上传/下载/权限/多 S3 配置测试保持通过。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 迁移执行 | `npm run db:migrate` | 通过；V073、V074、R__102、R__103 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；0 条 APPLY |
| 文件/导出测试 | `node --test server/tests/file-storage.test.js` | 1/1 通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... FILE_SETTINGS_KEY=... npm test` | 25/25 通过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| Markdown XSS 检查 | `renderMarkdown` 输入 `<script>` 与 `javascript:` 链接 | 输出转义，无脚本标签与危险 href |
| Worker 异步导出 | 运行态创建公告 → 租户阅读 → 创建导出任务 → Worker 领取 | 任务 ready，CSV 含表头与租户阅读行 |
| 邮件统计 | 运行态查询公告邮件统计 | 接口正常返回聚合结构 |
| 开发服务器转换 | 两端公告视图、Markdown 工具、公告 API | 200 |

验证期间保留了使用者通过页面创建的测试公告与 `logo.png` 附件，未做数据库重建。

## 未验证 / 后续

- **浏览器手工验收**：Markdown 预览、导出轮询、邮件统计抽屉、图片/PDF/文本预览需使用者实际点击确认。
- **Office 预览未实现**：doc/docx/xls/xlsx/ppt/pptx 仅支持下载；如需在线预览需接入第三方转换服务或 Office Online，存在外发风险。
- **PDF 预览依赖浏览器内置查看器**：不同浏览器行为可能不同。
- **导出任务未自动清理**：`export_jobs` 与导出文件需要后续增加保留期清理与对账；当前由使用者主动下载。
- **导出完成不发送站内通知**：前端轮询 60 秒；后续可在 Worker 完成时创建通知。
- **未接入真实 S3/MinIO**：仍以 mock 验证 SigV4 与连接测试。
- **未实现病毒扫描/对象生命周期清理**：沿用 069 的边界。
- **富文本 HTML 不做支持**：只接受安全 Markdown；如需 HTML 必须经过独立白名单清洗器。
- 未执行 Flyway CLI 原生 validate/migrate。
