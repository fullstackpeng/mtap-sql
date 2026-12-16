# 075 IoT 协议端点连通状态（IP+端口）

- 日期：2026-12-16
- 实现批次：协议端点 TCP 连通性探测、状态上报、租户端展示
- 关联设计文档：[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[072 IoT 边缘管理](072-iot-edge-management.md)、[074 IoT 产品化与订阅权益门槛](074-iot-product-subscription-gating.md)

## 实现范围

- 协议端点新增运行态连通状态：`unknown / online / offline`、最近检测时间、最近错误、连接延迟。
- 租户本地 Agent 定期对配置中启用的协议端点执行 TCP 探测（`host:port`），先探测再批量上报云端。
- 云端新增 Agent 端点状态上报接口，校验网关 Token、租户 IoT 订阅权益及设备/端点归属。
- 租户端“设备管理”端点卡片显示在线/离线标签、检测时间、延迟与错误；数据监控端点列同步显示端点状态。
- 端点编辑（IP/端口/参数等变化）后状态重置为 `unknown`，等待下一次 Agent 探测。

不包含：

- 点级协议握手/读写成功状态（当前状态严格对应 IP+端口 TCP 连通性）。
- 端点离线时自动将点位最新值标记为 `stale` 或清空历史最新值；最新值仍保留最后一次成功采集值。
- 云端的告警通知或离线事件审计。

## 设计依据与契约选择

- 用户确认端点状态定义为 IP+端口状态；由租户侧 Agent 主动出站探测可避免云端访问租户内网，符合阶段五/六及 IoT 边缘架构约定。
- 探测结果仅作为运行态信息，不改变配置版本、不触发网关配置快照与 Node-RED 流程更新。
- Agent 探测目标在应用期望配置时写入本地状态；旧状态文件缺少探测目标时强制重新拉取一次配置。
- 端点停用或所属设备/网关停用时，Agent 上报 `unknown`；探测失败记录脱敏错误码/错误信息。

## 落地内容

### 数据库

- `database/migrations/V078__iot_endpoint_runtime_status.sql`
  - `iot.device_endpoints` 新增 `runtime_status`（默认 `unknown`，CHECK `unknown/online/offline`）、`last_status_at`、`last_status_error`、`last_status_latency_ms`（CHECK `>= 0`）。
- `database/repeatable/R__105_iot_functions.sql`
  - `api_tenant.get_iot_device` 返回端点运行态字段。
  - `api_tenant.list_iot_values` 返回 `endpoint_status`、`endpoint_last_status_at`。
  - `api_tenant.update_iot_endpoint` 修改端点配置后重置运行态为 `unknown`。
  - 新增 `api_tenant.agent_endpoint_status(BYTEA, UUID, JSONB)`：网关 Token 鉴权 + IoT 功能权益校验 + 按 `device_code/endpoint_code` 更新端点状态；仅授予 `tenant_api` 执行。

### 后端

- `server/src/modules/iot/schemas.js`：新增 `agentEndpointStatusBodySchema`。
- `server/src/modules/iot/repository.js`：新增 `agentEndpointStatus`。
- `server/src/modules/iot/routes.js`：新增 `POST /api/iot/agent/endpoint-status`。
- `server/tests/iot.test.js`：覆盖端点状态上报、设备详情状态字段、数据监控端点状态、订阅暂停时状态上报返回 403 `FEATURE_NOT_ENABLED`。

### Edge Agent

- `packages/iot-agent/src/probe.js`：新增 `probeTcp(host, port, timeoutMs)`，返回在线状态、延迟或错误。
- `packages/iot-agent/src/config.js`、`agent.config.example.json`：新增 `statusProbeIntervalMs`（默认 10000）与 `statusProbeTimeoutMs`（默认 2000）。
- `packages/iot-agent/src/state.js`：本地状态保存 `endpointTargets`；旧状态文件缺少该字段时标记需要重新拉取配置。
- `packages/iot-agent/src/cloud.js`：新增 `postEndpointStatus`。
- `packages/iot-agent/src/agent.js`：
  - 应用配置时生成设备/端点探测目标并保存到本地状态。
  - 定时 TCP 探测并按 tick 上报状态；配置应用后立即重新探测；停用端点上报 `unknown`。
- `packages/iot-agent/tests/probe.test.js`：验证端口监听时在线、关闭后离线。
- 本地运行配置 `agent.config.json`（gitignore）增加 `statusProbeIntervalMs=5000`、`statusProbeTimeoutMs=2000`。

### 前端

- `web-tenant/src/views/IotDevices.vue`：端点标题和详情展示连通状态/检测时间/延迟/错误。
- `web-tenant/src/views/IotValues.vue`：协议端点列展示端点在线/离线标签。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V078、R__105 |
| 后端 IoT 集成测试 | `DEV_PASSWORD=... node --test server/tests/iot.test.js` | 1/1 通过（含状态上报与订阅权益拒绝） |
| Agent 测试 | `npm run test:agent` | 6/6 通过（含 TCP 探测在线/离线） |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 本地真实状态验证 | 重启 Agent 后观察 `iot.device_endpoints` | `s7_1 127.0.0.1:102` 为 `online`（延迟 1ms）；`modbus_1 127.0.0.1:502` 为 `offline`，错误 `ECONNREFUSED: connect ECONNREFUSED 127.0.0.1:502` |

## 未验证 / 后续

- **浏览器手工验收**：设备管理抽屉和实时数据页的端点状态标签刷新需手工确认。
- **协议级健康**：当前只探测 TCP 端口，不校验 S7/Modbus 协议握手或读写结果；如需要可扩展为 Node-RED 采集成功/失败上报。
- **离线告警**：端点持续离线尚未生成站内通知或审计事件。
- **最新值质量**：端点离线时点位最新值不会自动变为 `stale`，仍是最后一次成功采集值。
