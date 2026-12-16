# 072 IoT 边缘管理与 Agent

- 日期：2026-12-16
- 实现批次：IoT 租户端管理、Edge Agent、Node-RED 受管流程、Agent 代理上报、平台端只读监管
- 关联设计文档：[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)、[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)、[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：无

## 实现范围

本批实现完整的第一版 IoT 边缘管理链路：

- 租户端 IoT 菜单：网关管理、设备管理、数据监控。
- 网关注册码一次性接入、网关 Token 鉴权、心跳、吊销与重新生成注册码。
- 设备支持多个协议端点（S7 / Modbus TCP，可多个 IP 端点，本期不含 RTU 串口）。
- 协议端点自动绑定内置固定受管流程模板（`s7_read` / `modbus_tcp_read`），生成稳定 `flow_key`。
- 数据点按协议配置，额外支持单位、缩放系数、字节序、独立采样周期、寄存器类型、寄存器数量和数据类型。
- 云端保存期望配置版本与快照；Agent 主动拉取配置，调用本地 Node-RED Admin API 只管理 `[MTAP]` 受管流程，并回执应用结果。
- Agent 提供本机采集入口，统一校验、批量、幂等上报遥测；断网时本地队列重试；云端保存最新值，不做趋势图和历史表。
- 平台端增加只读 IoT 网关监管页面与汇总统计。
- `AGENTS.md` 增加“当前阶段约定（IoT 边缘代理）”：当前暂不上线云端，默认本机地址、不实现 HTTPS/TLS，云端为唯一配置源。

不包含：

- HTTPS/TLS 传输层安全、云端公网部署方案。
- Modbus RTU / 串口支持。
- 点位写值/控制下发。
- 历史时序存储、趋势图、告警规则、WebSocket/SSE 推送。
- Windows 服务 / Linux systemd 安装脚本（Agent 以独立 Node.js 服务运行，可按需封装）。
- Node-RED 任意自定义流程编辑；仅内置固定模板。
- 基于订阅套餐的 IoT 权益/配额限制。

## 设计依据与契约选择

- 按本轮需求确认：租户本地部署 Node-RED，云端不可直连；采用独立 Agent 主动出站模式，云端为唯一配置源。
- 数据上报统一由 Agent 代理，Node-RED 只发到本机 `http://127.0.0.1:1881/ingest`；Agent 再批量上报云端 `POST /api/iot/agent/telemetry`。
- 配置同步采用期望状态版本模式：每次业务配置变更生成新 `gateway_config_revisions` 快照；Agent 按版本拉取并回执，失败保留错误，重启后可重新对齐。
- 多协议模型：设备 → 协议端点（S7 / Modbus TCP，可多端点）→ 数据点；流程绑定按端点自动创建。
- Node-RED 兼容性：以本地实际安装的 Node-RED 5.0.10、`node-red-contrib-s7@3.1.3`、`node-red-contrib-modbus@5.62.1` 为基准，使用 `s7 endpoint` / `s7 in` / `modbus-client` / `modbus-read` + 内置 `function` / `http request`。
- 受管流程命名：`[MTAP][<gateway_code>][<device_code>/<endpoint_code>]`；Agent 只列举和操作此前缀流程，不修改租户自建流程。
- 安全边界：本阶段不启用 HTTPS/TLS，仅保留网关 Token（服务端只存 SHA-256 摘要）、租户权限校验、FORCE RLS 与平台只读策略。
- 审计：本批不新增独立业务审计事件表写入；配置变更已保留版本快照与操作人字段。

## 落地内容

### 数据库

- `database/migrations/V076__iot_edge_management.sql`
  - 新增 `iot` Schema 与表：
    - `iot.gateways`：网关、Token/注册码哈希、心跳、Agent/Node-RED 状态、期望/已应用配置版本、同步状态、版本号。
    - `iot.gateway_config_revisions`：按版本保存完整期望配置 JSONB 快照。
    - `iot.devices`：租户/网关下设备。
    - `iot.device_endpoints`：协议端点（`s7` / `modbus_tcp`）、IP、端口、周期、超时、协议参数 JSONB。
    - `iot.flow_bindings`：端点与受管流程绑定（`flow_key`、`template_key`）。
    - `iot.data_points`：协议点位配置（地址、寄存器类型、数据类型、数量、单位、缩放系数、字节序、独立周期）。
    - `iot.point_latest`：数据点最新值与质量/采集时间/接收时间。
    - `iot.telemetry_batches`：遥测批次幂等记录。
  - 所有表启用 ENABLE/FORCE RLS：
    - `tenant_executor`：按 `current_tenant_id()` 隔离。
    - `platform_executor`：仅 SELECT 监管读取策略。
    - `db_owner`：内部解析函数使用策略。
  - GRANT：`tenant_executor` 读写业务表与序列；`platform_executor` 只读。
  - 权限种子：
    - 租户 `tenant:iot:view`、`tenant:iot:manage`，回填现有 owner/admin。
    - 平台 `platform:iot:view`，授予 `platform_owner`、`operations_admin`。
  - 菜单种子：
    - 租户分组 `tenant.iot` 与页面 `tenant.iot.gateways`、`tenant.iot.devices`、`tenant.iot.values`。
    - 平台分组 `iot` 与页面 `platform.iot`。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - `tenant.initialize_roles` 对新建租户 owner/admin 增加 `tenant:iot:view`、`tenant:iot:manage`。
- `database/repeatable/R__105_iot_functions.sql`
  - 内部辅助函数：
    - `iot.json_ts(TIMESTAMPTZ)`
    - `iot.gateway_json(iot.gateways)`
    - `iot.endpoint_params_valid(TEXT, JSONB)`
    - `iot.resolve_gateway_by_enrollment(BYTEA)`
    - `iot.resolve_gateway_by_token(BYTEA)`
    - `iot.build_gateway_config(BIGINT, BIGINT)`
    - `iot.publish_gateway_config(BIGINT, BIGINT, BIGINT, TEXT)`
  - 租户 API（`api_tenant`）：
    - `list_iot_gateways`、`create_iot_gateway`、`update_iot_gateway`、`issue_iot_gateway_enrollment`、`revoke_iot_gateway_token`、`delete_iot_gateway`
    - `list_iot_devices`、`get_iot_device`、`create_iot_device`、`update_iot_device`、`delete_iot_device`
    - `create_iot_endpoint`、`update_iot_endpoint`、`delete_iot_endpoint`
    - `create_iot_point`、`update_iot_point`、`delete_iot_point`
    - `list_iot_values`
  - Agent API（`api_tenant`，网关 Token 鉴权）：
    - `agent_register_gateway`、`agent_heartbeat`、`agent_get_config`、`agent_ack_config`、`agent_telemetry`
  - 平台 API（`api_platform`）：
    - `list_iot_gateways`（含租户、网关统计、设备/端点/点位计数、在线汇总）
  - 所有函数均固定 `search_path = pg_catalog, pg_temp`，设置 Owner，REVOKE PUBLIC 并仅授予对应执行角色。

### 后端

- `server/src/modules/iot/schemas.js`：租户/平台/Agent 请求与响应 Schema。
- `server/src/modules/iot/repository.js`：固定参数化 SQL 调用封装。
- `server/src/modules/iot/routes.js`：HTTP 路由注册：
  - 租户：`/api/tenant/tenants/:tid/iot/gateways`、`.../devices`、`.../endpoints`、`.../points`、`.../values`。
  - Agent：`POST /api/iot/agent/register`、`POST /api/iot/agent/heartbeat`、`GET /api/iot/agent/config`、`POST /api/iot/agent/config/ack`、`POST /api/iot/agent/telemetry`。
  - 平台：`GET /api/platform/iot/gateways`。
- `server/src/app.js`：注册 IoT 路由。
- `server/src/shared/errors.js`：新增 `INVALID_ENROLLMENT_CODE`、`ENROLLMENT_EXPIRED`、`GATEWAY_NOT_FOUND`、`GATEWAY_IN_USE`、`DEVICE_NOT_FOUND`、`ENDPOINT_NOT_FOUND`、`POINT_NOT_FOUND` 状态映射。
- `server/tests/iot.test.js`：端到端集成测试（网关注册、配置版本、流程绑定、遥测幂等、最新值、平台监管、租户权限拒绝、删除约束与清理）。

### Edge Agent

- 新增独立工作区包 `packages/iot-agent`：
  - `package.json`、`agent.config.example.json`
  - `src/config.js`：配置文件/环境变量加载与默认值（`cloudUrl=http://127.0.0.1:3000`、`nodeRedUrl=http://127.0.0.1:1880`、`ingestHost=127.0.0.1`、`ingestPort=1881`、`pollIntervalMs=15000`）。
  - `src/state.js`：本地状态/遥测队列 JSON 原子写入。
  - `src/cloud.js`：云端 HTTP 客户端与错误解析。
  - `src/templates.js`：内置 S7 / Modbus TCP 固定模板与 Modbus 解码（数据类型、字节序、缩放系数），生成稳定节点 ID 与受管标签。
  - `src/node-red.js`：Node-RED Admin API 客户端（`/flows`、`/flow`、`/flow/:id`、`/settings`，支持可选 Admin Token）。
  - `src/ingest-server.js`：本机采集 HTTP 入口 `POST /ingest`、`GET /health`，校验并归一化采集项。
  - `src/telemetry.js`：内存聚合 + 本地队列 + 云端批量上报、4xx 永久错误丢弃、网络/5xx 重试。
  - `src/agent.js`：注册、心跳、配置拉取、受管流程 reconcile、应用/失败回执、定时循环。
  - `src/main.js`：启动与优雅退出。
  - `tests/templates.test.js`：Modbus 解码、S7/Modbus 模板生成、禁用时不生成流程、入参归一化测试。
- 根 `package.json` 增加 `dev:agent`、`test:agent` 脚本；`.gitignore` 忽略 `.agent-state/` 与本地 `agent.config.json`。

### 前端

- 租户端 `web-tenant`：
  - `src/api/iot.js`：IoT API 封装。
  - `src/views/IotGateways.vue`：网关列表、创建/编辑/删除、注册码展示与复制、重新生成注册码、吊销 Token、同步状态与在线状态。
  - `src/views/IotDevices.vue`：设备管理、多协议端点维护、受管流程绑定展示、数据点维护（含单位、缩放系数、字节序等）。
  - `src/views/IotValues.vue`：最新值分页展示、质量与采集/接收时间、15 秒静默刷新。
  - `src/router/index.js`：注册 `/iot/gateways`、`/iot/devices`、`/iot/values` 路由与权限 meta。
- 平台端 `web-platform`：
  - `src/api/iot.js`：平台 IoT 查询封装。
  - `src/views/IotSupervision.vue`：监管汇总卡片、租户网关列表、在线/注册/同步/版本/计数展示、关键词查询与分页。
  - `src/router/index.js`：注册 `/iot` 路由与 `platform.iot` 权限 meta。

### 其他

- `AGENTS.md`：增加当前阶段不上线云端、Agent 本机默认配置、不启用 HTTPS/TLS、云端唯一配置源与受管流程约定。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V076、R__070、R__105 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；V076、R__070、R__105 均 SKIP，无重复 APPLY |
| IoT 后端集成测试 | `DEV_PASSWORD=... node --test server/tests/iot.test.js` | 1/1 通过 |
| 合同测试 | `node --test server/tests/contract/health.test.js` | 2/2 通过 |
| 全量后端测试 | `DEV_PASSWORD=... npm test` | 25/26 通过；唯一失败为 `mail-settings.test.js` 因环境未设置 `MAIL_SETTINGS_KEY` 返回 503；单独设置密钥后该测试 1/1 通过，与本次改动无关 |
| Agent 单元测试 | `npm run test:agent` | 5/5 通过 |
| 租户端生产构建 | `npm run build -w web-tenant` | 通过 |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 运行时角色默认拒绝 | psql `SET ROLE tenant_executor; SELECT count(*) FROM iot.gateways` | 返回 0 |
| 运行时角色直读拒绝 | psql `SET ROLE tenant_api; SELECT count(*) FROM iot.gateways` | `permission denied for schema iot` |
| RLS 写入默认拒绝 | psql `SET ROLE tenant_executor; INSERT INTO iot.gateways(...)` 无上下文 | `new row violates row-level security policy` |
| 租户菜单与权限 | 集成测试及平台 `/api/platform/me` | 返回 `tenant.iot.*`、`platform.iot` 菜单及对应权限 |
| 真实 Node-RED Agent 联调 | 本地 Node-RED 5.0.10 + 临时 Agent 配置 | 成功创建 2 条 `[MTAP]` 受管流程；原有「流程 1」「流程 2」保持不变；本机 `/ingest` 上报 42.5 后租户最新值返回 42.5°C；删除设备后 Agent 自动移除受管流程并回执 applied；测试数据已清理 |
| 受管流程更新 | 临时 Agent 联调：新增数据点后等待配置同步 | `PUT /flow/:id` 更新受管流程成功，S7 `vartable` 由 1 项变为 2 项；删除设备后受管流程自动移除 |
| 运行态残留检查 | psql `iot.gateways` 计数、Node-RED `/flows` 标签 | 测试网关已删除为 0；Node-RED 仅保留原有两条流程 |

## 未验证 / 后续

- **浏览器手工验收**：租户端网关/设备/点位页面、平台端监管页面的实际点击与交互需使用者手工验证。
- **真实 PLC 采集**：未连接真实 S7 / Modbus 设备验证 Node-RED 采集节点的报文与点位值；模板以本地已安装节点版本和示例 flow 结构为基础生成，实际采集依赖现场设备。
- **Agent 服务化**：未生成 Windows 服务或 Linux systemd 安装脚本；当前以 `npm run dev:agent` / `node packages/iot-agent/src/main.js` 运行。
- **HTTPS/TLS**：按当前阶段约定未实现，后续上线云端时需增加传输加密与证书配置。
- **历史与趋势**：本期仅保存最新值，无历史时序表、趋势图、告警与推送。
- **审计细化**：配置版本记录了创建人，但未接入阶段八 `audit.security_events` 的 IoT 事件编码。
- **多租户跨租户 API 集成验证**：已通过 RLS 运行时角色默认拒绝验证；尚未新增两个真实租户数据互不可见的自动化 HTTP 用例。
- 未执行 Flyway CLI 原生 validate/migrate；沿用本地 `database/scripts/migrate.mjs`。
