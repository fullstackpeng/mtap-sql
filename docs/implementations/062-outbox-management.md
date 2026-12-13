# 062 Outbox 运维页面与人工重放

- 日期：2026-12-13
- 实现批次：Outbox 运维与死信人工重放
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)
- 关联实现记录：[061 Outbox 异步邮件 Worker](061-outbox-mail-worker.md)

## 实现范围

- 平台端新增 Outbox 队列页面。
- 查看事件列表、状态、尝试次数、最近错误和可用时间。
- 查看事件 payload 与尝试记录。
- 对 dead 状态事件进行人工重放。
- 重放要求最近 5 分钟完整认证并填写原因。
- 重放写入平台操作审计。
- 新增 Outbox 查看与重放权限。

不包含：独立 Worker 服务凭据、死信告警、批量重放、退信处理。

## 设计依据与契约选择

- 队列与尝试记录仅平台运维可见，不向租户暴露。
- 人工重放只允许 `dead` 事件，避免随意重复发送。
- 重放保留原 `event_id` 与 payload，重置尝试次数、租约、错误和完成时间。
- 重放后进入 `pending`，由 Worker 按正常领取流程再次处理。
- 重放必须填写原因，并写入 `audit.platform_operations`。
- 列表不返回 payload；详情接口返回脱敏事件与尝试记录。

## 落地内容

### 数据库

- `database/migrations/V061__outbox_permissions.sql`
  - `platform:outbox:list`
  - `platform:outbox:replay`
  - 平台 owner 授权
  - 平台菜单「Outbox 队列」。
- `database/repeatable/R__092_outbox_management.sql`
  - `api_platform.list_outbox_events`
  - `api_platform.get_outbox_event`
  - `api_platform.replay_outbox_event`

### 后端

- `server/src/modules/outbox/repository.js`
  - 列表、详情、重放。
- `server/src/modules/outbox/routes.js`（新增）
  - `GET /api/platform/outbox`
  - `GET /api/platform/outbox/:id`
  - `POST /api/platform/outbox/:id/replay`
- `server/src/app.js`
  - 注册 Outbox 平台路由。

### 前端

- `web-platform/src/api/outbox.js`
- `web-platform/src/views/OutboxList.vue`
  - 状态与事件类型筛选
  - 事件列表与分页
  - 详情抽屉
  - payload 与尝试记录
  - 死信人工重放
- `web-platform/src/router/index.js`
  - `/outbox` 路由。

### 测试

- `server/tests/outbox-management.test.js`
  - dead 事件列表可见。
  - 详情返回 payload。
  - 人工重放后进入 pending，尝试次数与错误清空。
  - 平台操作审计写入。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V061、R__010–R__092 |
| 迁移幂等 | 通过；106 条记录全部 SKIP |
| 后端测试 | 22/22 通过 |
| Outbox 列表接口 | 通过 |
| Outbox 详情接口 | 通过 |
| 人工重放 | 通过，状态恢复 pending |
| 重放审计 | 通过 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器 Outbox 页面 | 菜单、筛选、列表正常，无控制台错误 |
| Worker 运行 | 已重启并持续运行 |
| 健康检查与两端入口 | 200 |

验证过程中保留了已配置的 QQ SMTP 授权码，没有再次清空邮件配置。

## 未验证 / 后续

- 未实现独立 Worker 数据库角色与服务凭据。
- 未实现死信数量告警和批量重放。
- 未实现队列保留期清理策略。
- 未实现退信处理和供应商幂等键。
- 未执行 Flyway CLI 原生 validate/migrate。
