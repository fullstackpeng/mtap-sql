# 后端代码架构设计规范 V1.0

> 状态：设计定稿；依赖阶段一至八。Node.js 负责 HTTP、密码学和外部 I/O，PostgreSQL 负责授权、业务状态、事务与约束。本文示例未执行测试。

## 1. 技术栈与架构原则

| 项目 | 规范 |
| --- | --- |
| 运行环境 | Node.js 受支持 LTS，ESM，JavaScript |
| HTTP | Fastify，JSON Schema 请求及响应校验 |
| 数据库 | pg，三个独立连接池，无 ORM |
| 迁移 | Flyway，独立迁移凭据 |
| 日志 | Pino 结构化 JSON |
| 密码 | Argon2id，WebAuthn 库，Node crypto |
| 文件 | S3 兼容 SDK，私有对象存储 |
| 异步 | PostgreSQL outbox，独立 worker 进程 |
| 测试 | node:test、Fastify inject、真实 PostgreSQL 集成测试、pgTAP |

采用模块化单体，HTTP 进程与 worker 分开部署。禁止在 Node 中重复实现 RBAC、配额、订阅有效性等数据库业务规则；禁止 API 角色直接访问表；禁止 ORM、动态 SQL 拼接和任意函数代理。外部网络调用不放入数据库事务。

```mermaid
flowchart TD
    A[平台端 / 租户端] --> B[Fastify HTTP]
    B --> C[认证与请求校验]
    C --> D[模块路由与服务]
    D --> E[固定 SQL 函数适配器]
    E --> F[auth_api 连接池]
    E --> G[platform_api 连接池]
    E --> H[tenant_api 连接池]
    F --> I[PostgreSQL API Schema]
    G --> I
    H --> I
    I --> J[业务函数、RLS、约束、审计]
    K[独立 Worker] --> I
    K --> L[对象存储 / 邮件 / 扫描]
```

## 2. 工程目录

```text
server/
  src/
    app.js                  # buildApp，供测试注入
    main.js                 # HTTP 进程启动与关闭
    worker-main.js          # 独立 worker 入口
    config/                 # 环境变量校验
    plugins/                # db、security、request-context、errors
    modules/
      auth/
      platform/
      tenant/
      product/
      billing/
      system/
      audit/
    integrations/           # s3、mail、scanner、webauthn
    workers/                # outbox 消费、租约、处理器
    shared/                 # 错误、分页、加密、日志脱敏
  tests/
    unit/
    integration/
    contract/
  package.json
  .env.example
database/                   # bootstrap、migrations、repeatable、tests
```

模块内部采用 routes.js、schemas.js、service.js、repository.js；简单模块可省略无意义的 service，但路由不得直接拼 SQL。repository 仅调用固定 API 函数，service 编排密码学、外部服务和数据库调用，不承担业务授权。跨模块通过公开服务接口或数据库受控 helper，不跨模块读取内部表。

## 3. API 与模块边界

| 前缀 | 数据库入口 | 登录角色 |
| --- | --- | --- |
| /api/auth | api_auth | auth_api |
| /api/platform | api_platform | platform_api |
| /api/tenant | api_tenant | tenant_api |

租户目标 ID 由明确路径或统一请求头传递（本规范默认 X-Tenant-Id），它只是待验证目标，不是身份凭证。平台与租户受众由路由固定，不由请求体选择。actor、member、权限、租户状态由数据库解析。实际函数名及参数顺序以各阶段迁移契约为准。

| 模块 | 职责 |
| --- | --- |
| auth | 登录、MFA、刷新、注销、邀请认证、会话 |
| platform | 平台成员、角色、菜单、租户治理 |
| tenant | 组织、成员、岗位、租户 RBAC |
| product | 产品、功能、配额、套餐版本 |
| billing | 订阅、权益、用量、特殊授权 |
| system | 参数、字典、文件、公告、通知、outbox |
| audit | 审计查询、导出、归档、保全 |

模块按受众注册路由，禁止通用 `/execute` 或客户端指定 schema/function。OpenAPI 从 Fastify schema 生成，内部 worker 接口不进入公开文档。

## 4. 请求生命周期

```mermaid
flowchart TD
    A[接收 HTTP 请求] --> B[请求 ID / 限流 / 安全头]
    B --> C[JSON Schema 校验]
    C --> D[提取 Bearer 并计算摘要]
    D --> E[固定受众连接池调用]
    E --> F[数据库重新验证会话与目标租户]
    F --> G[权益 / RBAC / 数据范围 / RLS]
    G --> H[业务事务与审计]
    H --> I[响应序列化 / 日志]
```

Node 只提取令牌和计算 SHA-256 摘要，不能以中间件通过为由跳过数据库验证。每个 API 入口清空旧上下文，验证 audience、会话、账号版本、租户及成员，再设置事务局部 GUC；GUC 不可信任为身份。数据库函数 SECURITY DEFINER 所有权、search_path、授权按阶段一执行。

## 5. 数据库连接与事务

```javascript
import pg from 'pg'
const { Pool } = pg
export function createPools(config) {
  return Object.fromEntries(['auth', 'platform', 'tenant'].map(key => [key,
    new Pool({ connectionString: config[key], max: 10,
      connectionTimeoutMillis: 3000, idleTimeoutMillis: 30000,
      statement_timeout: 10000, application_name: `saas-${key}` })
  ]))
}
export async function withTransaction(pool, work) {
  const client = await pool.connect()
  let broken = false
  try {
    await client.query('BEGIN')
    const result = await work(client)
    await client.query('COMMIT')
    return result
  } catch (error) {
    try { await client.query('ROLLBACK') } catch { broken = true }
    throw error
  } finally { client.release(broken) }
}
```

默认单个数据库函数调用即一个事务；仅必要时使用同一 client 显式事务。禁止使用 pool.query 跨多个语句组成事务。COMMIT 网络失败可能结果未知，不自动重放非幂等操作。业务拒绝若需要提交安全事件或刷新重用撤销，数据库返回结构化失败结果并先提交，再映射 HTTP 错误，不因 Node 抛错而回滚安全状态。

连接池 max=10 是初始配置，不是生产容量承诺。总连接数按 HTTP 实例数 × 三池上限 + worker + 迁移/管理预留计算；生产启用证书验证的 TLS。长审计导出使用独立任务和受限批次，不占用普通请求事务。连接异常监听、超时和优雅关闭必须实现。

## 6. Repository 与接口契约

```javascript
import { createHash } from 'node:crypto'
export function tokenDigest(token) {
  return createHash('sha256').update(token, 'utf8').digest()
}
// 参数签名为示意，实施时以阶段六实际 SQL 函数签名为准。
export async function listRoles(pool, { digest, tenantId }) {
  const { rows } = await pool.query(
    'SELECT api_tenant.list_roles($1::bytea, $2::bigint) AS result',
    [digest, tenantId]
  )
  return rows[0].result
}
```

所有 SQL 参数化，函数名静态。禁止全局将 int8/numeric 转 Number；数据库 JSON 构建时将 BIGINT ID、精确金额及用量转字符串。时间统一 UTC ISO 8601。分页默认 20、最大 100，稳定排序与游标；游标绑定筛选条件及租户，不能作为授权依据。

统一响应 `{code, data, request_id}`；成功 code 默认 OK，错误 data 仅允许公开字段。请求 ID 由服务端生成 UUID，外部关联 ID 经校验单独记录。错误响应不暴露 SQL、堆栈、约束内部名称、令牌或哈希。

| HTTP | 语义 |
| --- | --- |
| 400 | JSON 格式错误 |
| 401 | 认证失败或失效 |
| 403 | 已认证但无权 |
| 404 | 不存在或不可见 |
| 409 | 版本、状态或幂等冲突 |
| 422 | 字段或业务参数校验失败 |
| 429 | 限流 |
| 500 | 未知内部错误 |
| 503 | 依赖不可用 |

配额错误按阶段五契约；SQLSTATE 与业务错误码建立明确白名单映射，未知错误统一 500。禁止根据数据库错误文本做业务分支。响应 schema 必须覆盖成功与失败状态，防止意外序列化敏感字段。

## 7. 认证与安全

密码哈希在 Node 使用 Argon2id，数据库存储哈希与版本；登录先获取受限快照，验证后由数据库再次检查版本并建立会话。WebAuthn 由 Node 校验 challenge、origin、RP ID、签名及计数器，数据库原子消费挑战并保存结果。平台强制 MFA，高风险近期完整认证默认 5 分钟。Token 使用 32 字节 CSPRNG，数据库仅存摘要；Refresh Cookie 两端独立名称及路径，Secure、HttpOnly、SameSite=Strict。刷新、注销验证 Origin 和 CSRF，严格轮换与重用撤销按阶段二执行。

请求 schema 使用 additionalProperties:false；ID 为正十进制字符串并校验 bigint 上界。限制请求体、上传大小、并发和超时。反向代理仅信任明确代理地址；不直接信任 X-Forwarded-For。生产同源，不开放任意 CORS。限流区分 IP、账号、操作；认证关键限流由数据库共享状态保障，多实例本地限流仅为辅助。密钥来自部署 secret，不进入 Git、普通系统参数或日志。

## 8. 文件与异步任务

上传流程：数据库预占配额并创建记录 → Node 生成受限签名 → 客户端直传私有对象存储 → Node 获取真实对象元数据 → 数据库确认并入队扫描 → worker 扫描固定对象版本 → 数据库更新状态与用量。外部失败由补偿任务处理，不能假定对象存储和数据库具有分布式原子事务。

```mermaid
flowchart LR
    A[业务事务] --> B[Outbox 同事务写入]
    B --> C[Worker 领取租约]
    C --> D[外部 I/O]
    D --> E{成功?}
    E -->|是| F[凭租约完成]
    E -->|否| G[退避重试或死信]
```

Worker 采用阶段七既定 platform_api + 独立高熵服务凭据基线，专用 worker 函数不映射 HTTP；凭据摘要存储与验证函数仍需在实施时确定。领取使用 SKIP LOCKED，短事务提交后执行 I/O，续租与完成校验 lease token；过期租约回收。外部投递至少一次，使用 event_id 作为供应商幂等键（供应商支持时），不承诺 exactly-once。任务 payload 不存原始秘密；死信重放受平台权限和审计保护。

## 9. 日志与可观测性

Pino 输出 JSON，记录 request_id、correlation_id、route、status、duration_ms、错误分类；不记录 Authorization、Cookie、密码、token digest、签名 URL、原始请求体。审计事件由数据库事务写入，应用日志不替代审计。日志保留和归档按阶段八；默认运行日志 30 天。指标至少包含请求延迟、错误率、连接池等待、队列积压、死信和扫描失败；禁止使用用户 ID 等高基数字段作为指标标签。

## 10. 配置、部署与关闭

| 配置 | 用途 |
| --- | --- |
| DATABASE_AUTH_URL | 认证池 |
| DATABASE_PLATFORM_URL | 平台池 |
| DATABASE_TENANT_URL | 租户池 |
| WORKER_SERVICE_SECRET | Worker 独立凭据 |
| S3_ENDPOINT / S3_BUCKET | 私有对象存储 |
| PLATFORM_ORIGIN / TENANT_ORIGIN | 受众对应来源校验 |
| PORT / LOG_LEVEL | 运行配置 |

启动时校验配置，缺失必需项直接失败。迁移由独立 CI/CD 作业执行，HTTP 启动不自动迁移。健康检查区分 liveness 与 readiness；readiness 检查必要依赖且不暴露内部详情。SIGTERM 停止接收请求、停止领取任务、等待有界在途工作、关闭连接池；超时任务由租约回收。生产采用非 root 容器、只读文件系统（必要临时目录例外）、独立 HTTP/worker 部署。迁移采用 expand/contract，应用回滚不依赖破坏性数据库降级。

## 11. 测试与验收

| 测试 | 验收标准 |
| --- | --- |
| 单元 | 摘要、错误映射、校验、外部适配器 |
| HTTP | Fastify inject 验证 schema、状态码、脱敏 |
| 数据库 | 使用真实 API 角色验证函数授权、RLS、联合外键 |
| 并发 | 刷新轮换、配额、所有者保护、幂等、队列租约 |
| 隔离 | 伪造 tenant ID、actor、GUC、跨受众令牌均失败 |
| 故障 | 外部超时、提交结果未知、worker 崩溃可安全恢复 |
| 迁移 | 空库初始化及旧版本升级通过 |
| CI | lint、单测、集成、pgTAP、依赖安全检查通过 |

## 12. 实施顺序与待验证事项

先搭建 Fastify app、配置、三池、错误及日志插件；再实现认证模块并联调平台/租户受众；随后按阶段三至八实现各模块，最后 worker、部署与端到端测试。本文自主选定 ESM、模块化单体、JSON Schema、node:test、默认池大小与租户目标请求头。现有阶段文档中的函数签名、错误码、worker 凭据实现仍需在 SQL 实施前统一核对；本文不宣称已完成可执行后端或数据库迁移。
