# AGENTS.md

本文件适用于整个仓库。当前仓库以设计文档为主，文档中的工程目录、SQL 和接口示例是实施依据。开始修改前，先核对实际代码、迁移序列和相关设计章节。

## 本地数据库（开发环境）

- 本项目**强制且唯一**使用数据库 `mtap-sql`。禁止读取、写入或引用其他数据库，代码中不得出现其他数据库名称。
- psql 客户端：`C:\Users\FTI-HB71\AppData\Local\com.tinyapp.DBngin\Binaries\postgresql\18.4\bin\psql.exe`
- 连接参数：`host=127.0.0.1`、`port=5432`、`dbname=mtap-sql`、`user=postgres`、`sslmode=disable`，无密码。
- 本地工具版本：PostgreSQL 18.4、Node.js 24.19.0、npm 11.17.0、OpenJDK 21（Flyway CLI 未安装，需要时另行准备）。

## 当前阶段约定（IoT 边缘代理）

- 当前阶段**暂不上线云端**：平台与 IoT Edge Agent 均按本地/内网开发环境运行，默认云端地址为 `http://127.0.0.1:3000`，Agent 本地采集入口为 `http://127.0.0.1:1881/ingest`，本地 Node-RED 地址为 `http://127.0.0.1:1880`。
- 本阶段不实现 HTTPS/TLS 传输层安全，仅保留网关 Token、租户权限与 RLS；后续上线云端时再统一补充 TLS 反向代理与证书方案。
- 云端是 IoT 配置的唯一来源，Agent 仅管理带 `[MTAP]` 标识的 Node-RED 受管流程，不修改租户自建流程。
- Agent 运行时配置与本地状态文件不入库、不提交；示例配置见 `packages/iot-agent/agent.config.example.json`。

## 实现记录（强制执行）

- 每一次实现（哪怕只是局部功能或一个小框架）都必须**在实现目录中新建一份独立的 Markdown 文档**，记录本批实现的功能、范围、设计依据、落地的文件、数据库迁移版本、接口签名、验证结果与未验证项。
- 实现记录统一保存在 `docs/implementations/`，文件名按 `NNN-简短主题.md` 顺序编号（如 `001-initial-framework.md`），编号只增不改。
- **禁止在一份文件中更新不同实现内容**：不同批次的实现必须各写一份新文档；已生成的实现记录不得被后续实现内容覆盖或合并，只允许修正笔误、补充本批内容的验证结果。
- 每批实现的代码改动范围必须与对应实现记录一致；提交/汇报时先列出本次新增的实现记录文件，再列出代码改动。
- 实现记录是交付物的一部分，缺少实现记录的实现视为未完成。

## 设计依据

同阶段有多个定稿时，实施默认采用 V1.1。跨阶段修改同时检查调用方契约、依赖顺序和各文档的验收条目。若发现契约冲突，在修改说明中列明冲突及采用的依据。

| 主题 | 实施文档 |
| --- | --- |
| 数据库基础、命名、角色、迁移 | [01 数据库基础](docs/01-database-foundation-final.md) |
| 全局账号、凭证、会话 | [02 统一认证](docs/02-auth-design-final.md) |
| 平台成员、授权、菜单 | [03 平台 RBAC](docs/03-platform-rbac-design-final.md) |
| 租户生命周期、组织、邀请与交接 | [04 租户与组织](docs/04-tenant-organization-design-final.md) |
| 套餐版本、订阅周期、权益与配额 | [05 产品订阅 V1.1](docs/05-product-subscription-design-final-v1.1.md) |
| 租户授权、数据范围、RLS | [06 租户 RBAC V1.1](docs/06-tenant-rbac-isolation-design-final-v1.1.md) |
| 参数、字典、文件、通知、Outbox | [07 系统公共能力 V1.1](docs/07-system-common-design-final-v1.1.md) |
| 审计事件、日志、查询与归档 | [08 日志与审计](docs/08-logging-audit-design-final.md) |
| 平台端与租户端页面、交互及工程约定 | [09 前端设计](docs/09-frontend-design-final.md) |
| Fastify 模块、API、连接池与部署 | [10 后端架构](docs/10-backend-architecture-design-final.md) |

## 数据库与迁移

- PostgreSQL 和 PL/pgSQL 负责业务授权、状态转换、数据约束及事务。按业务职责划分 Schema。业务对象使用全限定名，API 函数放在对应的 api_auth、api_platform、api_tenant Schema。
- 常规实体使用 BIGINT GENERATED ALWAYS AS IDENTITY，纯关联表按设计使用联合主键。跨层传输 BIGINT ID 时使用字符串，数据库构造 JSONB 时显式转为 TEXT。时间列使用 TIMESTAMPTZ，状态及删除规则按对象契约实现。
- 共享表通过 tenant_id 标识归属。租户内关联使用包含 tenant_id 的联合外键。租户数据表启用 ENABLE/FORCE RLS，无可信上下文时默认拒绝。RLS、业务 RBAC 和数据范围检查均须落实。
- 运行时数据库角色仅获得对应 API Schema 的 USAGE 和指定函数的 EXECUTE。SECURITY DEFINER 固定 search_path 为 pg_catalog, pg_temp，引用对象时使用全限定名，并撤销 PUBLIC EXECUTE。租户 API 入口重新验证会话及目标租户成员身份，再设置事务局部上下文。预设 GUC 值和客户端提交的标识均不能作为身份凭证。
- Flyway 版本迁移接续实际序列。表、约束、权限结构、RLS 和内置种子走 Versioned，已发布的版本脚本保持原样。视图和兼容的函数实现走 Repeatable。版本迁移依赖的新函数须提前创建，函数签名和依赖的不兼容变更通过 Versioned 处理。Bootstrap、开发种子和测试独立于生产迁移。

## 后端与跨模块变更

- 使用 Node.js LTS、ESM、JavaScript、Fastify 和 pg。认证、平台、租户分别使用独立连接池。通过固定、参数化的 SQL 调用授权函数，禁止使用 ORM、动态 SQL 拼接或通用函数代理。
- 使用 JSON Schema 校验请求与响应，按文档映射业务错误。显式事务使用同一 client，失败时回滚并释放连接。提交结果未知时禁止自动重放非幂等操作。外部 I/O 放在数据库事务之外，异步投递遵循 Outbox 的租约和幂等契约。
- 账号、平台身份、租户成员身份、订阅权益和业务权限分别按所属模块校验。套餐权益、配额消耗、资源写入及相关审计遵循领域文档的锁顺序和事务边界。
- 审计事件使用阶段八的编码、数据契约与权限设计。需随业务提交的事件写入同一事务。业务回滚后仍需保留的失败记录走文档规定的独立路径。日志、审计及任务载荷按契约脱敏，禁止写入明文密码或令牌。

## 前端

- web-platform 与 web-tenant 独立构建和部署，各自同源代理 /api，隔离登录受众、Cookie 和运行时状态。
- 使用 Vue 3 Options API、JavaScript、Vite、Element Plus、Vue Router、Pinia Option Store 和统一的 Axios 客户端。菜单、路由守卫与按钮权限按接口结果呈现，实际授权由服务端执行。ID 保持字符串类型。

## 验证

- 数据库变更验证 Flyway 全新安装与历史版本升级，按影响范围运行 pgTAP 和真实 PostgreSQL 集成测试。使用实际运行时角色验证默认拒绝、跨租户隔离和授权边界，并覆盖相关事务回滚、并发及幂等场景。
- 后端使用 node:test 和 Fastify inject 验证 HTTP 契约。前端变更以受影响应用的生产构建通过为验收条件，并提供相关的测试代码示例。页面交互由使用者手动验证，发现问题后反馈。前端测试示例供参考，无需为此引入自动化测试框架、测试脚本或 CI 测试任务。
- 按仓库实际存在的脚本运行检查，并报告实际执行的检查及未验证项。
