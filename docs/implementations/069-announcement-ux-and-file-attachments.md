# 069 公告展示修复、阅读详情与文件附件

- 日期：2026-12-14
- 实现批次：公告枚举与已读口径修复、公告详情/统计、租户公告统计、本地与多 S3 文件存储、公告附件
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md) 7.5/7.6、[09 前端设计](../09-frontend-design-final.md)、[067 公告保留期](067-announcement-retention-export-email.md)

## 实现范围

- 平台端与租户端公告的受众、状态改为中文展示，不再出现 `all_tenants`、`withdrawn` 等英文枚举。
- 明确已读口径：平台公告区分平台成员已读与租户成员已读；租户公告展示已读成员数/有效成员数。
- 平台公告详情抽屉：正文、状态、受众、发布时间、过期时间、附件、租户阅读率和最近 100 条阅读记录。
- 租户公告新增详情抽屉与统计接口：正文、状态、时间、附件、已读成员/有效成员、最近 100 条阅读记录。
- 平台文件存储配置页：支持本地目录和任意数量的 S3 兼容服务商，可设默认、启用、测试连接。
- 平台公告与租户公告支持附件上传、移除、绑定、下载；平台公告附件可供目标租户成员下载。

不包含：短信外发、富文本、病毒扫描/隔离队列、异步文件任务、对象存储生命周期清理、租户自建存储。

## 设计依据与契约选择

- 沿用 07 的公告受众、状态、附件引用和文件私有存储方向；沿用 09 的 Vue 3 Options API、Element Plus、统一 Axios 客户端和字符串 ID。
- **枚举展示**：数据库保留稳定英文编码，前端统一映射为中文；不修改约束值，避免历史数据迁移。
- **已读口径**：
  - 平台公告受众为 `platform` 时只统计 `context_type = 'platform'` 的阅读，展示“平台成员 N”。
  - 受众为 `all_tenants` / `selected_tenants` 时统计 `context_type = 'tenant'`，按 `(tenant_id, user_id)` 去重，展示“租户成员 N”。
  - 租户公告按本租户成员统计，展示“已读 / 有效成员”。
- **统计权限**：查看统计沿用 `platform:announcement:list` 与 `tenant:announcement:list`；导出 CSV 仍要求独立导出权限。
- **详情内容**：最近阅读记录限制 100 条，避免大公告一次性返回全部数据；完整明细仍走导出接口。
- **文件存储**（对 07 7.5 的务实简化，均在本记录说明）：
  - 服务端同步接收 multipart 上传，单文件默认 20 MiB（`FILE_MAX_BYTES`），写入成功即 `ready`。
  - 未实现病毒扫描、压缩炸弹检测、异步扫描 outbox；允许扩展名白名单，禁止 HTML/SVG/脚本/可执行文件。
  - 对象键完全由服务端生成（UUID + 扩展名），不使用用户路径；平台、租户对象前缀分离。
  - 下载由 Node 实时授权并代理流式返回，不签发对象存储 URL，避免 URL 撤销问题。
  - 存储 Secret Key 使用 AES-256-GCM 加密后写入 `secret_ciphertext`；密钥取 `FILE_SETTINGS_KEY`，未配置时复用 `MAIL_SETTINGS_KEY`。
  - S3 使用自实现 SigV4（PUT/GET/DELETE/HEAD），支持自定义 Endpoint、Region、Bucket、前缀、Path Style、Access Key 与 Secret Key。
  - 支持多服务商行；上传统一使用当前默认存储，已有附件下载按其原始 `storage_id` 读取，停用存储不影响历史下载。

## 落地内容

### 数据库

- `database/migrations/V070__file_storage_permissions_menus.sql`
  - 权限 `platform:storage:list/update/test`，授予 `platform_owner`。
  - 菜单 `platform.storage`（文件存储，`/storage`）。
- `database/migrations/V071__file_storage_and_announcement_attachments.sql`
  - `system.file_storages`
  - `system.platform_files`、`system.tenant_files`
  - `system.platform_announcement_files`、`system.tenant_announcement_files`
  - 租户文件与租户附件绑定的 RLS 隔离、表权限与序列权限。
- `database/migrations/V072__platform_attachment_delete_grant.sql`
  - 平台草稿替换附件所需的 DELETE 权限。
- `database/repeatable/R__096_platform_announcements.sql`
  - 平台公告列表新增附件、平台/租户已读分项；平台 feed 新增附件。
- `database/repeatable/R__097_tenant_announcements.sql`
  - 租户 feed 与租户公告管理列表新增附件、有效成员数。
- `database/repeatable/R__098_announcement_stats.sql`
  - 平台统计新增正文、时间、目标租户数、附件、最近阅读。
  - 新增 `api_tenant.get_tenant_announcement_stats`。
- `database/repeatable/R__101_file_storage.sql`
  - `api_platform.list/create/update_file_storage`
  - `system.resolve_file_storage`、`system.file_storage_enabled`
  - `api_platform.register_file`、`api_tenant.register_tenant_file`
  - `api_platform/tenant.set_*_announcement_attachments`
  - `api_platform.authorize_file_download`
  - `api_tenant.authorize_platform_file_download`
  - `api_tenant.authorize_tenant_file_download`
  - 附件 JSON 与平台文件受控元数据 helper。

### 后端

- `server/src/modules/files/crypto.js`：AES-256-GCM 存储密钥加解密与提示掩码。
- `server/src/modules/files/s3.js`：AWS SigV4、PUT/GET/DELETE/HEAD。
- `server/src/modules/files/repository.js`：存储、文件、附件与下载授权的参数化 SQL 调用。
- `server/src/modules/files/service.js`：默认存储解析、文件类型/大小校验、本地目录写入、S3 写入、下载流、存储测试、附件绑定。
- `server/src/modules/files/routes.js`：
  - `GET/POST/PATCH /api/platform/file-storages`、`POST /api/platform/file-storages/:id/test`
  - `POST /api/platform/files`、`GET /api/platform/files/:id/download`
  - `PUT /api/platform/announcements/:id/attachments`
  - `POST /api/tenant/tenants/:tid/files`
  - `GET /api/tenant/tenants/:tid/files/:source/:id/download`
  - `PUT /api/tenant/tenants/:tid/announcement-admin/:id/attachments`
- `server/src/modules/announcements/repository.js`、`routes.js`：新增租户公告统计接口。
- `server/src/app.js`：注册 `@fastify/multipart`（单文件、单字段限制）与文件路由。
- `server/src/config/index.js`：`files.settingsKey`、`files.maxBytes`。
- `server/src/shared/errors.js`：`FILE_NOT_FOUND`、`FILE_TOO_LARGE`、`STORAGE_*`、`FILE_TYPE_REJECTED`、`FILE_KEY_UNAVAILABLE`。
- `server/package.json`：新增 `@fastify/multipart@10.1.10`。

### 前端

- `web-platform/src/views/Announcements.vue`：中文枚举、已读口径、公告/附件详情、租户阅读率、最近阅读、附件上传与移除。
- `web-tenant/src/views/Announcements.vue`：中文状态、已读/成员、公告/附件详情、阅读记录、附件上传与移除。
- `web-platform/src/views/FileStorage.vue`：本地目录与多 S3 服务商配置、默认/启用、连接测试。
- `web-platform/src/api/files.js`、`web-tenant/src/api/files.js`：上传、下载、附件绑定、存储配置。
- `web-platform/src/api/announcements.js`、`web-tenant/src/api/announcements.js`：统计接口。
- `web-platform/src/utils/announcements.js`、`web-tenant/src/utils/announcements.js`：受众/状态标签、文件大小格式化。
- `web-platform/src/router/index.js`：新增 `storage` 路由。
- `.env.example`：新增 `FILE_SETTINGS_KEY`、`FILE_MAX_BYTES`。

### 测试

- `server/tests/file-storage.test.js`
  - 本地目录存储创建与连接测试。
  - multipart 上传、公告绑定、发布、租户列表展示附件。
  - 租户成员下载平台公告附件。
  - 平台统计的租户已读数与最近阅读。
  - 租户附件上传、绑定、发布、统计与下载。
  - 多 S3 存储配置、Secret 掩码、SigV4 授权头与连通性（本地 mock）。
  - 测试结束恢复默认存储并清理测试对象。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 迁移执行 | `npm run db:migrate` | 通过；新增 V070–V072、R__101，更新 R__096–R__098 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；无重复 APPLY |
| 文件存储/附件测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... node --test server/tests/file-storage.test.js` | 1/1 通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 25/25 通过 |
| 平台端构建 | `npm run build -w web-platform` | 通过；仅既有 chunk 告警 |
| 租户端构建 | `npm run build -w web-tenant` | 通过；仅既有 chunk 告警 |
| 平台菜单/权限 | `GET /api/platform/me` | 20 个菜单、62 项权限，包含 `platform.storage` |
| 本地存储端到端 | 创建默认本地存储 → 上传 → 绑定 → 发布 → 租户列表/下载 | 通过；下载内容一致 |
| S3 端到端 | mock S3：创建两个 S3 服务商、连接测试、Authorization 校验 | 通过；Secret 不回显 |
| 详情接口 | 平台/租户统计 | 返回正文、附件、有效成员、最近阅读 |
| 运行态端到端 | 默认本地目录：上传中文文件名 → 绑定 → 发布 → 租户阅读/下载 → 平台统计 | 通过；下载内容与统计一致 |
| 开发服务器模块转换 | 请求两端 `Announcements.vue`、`FileStorage.vue`、`files.js` | 200 |

验证完成后数据库已重建为干净种子状态，并保留一个默认本地存储（`C:\Users\FTI-HB71\AppData\Local\mtap-sql\files`）；验收产生的公告、文件与阅读记录已清理。

## 未验证 / 后续

- **未在浏览器手工点击验收**：详情抽屉、上传控件、Element Plus 交互需使用者实际打开页面确认。
- **未接入真实 S3 服务**：SigV4 仅在本地 mock 上验证；上线前需用 MinIO/云厂商实测 Bucket 权限、Region、Path Style 和代理环境。
- **未实现病毒扫描/隔离**：当前仅扩展名与大小白名单；高安全要求下需补扫描 worker 和 quarantine 状态流转。
- **未实现文件删除与孤儿清理**：绑定替换、草稿放弃、公告清理后对象可能成为孤儿；后续应增加删除 outbox、生命周期规则和对账。
- **未实现异步/大文件上传**：服务端 20 MiB 内存缓冲，适合公告附件；更大文件应改预签名直传与分片。
- **未实现租户选择存储**：租户附件统一使用平台默认存储。
- **富文本、短信仍未实现**：与 067 的边界一致。
- **未执行 Flyway CLI 原生 validate/migrate**；本地仍使用 `database/scripts/migrate.mjs`。
