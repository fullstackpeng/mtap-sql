# 063 Worker 独立凭据、Outbox 统计与死信告警

- 日期：2026-12-13
- 实现批次：Outbox 运维硬化
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)
- 关联实现记录：[062 Outbox 运维页面与人工重放](062-outbox-management.md)

## 实现范围

- 新增独立数据库登录角色 `worker_api` 与 `worker` 连接池。
- Outbox 领取、完成、回收、邀请令牌校验仅授予 `worker_api`。
- `platform_api` 不再能调用 Worker 内部函数。
- 新增 Outbox 状态统计接口。
- 平台 Outbox 页面增加状态统计和死信告警。
- 死信进入 `dead` 时写入平台操作审计，作为可查询告警记录。
- 后端测试改为串行执行，避免共享租户测试互相死锁。

不包含：邮件/短信死信告警通知、独立 Worker 服务凭据文件、批量重放、队列保留期清理。

## 设计依据与契约选择

- Worker 使用独立数据库角色，缩小 API 角色权限。
- `worker_api` 只能执行邮件队列和内部邮件函数，不能调用平台业务 API。
- `platform_api` 保留入队和配置权限，但不能领取或完成队列事件。
- 死信告警第一版采用平台页面可见告警 + `audit.platform_operations` 记录，不依赖外部通知通道。
- 死信审计事件 `platform.outbox.dead` 由 Worker 完成函数写入，`actor_type=service`、`actor_service=outbox_worker`。
- 测试串行执行是因为多个测试共享 `dev-tenant` 和全局 Outbox/邮件配置；串行可避免并发锁顺序冲突。

## 落地内容

### 数据库

- `database/bootstrap/roles.sql`
  - 新增 `worker_api LOGIN`。
- `database/migrations/V063__worker_role_permissions.sql`
  - `worker_api` 获得 `system` Schema USAGE。
- `database/repeatable/R__089_mail_settings.sql`
  - 邮件内部函数授予 `worker_api`。
- `database/repeatable/R__091_outbox_functions.sql`
  - 新增 `system.claim_outbox_events_for_type`。
  - Worker 函数从 `platform_api` 撤销，改授 `worker_api`。
  - 死信完成与租约过期进入 dead 时写入 `platform.outbox.dead` 审计。
- `database/repeatable/R__093_outbox_stats.sql`
  - `api_platform.get_outbox_stats`。

### 后端

- `server/src/config/index.js`
  - `database.worker`
  - `worker` 连接池。
- `server/src/worker.js`
  - 使用 `worker` 连接池。
  - 只领取 `email.tenant_invitation` 事件，避免误处理测试或其他事件类型。
- `server/src/modules/outbox/repository.js`
  - `claimForType`、`stats`。
- `server/src/modules/outbox/routes.js`
  - `GET /api/platform/outbox/stats`。
- `server/package.json`
  - 测试增加 `--test-concurrency=1`。

### 前端

- `web-platform/src/api/outbox.js`
  - `getOutboxStats`。
- `web-platform/src/views/OutboxList.vue`
  - 状态统计标签。
  - 死信数量告警。
  - “只看死信”快捷筛选。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V063、R__010–R__093 |
| 迁移幂等 | 通过；108 条记录全部 SKIP |
| 后端测试 | 22/22 通过（串行执行） |
| Outbox 统计接口 | 通过 |
| 死信审计 | 通过，写入 `platform.outbox.dead` |
| `platform_api` 领取队列 | 拒绝，permission denied |
| `worker_api` 领取队列 | 允许 |
| Worker 启动 | 通过，使用 worker 连接池 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器 Outbox 页面 | 统计与告警区域正常，无控制台错误 |
| 健康检查与两端入口 | 200 |

验证过程中保留了已配置的 QQ SMTP 授权码，没有清空邮件配置。

## 当前运行状态

- Worker PID：`95051`
- Worker 日志：`/tmp/mtap-worker.log`
- QQ 邮件配置保持启用，授权码已配置。

## 未验证 / 后续

- 本地 `worker_api` 使用 trust 认证，无密码；生产必须设置独立密码/服务凭据并限制网络。
- 死信告警只显示在平台 Outbox 页面并写审计，未发送邮件/短信通知。
- 未实现队列保留期清理、批量重放、退信处理。
- 测试串行执行会增加测试耗时，但避免共享租户并发死锁。
- 未执行 Flyway CLI 原生 validate/migrate。
