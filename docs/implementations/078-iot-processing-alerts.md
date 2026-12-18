# 078 IoT 数据加工与数据告警

- 日期：2026-12-18
- 实现批次：IoT 数据加工（表达式计算点位、窗口聚合、历史时序）与数据告警（规则、事件、确认、恢复、站内/邮件通知）
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[072 IoT 边缘管理](072-iot-edge-management.md)、[074 IoT 产品化与订阅权益门槛](074-iot-product-subscription-gating.md)、[075 IoT 协议端点连通状态](075-iot-endpoint-runtime-status.md)

## 实现范围

- 数据加工：
  - 设备级计算点位（`point_kind = virtual`）。
  - 表达式计算：支持四则运算、括号、一元正负号、函数 `abs/round/ceil/floor/sqrt/pow/min/max`，引用原始点位 `{endpoint_code.point_code}` 与计算点位 `{calc:virtual_code}`。
  - 窗口聚合：对原始点位历史数据按时间窗口计算 `avg/min/max/sum/count/last/first`。
  - 新增点位历史表 `iot.point_history`，原始遥测入库时同步写入历史，用于滑动窗口聚合。
  - 表达式 AST 在服务端解析并校验白名单，数据库端按 AST 求值；创建/更新时校验点位引用存在与循环引用。
  - 计算点位最新值写入统一最新值表；设备管理、数据加工页与数据监控可查看。
- 数据告警：
  - 告警规则支持目标类型：数据点位（原始/计算点位）、协议端点离线。
  - 支持阈值条件 `> >= < <= = != between`、连续 N 次、持续 N 秒、严重级别、冷却重复通知、启停。
  - 支持告警事件生命周期：`active -> resolved`，手动确认（记录确认人和时间）、恢复通知。
  - 通知方式：站内通知（复用通知抽屉，动作类型 `iot.alert`，点击跳转数据告警页）+ 邮件通知（Outbox 事件 `email.iot_alert`，Worker 异步发送并复用邮件配置/发送限流/发送日志）。
  - 默认通知对象为租户所有者与管理员，可在规则中指定具体成员。
  - 遥测上报后同步计算受影响设备的窗口/表达式点位并评估原始及计算点位告警；端点状态上报后评估端点离线/恢复告警。
- 权限与产品功能：
  - IoT 产品下新增功能开关 `iot_processing`、`iot_alerting`。
  - 新增权限：`tenant:iot:processing:view/manage`、`tenant:iot:alerting:view/manage`，分别绑定功能开关；租户 owner/admin 默认拥有，并继续受订阅权益门槛约束。
  - 新增租户端菜单：数据加工 `/iot/processing`、数据告警 `/iot/alerts`。
- 本地开发租户 `dev-tenant`：发布 `iot_standard` 新版本并启用三个 IoT 功能，切换订阅到新版本；`seed-dev.mjs` 新建 IoT 开发套餐时也包含三个功能。

不包含：

- 告警通知的 Webhook/短信渠道。
- 历史数据自动清理定时任务（当前历史数据随数据点保留，后续可增加保留策略清理）。
- 告警静默期/维护窗口、告警升级、值班表。
- 平台端告警监管页面（当前告警功能在租户端）。

## 设计依据与契约选择

- 计算点位复用 `iot.data_points` 表（`point_kind='raw'|'virtual'`），设备级唯一编码；原始点位仍按协议端点采集，虚拟点位由云端计算，不进入 Agent/Node-RED 配置快照。
- 表达式不在数据库执行动态 SQL；Node 服务端解析为受限 AST 并保存，数据库按 AST 白名单节点求值，缺值/除零/非法表达式返回异常质量。
- 窗口聚合在遥测事务内同步计算：先写历史与最新值，再刷新受影响设备的计算点位，随后评估相关告警；延续分配路径，不额外引入高成本消息队列。
- 告警状态机保存在 `iot.alert_rule_state`，告警历史保存在 `iot.alerts`；规则删除/修改会解除活跃告警，历史记录保留快照信息。
- 邮件通知写入 Outbox 后由现有 Worker 异步发送，不阻塞遥测写入事务；Outbox 投递沿用现有重试/死信与邮件发送日志能力。

## 落地内容

### 数据库

- `database/migrations/V081__iot_processing_alerting.sql`
  - IoT 产品下新增功能 `iot_processing`、`iot_alerting`。
  - 新增权限及菜单（数据加工、数据告警），回填现有租户 owner/admin。
  - 通知动作白名单新增 `iot.alert`。
  - 扩展 `iot.data_points`：`point_kind`、`rule_type`、`expression`、`expression_ast`、`window_source`、`aggregate_func`、`window_seconds`，放宽虚拟点位 `endpoint_id/address` 约束并增加虚拟点位唯一索引。
  - 新增 `iot.point_history`。
  - 新增 `iot.alert_rules`、`iot.alert_rule_state`、`iot.alerts`，含 CHECK 约束、索引、FORCE RLS 与 GRANT。
- `database/migrations/V082__iot_point_latest_virtual.sql`
  - `iot.point_latest.endpoint_id` 允许为空，支持计算点位最新值。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner/admin 默认授予数据加工与数据告警权限。
- `database/repeatable/R__105_iot_functions.sql`
  - `get_iot_device` 返回 `virtual_points`。
  - `list_iot_values` 兼容原始/计算点位。
  - `agent_telemetry` 写入点位历史、刷新计算点位并评估点位告警。
  - `agent_endpoint_status` 评估端点离线/恢复告警。
  - `update_iot_endpoint` 重置状态时评估端点告警。
- `database/repeatable/R__108_iot_processing_alerts.sql`
  - AST 引用提取/校验/求值函数：`iot.ast_refs`、`iot.ast_valid`、`iot.eval_expression`、`iot.validate_virtual_point`。
  - 计算点位刷新：`iot.refresh_virtual_points`。
  - 告警规则归一化/执行/通知：`iot.normalize_alert_rule`、`iot.notify_alert_event`、`iot.evaluate_alert_rule`、`iot.evaluate_point_alerts`、`iot.evaluate_endpoint_alerts`。
  - 租户 API：`list_iot_processing_points`、`create_iot_virtual_point`、`update_iot_virtual_point`、`delete_iot_virtual_point`、`list_iot_alert_rules`、`create_iot_alert_rule`、`update_iot_alert_rule`、`delete_iot_alert_rule`、`list_iot_alerts`、`ack_iot_alert`。
- `database/migrations/V083__iot_data_points_device_fk.sql`
  - 补充 `iot.data_points(tenant_id, device_id)` 到 `iot.devices` 的联合外键并级联删除，确保删除设备时计算点位同步清理。
- `database/scripts/seed-dev.mjs`
  - IoT 开发套餐版本默认启用 `iot_management`、`iot_processing`、`iot_alerting` 三个功能。

### 后端

- `server/src/modules/iot/expression.js`：安全表达式解析器（tokenizer + 递归下降 parser），输出 AST；白名单函数，无 `eval`/动态代码执行。
- `server/src/modules/iot/schemas.js`：计算点位、告警规则、告警查询与确认的 Schema；更新错误码。
- `server/src/modules/iot/repository.js`：上述 APIs 的参数化 SQL 封装。
- `server/src/modules/iot/routes.js`：
  - `GET/POST /api/tenant/tenants/:tid/iot/processing-points`
  - `PATCH/DELETE /api/tenant/tenants/:tid/iot/processing-points/:pid`
  - `GET/POST /api/tenant/tenants/:tid/iot/alert-rules`
  - `PATCH/DELETE /api/tenant/tenants/:tid/iot/alert-rules/:rid`
  - `GET /api/tenant/tenants/:tid/iot/alerts`
  - `POST /api/tenant/tenants/:tid/iot/alerts/:aid/ack`
- `server/src/shared/errors.js`：新增 `ALERT_RULE_NOT_FOUND`、`ALERT_NOT_FOUND`（404）。
- `server/src/modules/mail/templates.js`：新增 `iotAlertTemplate`。
- `server/src/modules/mail/service.js`：新增 `sendIotAlert`（复用邮件配置、允许发送校验与发送日志，模板码 `iot.alert`）。
- `server/src/worker.js`：Outbox Worker 新增 `email.iot_alert` 事件处理与领取。
- `server/tests/iot-automation.test.js`：覆盖表达式计算、循环引用拒绝、窗口聚合、连续次数触发、端点离线告警、站内通知与邮件 Outbox、告警确认、条件恢复与告警解除。

### 前端

- `web-tenant/src/api/iot.js`：新增数据加工、告警规则/记录/确认 API。
- `web-tenant/src/views/IotProcessing.vue`：计算点位列表、设备筛选、新建/编辑/删除；表达式引用点击插入、窗口聚合配置、最新值与计算时间展示。
- `web-tenant/src/views/IotAlerts.vue`：告警规则管理（点位/端点、阈值/区间、连续次数、持续时间、级别、冷却、通知方式/成员）、告警记录分页筛选、确认告警、记录状态与恢复值展示。
- `web-tenant/src/views/IotValues.vue`：数据监控兼容计算点位展示。
- `web-tenant/src/router/index.js`：注册 `/iot/processing`、`/iot/alerts` 路由及权限。
- `web-tenant/src/components/NotificationDrawer.vue`：`iot.alert` 通知点击跳转数据告警页并标记已读。

### 本地运行数据

- 通过平台接口为 `iot_standard` 发布包含三个 IoT 功能的新版本，并为 `dev-tenant` 切换订阅至新版本；租户端已返回数据加工、数据告警菜单且接口可用。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V081/V082、R__070、R__105、R__108 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；全部 SKIP |
| 数据加工与告警集成测试 | `DEV_PASSWORD=... node --test server/tests/iot-automation.test.js` | 1/1 通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 28/28 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 运行态菜单/接口 | 调用租户端 `/me/menus`、`/iot/processing-points`、`/iot/alert-rules` | 菜单包含数据加工与数据告警；接口返回 `OK` |
| 本地订阅功能 | 平台发布 `iot_standard` 新版本并切换 `dev-tenant` 订阅 | 新功能权限可用，原 IoT 网关同步保持正常 |

## 未验证 / 后续

- **浏览器手工验收**：数据加工页表达式引用插入/窗口聚合编辑、告警规则弹窗、告警确认、通知抽屉跳转需手工确认。
- **真实邮件投递**：集成测试验证了 `email.iot_alert` Outbox 入队；实际 SMTP 发送依赖平台邮件设置，本地未配置真实邮箱做送达验证。
- **历史数据保留清理**：`iot.point_history` 随数据点保留，未实现自动按天清理；后续可补充清理函数与 Worker 每日任务。
- **窗口计算触发时机**：窗口聚合随遥测到达同步刷新；无新遥测到达时不会随自然时间流逝主动重算。
- **告警邮件发送失败重试**：沿用 Outbox 重试/死信机制，未在告警页面展示邮件投递状态。
