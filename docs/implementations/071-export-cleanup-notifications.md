# 071 导出任务清理与完成通知

- 日期：2026-12-14
- 实现批次：异步导出任务/文件自动清理、导出完成站内通知、通知内直接下载
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md) 7.5/7.6/7.7、[09 前端设计](../09-frontend-design-final.md)
- 关联实现记录：[070 Markdown 与异步导出](070-markdown-async-export-preview.md)

## 实现范围

- 导出任务与导出文件按保留期自动清理，默认 7 天，可通过 `EXPORT_RETENTION_DAYS` 调整。
- Worker 每日清理一次：先删除对象存储文件，再删除文件元数据与导出任务，失败保留待下次重试。
- 导出完成时给发起人写入站内通知，平台/租户分别落对应通知表。
- 通知动作类型 `announcement.export`，点击“查看”直接下载导出文件；下载成功后自动标记已读。
- 前端导出轮询从 60 秒缩短为约 15 秒的即时回退；超时后提示“完成后通知提醒下载”，不再依赖长时间轮询。
- 导出通知设置与文件保留期一致的过期时间，过期后不再出现在通知列表。

不包含：导出任务列表页面、导出失败通知、通知服务端推送、导出文件单独延期、对象存储生命周期规则。

## 设计依据与契约选择

- 保留期默认 7 天：导出文件是临时交付物，不同于公告阅读记录 365 天保留；通过环境变量调整。
- 清理顺序遵循“先外部对象、后数据库记录”：对象删除失败时不删除数据库记录，下一轮重试，避免出现无法定位的孤儿对象。
- 清理只处理 `created_at` 超过保留期且状态不是 `processing` 的任务，避免与正在生成的 Worker 竞争。
- 通知在导出完成后由 Worker 调用数据库函数写入：
  - 平台任务写 `system.platform_notifications`；
  - 租户任务写 `system.tenant_notifications`；
  - `event_key = announcement.export:<job_id>` 保证幂等；
  - `action_type = announcement.export`，新增到通知动作白名单；
  - `action_data` 包含上下文、任务、文件、公告与租户 ID，不包含令牌或存储路径。
- 通知过期时间与文件保留期一致；避免用户点击已被清理的文件。
- 通知点击下载复用现有文件下载授权，不新增公开链接。

## 落地内容

### 数据库

- `database/migrations/V075__announcement_export_notification_action.sql`
  - 平台/租户通知动作白名单新增 `announcement.export`。
- `database/repeatable/R__104_export_cleanup_notify.sql`
  - `system.notify_export_ready`
  - `system.list_expired_export_jobs`
  - `system.complete_export_cleanup`
  - Worker 执行权限。

### 后端

- `server/src/modules/exports/cleanup.js`：导出清理流程，删除对象、文件与任务。
- `server/src/modules/exports/repository.js`：通知、过期任务查询、清理完成调用。
- `server/src/modules/exports/worker.js`：任务 ready 后写通知（失败不阻断导出）。
- `server/src/worker.js`：每日清理公告与导出任务，启动时执行一次。
- `server/src/config/index.js`、`.env.example`：`EXPORT_RETENTION_DAYS`，默认 `7`。

### 前端

- `web-platform/src/components/NotificationDrawer.vue`
- `web-tenant/src/components/NotificationDrawer.vue`
  - 处理 `announcement.export` 动作，直接下载对应导出文件并标记已读。
- `web-platform/src/views/Announcements.vue`
- `web-tenant/src/views/Announcements.vue`
  - 导出创建提示改为“完成后会收到站内通知”。
  - 即时轮询缩短为 10 次 × 1.5 秒；超时后提示等待通知，不再报失败。

### 测试

- `server/tests/file-storage.test.js` 扩展：
  - 导出完成后生成 `announcement.export` 通知，动作数据指向导出文件。
  - 将任务时间调整到保留期之前，调用清理流程。
  - 清理后任务查询 404、文件下载 404。
  - 清理测试产生的通知。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 迁移执行 | `npm run db:migrate` | 通过；V075、R__104 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；0 条 APPLY |
| 文件/导出/通知/清理测试 | `node --test server/tests/file-storage.test.js` | 1/1 通过 |
| 全量后端测试 | `npm test` | 25/25 通过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 运行态通知 | 创建导出任务，等待 Worker 完成 | 通知标题“公告阅读导出已完成”，动作指向导出文件 |
| 运行态清理 | 自动化测试将任务时间置为 30 天前并执行清理 | 对象、文件记录、任务均删除；再次查询 404 |
| 通知动作 | 通知列表返回 `action_type=announcement.export` 与文件 ID | 通过 |

验证期间保留了使用者页面创建的公告与附件，未重建数据库。

## 未验证 / 后续

- **浏览器手工验收**：通知“查看”下载、已读标记、超时后的通知到达需实际点击确认。
- **通知不是实时推送**：未读数量仍由前端定时刷新；如需实时性可后续接入 SSE/WebSocket。
- **导出失败未发送通知**：当前仅完成时通知，失败依赖 Outbox 死信与前端提示；可增加失败通知。
- **清理周期为 24 小时**：文件在超过保留期后最多再保留约 1 天。
- **导出通知与任务不提供历史列表**：仅通知入口；后续可增加“我的导出”页面。
- **未接入真实 S3/MinIO**：对象删除逻辑沿用本地/mock 验证。
- 未执行 Flyway CLI 原生 validate/migrate。
