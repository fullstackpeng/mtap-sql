# 第八阶段：日志与审计体系设计规范 V1.0

> 状态：设计定稿；适用范围：SaaS 平台端、租户端、认证服务、异步 Worker。本文是实施契约，不代表 SQL 已部署或测试通过。

## 8.1 目标与边界

沿用 Vue 3 Options API / JavaScript / Element Plus、Fastify + pg、PostgreSQL SQL / PL/pgSQL、Flyway，无 ORM。沿用前三个 API 连接池及九角色基线。业务授权、审计生成与事务一致性由数据库负责；Node.js 负责请求关联、运行日志、外部归档及告警投递。审计记录不是调试日志，也不是事件溯源系统；业务表仍是业务状态的权威来源。

| 类别 | 权威存储 | 写入方式 | 默认保留 |
|---|---|---|---|
| 登录与安全事件 | audit.security_events（复用） | 认证事务或受控独立事务 | 180 天 |
| 平台操作审计 | audit.platform_operations | 业务事务 | 365 天 |
| 租户操作审计 | audit.tenant_operations | 业务事务 | 365 天 |
| RBAC、组织、订阅事件 | 原模块事件表 | 原业务事务 | 365 天 |
| 审计访问、导出及归档控制事件 | audit.control_events | 受控事务 | 365 天 |
| HTTP 请求及异常日志 | Pino JSON stdout / 日志采集端 | 请求生命周期 | 30 天 |
| Worker 运行日志 | Pino JSON stdout | 任务生命周期 | 30 天 |
| 数据库运行日志 | PostgreSQL 日志采集 | 数据库配置 | 30 天 |

保留期为工程默认值，不代表法定期限。归档包含在保留期内；有合法保全要求时暂停删除。客户合同、隐私法规及合规要求须在上线前核定。日志不得用于保存密码、令牌或完整业务请求体。

```mermaid
flowchart TD
  F[Fastify / Worker] -->|请求关联| DB[受控 PL/pgSQL API]
  DB -->|同一事务| B[业务数据]
  DB -->|同一事务| A[操作审计与模块事件]
  F -->|JSON stdout| L[日志采集与检索]
  A --> Q[统一授权审计查询]
  A --> R[受控归档任务]
  R --> S[私有归档对象存储]
  L --> M[监控与告警]
```

## 8.2 事件编码与统一契约

事件编码使用 `域.模块.动作`，与 `端:模块:操作` 权限编码分离；目录由迁移管理，禁止调用方自由指定事件类型。例：`auth.session.login`、`platform.tenant.suspend`、`tenant.member.invite`、`billing.subscription.renew`、`system.file.delete`、`audit.export.download`。

| 字段 | 类型 | 规则 |
|---|---|---|
| request_id | UUID | 服务端生成；一次 HTTP 请求或一次后台执行 |
| correlation_id | UUID | 跨请求或异步链路关联；内部可信传播 |
| event_type | TEXT | 固定目录编码 |
| outcome | TEXT | success / failure / denied |
| actor_type | TEXT | user / service / anonymous |
| actor_user_id | BIGINT? | 经数据库认证的历史用户 ID |
| actor_member_id | BIGINT? | 经数据库确认的历史成员 ID |
| actor_service | TEXT? | 受控服务身份编码 |
| target_type | TEXT? | 受控资源类型 |
| target_id | TEXT? | 历史资源标识，不作动态 SQL |
| reason_code | TEXT? | 受控错误或业务原因编码 |
| before_data / after_data | JSONB? | 按事件白名单投影的变更字段 |
| details | JSONB | 非秘密补充字段，默认空对象 |
| created_at | TIMESTAMPTZ | 数据库生成的事件时间 |

用户 ID 不由前端提供，系统操作不得伪造用户。user 类型必须有用户 ID，service 必须有服务编码且无用户 ID，anonymous 不得有用户或服务身份。成员 ID 的语义由事件受众决定。历史标识不设置级联删除外键；租户 ID 在写入时验证归属，历史事件不因成员删除而消失。时间统一 UTC；API 中 BIGINT 转字符串。请求 ID 仅用于关联，不能作为认证凭据或业务幂等键。

### 事件目录示例

| 事件 | 归属 | 级别 | 必须记录 |
|---|---|---|---|
| auth.session.login | security_events | info / warn | 结果、来源、原因码 |
| auth.session.refresh_reuse | security_events | critical | 会话标识、撤销结果 |
| platform.tenant.suspend | platform_operations | warn | 租户、状态变更、操作者 |
| platform.rbac.grant | platform.rbac_events | critical | 授权差异、审批关联 |
| tenant.member.invite | tenant.organization_events | info | 目标成员、结果 |
| tenant.rbac.grant | tenant.rbac_events | warn | 权限与数据范围差异 |
| billing.subscription.renew | billing.subscription_events | info | 周期、版本、结果 |
| system.parameter.update | 对应端 operations | warn | 参数编码、脱敏差异 |
| audit.export.download | control_events | warn | 导出编号、范围、操作者 |

事件严重程度由目录确定，不接受客户端覆盖。普通成功读取不逐条写审计；敏感读取、权限拒绝、高风险操作、导出、配置变更必须记录。对于高频拒绝，允许按安全策略聚合非关键重复事件，但不得采样关键安全事件。

## 8.3 数据库结构

新增 6 张表，复用已有安全事件及四张模块事件表。所有新增对象位于 audit Schema，表所有者为 db_owner。ID 表示 BIGINT GENERATED ALWAYS AS IDENTITY；TS 表示 TIMESTAMPTZ；J 表示 JSONB；? 表示可空，其余 NOT NULL。约束命名沿用阶段一。事件表只追加，无 updated_at、软删除字段或普通更新接口。

### audit.platform_operations

| 字段 | 类型 | 约束与用途 |
|---|---|---|
| id | ID | 与 created_at 组成主键 |
| created_at | TS | 默认 clock_timestamp()，分区键 |
| request_id | UUID | 请求关联 |
| correlation_id | UUID? | 跨链路关联 |
| event_type | TEXT | 受控事件编码 |
| outcome | TEXT | CHECK 三种结果 |
| actor_type | TEXT | CHECK 三种主体 |
| actor_user_id | BIGINT? | 历史用户 |
| actor_member_id | BIGINT? | 历史平台成员 |
| actor_service | TEXT? | 服务身份 |
| target_tenant_id | BIGINT? | 被管理租户；不是租户端可见性依据 |
| target_type | TEXT? | 资源类型 |
| target_id | TEXT? | 资源标识 |
| reason_code | TEXT? | 结果原因 |
| before_data | J? | 白名单快照 |
| after_data | J? | 白名单快照 |
| details | J | 默认空对象 |

索引：(created_at,id)、(actor_user_id,created_at,id)、(event_type,created_at,id)、(target_tenant_id,created_at,id)、(request_id)。不开放租户查询该表。

### audit.tenant_operations

复用 platform_operations 的公共字段，删除 target_tenant_id，增加 tenant_id BIGINT NOT NULL；actor_member_id 表示当前租户成员。写入时校验租户与成员关系。主键 (created_at,id)，历史标识不作跨租户业务外键目标。

| 索引 | 用途 |
|---|---|
| (tenant_id,created_at DESC,id DESC) | 租户时间线 |
| (tenant_id,actor_user_id,created_at DESC,id DESC) | 按用户查询 |
| (tenant_id,event_type,created_at DESC,id DESC) | 按事件查询 |
| (tenant_id,request_id) | 请求关联 |

启用 ENABLE + FORCE RLS；分区子表禁止直接访问，显式检查子表权限。租户端不允许查询其他租户，即使已知事件 ID。

### audit.control_events

| 字段 | 类型 | 约束与用途 |
|---|---|---|
| id | ID | 与 created_at 组成主键 |
| created_at | TS | 分区键 |
| request_id | UUID | 请求关联 |
| audience | TEXT | platform / tenant / service |
| tenant_id | BIGINT? | tenant 受众必填；平台目标另存 details |
| actor_type | TEXT | user / service / anonymous |
| actor_user_id | BIGINT? | 历史用户 |
| actor_member_id | BIGINT? | 历史成员 |
| actor_service | TEXT? | 服务身份 |
| event_type | TEXT | 查询、导出、归档、保全、清理等 |
| outcome | TEXT | success / failure / denied |
| target_id | TEXT? | 导出或归档标识 |
| details | J | 白名单数据 |

索引：(audience,tenant_id,created_at,id)、(request_id)、(event_type,created_at)。混合受众是明确例外，RLS 按 audience 和 tenant_id 同时约束；租户仅见本租户受众记录。审计查询产生控制事件，但内部写入不得递归触发审计。

### audit.export_jobs

| 字段 | 类型 | 约束与用途 |
|---|---|---|
| id | ID | PK |
| audience | TEXT | platform / tenant |
| tenant_id | BIGINT? | tenant 必填，platform 必须为空 |
| requested_by | BIGINT | 历史用户 ID |
| requested_member_id | BIGINT | 历史成员 ID |
| filters | J | 经验证的查询条件 |
| status | TEXT | pending / running / ready / failed / expired / cancelled |
| request_id | UUID | 创建请求 |
| object_key | TEXT? | 私有对象路径 |
| sha256 | TEXT? | 文件完整性摘要 |
| row_count | BIGINT? | 实际记录数，非负 |
| error_code | TEXT? | 安全错误编码 |
| expires_at | TS | 导出有效期 |
| created_at | TS | 默认 now() |
| updated_at | TS | 公共更新时间触发器 |
| version | BIGINT | 默认 1，乐观锁 |

索引：(audience,tenant_id,requested_by,created_at)、(status,expires_at)。RLS 同时校验受众与租户；导出任务不作为授权快照，执行及下载必须重新验证当前权限。

### audit.archive_manifests

| 字段 | 类型 | 约束与用途 |
|---|---|---|
| id | ID | PK |
| source_code | TEXT | 固定来源目录 |
| range_start | TS | 包含起点 |
| range_end | TS | 不包含终点，必须大于起点 |
| status | TEXT | pending / verified / detached / purged / failed |
| object_key | TEXT? | 私有归档对象 |
| sha256 | TEXT? | 对象摘要 |
| row_count | BIGINT? | 非负 |
| format_version | INTEGER | 正整数 |
| verified_at | TS? | 独立校验时间 |
| purge_after | TS | 最早清理时间 |
| created_at | TS | 默认 now() |
| updated_at | TS | 公共触发器 |

UNIQUE(source_code,range_start,range_end)。仅受控维护服务可写；平台普通管理员不得读取对象密钥或修改归档状态。归档覆盖区间不得重叠，维护函数在来源锁内验证。

### audit.retention_holds

| 字段 | 类型 | 约束与用途 |
|---|---|---|
| id | ID | PK |
| source_code | TEXT | 固定来源或 all |
| tenant_id | BIGINT? | 空表示来源全局保全 |
| range_start | TS | 包含起点 |
| range_end | TS | 不包含终点 |
| reason_code | TEXT | 受控原因 |
| case_reference | TEXT | 非秘密工单引用 |
| created_by | BIGINT | 经认证平台操作者 |
| approved_by | BIGINT | 独立审批人，不等于创建人 |
| created_at | TS | 默认 now() |
| released_at | TS? | 解除时间 |
| released_by | BIGINT? | 解除操作者 |
| release_approved_by | BIGINT? | 独立审批人 |

区间 CHECK、解除字段一致性 CHECK；索引(source_code,tenant_id,range_start,range_end) WHERE released_at IS NULL。保全不自动过期；解除需要双人审批。创建、解除和清理共用维护锁，防止并发删除。保全范围命中共享分区时保守保留整个分区及其归档对象。

```mermaid
erDiagram
  PLATFORM_OPERATIONS {
    bigint id PK
    timestamptz created_at PK
    uuid request_id
  }
  TENANT_OPERATIONS {
    bigint id PK
    timestamptz created_at PK
    bigint tenant_id
  }
  CONTROL_EVENTS {
    bigint id PK
    timestamptz created_at PK
    text audience
  }
  EXPORT_JOBS {
    bigint id PK
    bigint tenant_id
    text status
  }
  ARCHIVE_MANIFESTS {
    bigint id PK
    text source_code
  }
  RETENTION_HOLDS {
    bigint id PK
    text source_code
  }
```

图中仅展示新增实体；它们通过历史标识、来源编码和受控维护函数关联，不虚构物理外键。

## 8.4 与前七阶段集成

| 来源 | 接入方式 |
|---|---|
| audit.security_events | 保留阶段二字段、180 天保留策略；登录日志从该表筛选 |
| platform.rbac_events | 保留原表，统一查询适配 |
| tenant.organization_events | 保留原表，统一查询适配 |
| billing.subscription_events | 保留原表，统一查询适配 |
| tenant.rbac_events | 保留原表，统一查询适配 |
| system.outbox_attempts | 运行诊断，不混入安全审计；沿用阶段七保留策略 |
| system 参数、字典、文件、公告 | 新操作事件写入对应端 operations |

同一业务事件只写一个权威事件表，不复制到 operations。一次请求可以产生多个不同事件。统一查询通过固定 UNION ALL 投影各来源的公共字段，返回 source_code、source_id、created_at、event_type、outcome、actor、target、request_id；缺失字段返回 null，不推测历史信息。各来源 ID 独立，统一事件标识采用 source_code + created_at + source_id。现有模块事件表的实际字段和保留约束在迁移时逐项适配，不直接改名或删除。

全局认证事件不因用户属于某租户就向该租户披露；租户端仅查询明确归属于当前租户且允许披露的事件。阶段二安全事件缺少可信 tenant_id 时不进入租户查询。平台跨租户审计需要专门权限及访问理由，不能凭平台成员身份直接查询。

## 8.5 事务一致性与失败记录

成功操作：认证、权限、权益、业务写入、审计写入在同一事务；审计失败必须回滚关键业务操作。预期拒绝：返回结构化结果，提交必要的失败事件及限流计数，再由 Fastify 映射 HTTP 状态。意外异常：回滚业务事务，使用独立受控入口记录安全的失败摘要；独立入口重新认证，不信任前端传入的 actor 或 tenant_id。认证无法确认时记录 anonymous，不泄露账号存在性。

```mermaid
flowchart TD
  A[请求] --> B[数据库认证与授权]
  B -->|允许| C[业务变更]
  C --> D[同事务写审计]
  D --> E[提交]
  B -->|预期拒绝| F[记录拒绝与计数]
  F --> G[提交并返回错误]
  C -->|异常| H[回滚]
  D -->|异常| H
  H --> I[独立失败记录与运行告警]
```

独立失败日志不保证与已回滚事务原子一致；数据库完全不可用时只剩外部运行日志，应触发告警。不得声称所有失败都能持久化到数据库。数据库重试仅对明确可重试错误及幂等操作执行，审计随业务提交，不额外重复写成功事件。

## 8.6 权限与 RLS

| 身份 | 审计权限 |
|---|---|
| auth_api / platform_api / tenant_api | 仅逐函数 EXECUTE，无直接表权限 |
| auth_executor | 认证安全事件追加 |
| platform_executor | 平台操作追加、授权查询及受控管理函数 |
| tenant_executor | 本租户操作追加及授权查询 |
| db_owner | 对象所有权；不用于应用运行 |
| db_migrator | 受控迁移及维护，不作为常驻应用凭据 |
| db_readonly | 不默认授予审计表访问 |

内部写入函数不开放给 API 角色；仅业务函数按固定事件类型调用。函数 SECURITY DEFINER、固定 search_path = pg_catalog, pg_temp，完全限定对象名，撤销 PUBLIC EXECUTE。executor 不拥有表、无 BYPASSRLS。沿用阶段六经过数据库验证的租户上下文；禁止把可由调用者设置的 GUC 单独当作认证依据。查询入口每次验证 access token 摘要、受众、成员状态、权限、数据范围；平台高风险访问要求 MFA 和最近 5 分钟完整认证。

| 权限编码 | 用途 |
|---|---|
| platform:audit:list | 平台审计查询 |
| platform:audit:security | 全局安全事件查询 |
| platform:audit:cross_tenant | 跨租户事件查询 |
| platform:audit:export | 导出 |
| platform:audit:retention | 保全与维护审批 |
| tenant:audit:list | 租户审计查询 |
| tenant:audit:export | 本租户导出 |

权限目录通过迁移增加；复用阶段三既有 audit:list 权限语义，不创建同义重复项。租户审计为基础管理能力，不依赖普通产品功能权益；仍校验租户及成员状态，暂停租户的合规取证由受控平台流程处理。租户审计权限只允许 all 数据范围（仅本租户），普通成员不默认获得。审计员只读；导出单独授权。审计查询不能自动授予归档对象访问权限。

### 分区 DDL 示例

以下为结构片段，非完整迁移；完整字段按 8.3 补齐，RLS 策略依赖阶段六上下文函数。

```sql
CREATE TABLE audit.tenant_operations (
    id bigint GENERATED ALWAYS AS IDENTITY,
    tenant_id bigint NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    request_id uuid NOT NULL,
    event_type text NOT NULL,
    outcome text NOT NULL,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    CONSTRAINT pk_tenant_operations PRIMARY KEY (created_at, id),
    CONSTRAINT ck_tenant_operations_outcome
        CHECK (outcome IN ('success', 'failure', 'denied'))
) PARTITION BY RANGE (created_at);
ALTER TABLE audit.tenant_operations OWNER TO db_owner;
ALTER TABLE audit.tenant_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit.tenant_operations FORCE ROW LEVEL SECURITY;
REVOKE ALL ON audit.tenant_operations FROM PUBLIC;
CREATE INDEX idx_tenant_operations_timeline
    ON audit.tenant_operations (tenant_id, created_at DESC, id DESC);
```

未创建策略前默认拒绝；不得为解决权限错误而临时开放 USING (true) 给 tenant_executor。平台跨租户策略与租户策略分开，平台入口必须先验证专门权限。测试必须以真实 API LOGIN 角色执行，而非 superuser。

## 8.7 查询、分页与导出

默认查询最近 7 天，单次时间窗口最大 31 天；分页默认 50，最大 200。采用 keyset pagination，排序键 (created_at,source_code,source_id) 全部降序；游标绑定筛选条件和受众，服务端签名或严格校验，不依赖 OFFSET。时间窗口为 [from,to)，限制最大查询耗时；仅允许固定筛选字段和排序，禁止拼接用户 SQL。查询结果可能因并发提交产生迟到事件，不承诺跨页事务快照；导出采用独立一致性快照，限制持续时间及行数。

| HTTP 路径（对应端前缀） | 数据库函数 | 约束 |
|---|---|---|
| GET /audit/events | list_audit_events | 受众、范围、游标 |
| GET /audit/events/:source/:id | get_audit_event | 同时传 created_at 定位 |
| GET /audit/security | list_security_events | 仅平台安全权限 |
| POST /audit/exports | create_audit_export | 独立导出权限、原因 |
| GET /audit/exports/:id | get_audit_export | 申请者及当前权限 |
| POST /audit/exports/:id/download | authorize_audit_download | 重新授权、控制事件 |
| POST /audit/exports/:id/cancel | cancel_audit_export | 状态及归属 |

函数分别位于 api_platform、api_tenant；安全事件入口仅平台端。统一响应 `{code,data,request_id}`，ID 字符串。导出返回 202，复用阶段七 outbox，默认每任务最多 100000 行、每申请人同时 2 个任务、文件保留 24 小时。Worker 领取后重新验证申请者状态和权限；不保存原始 access token。后台服务凭据按阶段七受控验证，导出执行身份不得冒充用户。权限撤销时停止未完成任务并禁止下载；已签发短期 URL 无法保证即时撤销，因此默认通过授权下载代理传输敏感导出，避免长期链接。

导出 CSV UTF-8，防止公式注入（以 =、+、-、@、制表符或回车开头的单元格按文本处理），或 JSON Lines。文件存储私有桶，独立于普通租户文件配额；记录 SHA-256、行数、筛选条件和操作者。过期清理对象及任务元数据中的对象路径，保留必要控制事件。下载审计记录授权与实际传输结果，不把授权成功等同于完整下载成功。

## 8.8 Node.js 运行日志

采用 Fastify 内置 Pino；生产输出 JSON stdout，由部署环境采集，不在业务事务写 HTTP 日志表。默认 info，开发 debug；error 记录安全错误码及受控堆栈，生产禁止记录原始 SQL 参数、请求体、响应体、Cookie、Authorization、密码、验证码、令牌及摘要。使用字段白名单为主、redact 为补充；异常对象也不得直接序列化，因为 message/stack 可能含敏感参数。

| 字段 | 含义 |
|---|---|
| time / level | UTC 时间及级别 |
| service / environment / version | 服务标识 |
| request_id / correlation_id | 链路关联 |
| method / route | HTTP 方法与路由模板，不记录原始 URL 查询串 |
| status_code / duration_ms | 状态码与耗时 |
| error_code | 安全错误码 |
| tenant_id / actor_user_id | 仅可信认证后按需记录 |
| event_id / attempt | Worker 事件与尝试次数 |

```javascript
import Fastify from 'fastify';
import { randomUUID } from 'node:crypto';

const app = Fastify({
  genReqId: () => randomUUID(),
  requestIdHeader: false,
  disableRequestLogging: true,
  logger: {
    level: process.env.LOG_LEVEL || 'info',
    redact: {
      paths: ['req.headers.authorization', 'req.headers.cookie',
        'password', 'access_token', 'refresh_token', 'token_digest'],
      remove: true
    }
  }
});
app.addHook('onRequest', async (req, reply) => {
  reply.header('x-request-id', req.id);
});
app.addHook('onResponse', async (req, reply) => {
  req.log.info({
    request_id: req.id,
    method: req.method,
    route: req.routeOptions?.url ?? 'unmatched',
    status_code: reply.statusCode,
    duration_ms: reply.elapsedTime
  }, 'http.completed');
});
app.setErrorHandler((err, req, reply) => {
  const status = Number.isInteger(err.statusCode) &&
    err.statusCode >= 400 && err.statusCode <= 599 ? err.statusCode : 500;
  const code = status >= 500 ? 'INTERNAL_ERROR' : 'REQUEST_FAILED';
  req.log[status >= 500 ? 'error' : 'warn']({
    request_id: req.id, error_code: code, status_code: status
  }, 'http.failed');
  reply.code(status).send({ code, data: null, request_id: req.id });
});
```

示例仅为日志基线，业务错误映射、认证上下文和启动逻辑由现有服务补齐。可信反向代理地址白名单配置 trustProxy，禁止无条件信任 X-Forwarded-For。IP 仅安全事件按必要性保存，普通运行日志默认不记录；User-Agent 截断并过滤控制字符。禁止以 request_id、用户 ID、租户 ID 作为监控指标标签，避免高基数。

## 8.9 分区、归档与保留

新增三个高增长事件表采用 UTC 月度 RANGE 分区；预建当前月及未来 3 个月分区，定时检查缺失。禁止默认分区掩盖维护失败；关键审计插入失败则业务回滚并告警。分区主键必须包含分区键，事件 ID 不单独声明全局唯一约束。既有事件表先保留结构，按实际容量决定是否迁移分区；不得直接 ALTER 普通表为分区表。迁移采用新表、回填、校验、受控切换及回滚方案。

默认在线保留 90 天，之后可归档至私有对象存储，直到各来源总保留期结束；低量旧表可在线保留完整期限。归档不是备份。归档格式 JSONL + gzip，包含 schema_version、来源、时间区间、记录数和摘要；对象加密、独立访问策略、可选对象锁。在线查询默认仅查在线数据，历史归档由专门审批的异步取证流程读取，不将对象直接暴露给租户。

归档流程：冻结已结束分区的写入边界 → 生成对象 → 校验记录数及 SHA-256 → 写 verified 清单 → 在维护锁内重新检查保全及分区边界 → 受控 detach/drop → 记录控制事件。归档前须确保无迟到写入；事件时间由数据库生成，维护时锁定目标分区并校验最终内容，长事务或补录不得绕过。对象上传与数据库事务无法原子提交，使用清单状态及幂等对象键恢复，失败不得删除源数据。到期删除对象前再次检查保全、对象锁和备份策略。共享分区存在任何保全则整体保留；不承诺逐租户即时物理删除。

清理维护由受控运维任务执行，不开放给普通 API，不让常驻 Worker 持有 db_migrator 凭据。归档 Worker 仅通过受控函数读取指定批次和提交清单；DDL 分区维护由独立部署运维流程执行。阶段七服务凭据机制尚需实施，未完成前禁止开放归档 Worker。所有保全、清理、归档恢复操作写 control_events，禁止通过通用删除接口执行。

## 8.10 防篡改、隐私与监控

应用角色无 UPDATE/DELETE/TRUNCATE 审计权限；仅维护流程按保留策略清理。数据库超级用户和对象所有者仍具备修改能力，追加写不等于绝对不可篡改。生产建议独立归档账户、对象锁、外部日志采集及独立备份，摘要用于完整性校验，不等同于数字签名或可信时间戳。若要求强不可抵赖，需额外引入独立签名密钥与外部锚定，本期不实现全局哈希链以避免串行写入瓶颈。

快照按事件字段白名单构造，不使用整行 to_jsonb 直接记录。敏感参数只记录编码与是否变更；禁止密码、哈希、WebAuthn 凭据、令牌摘要、签名 URL、密钥及完整个人资料。单事件 details 建议最大 8 KiB，超限时保留必要字段并标记 truncated，不截断 JSON 字符串。历史身份展示优先最小标识；账号关闭后按阶段二清理个人信息，审计保留须有合法依据。

| 指标 | 初始告警条件 |
|---|---|
| audit_write_failure_total | 任意关键写入失败立即告警 |
| audit_partition_days_remaining | 小于 30 天 |
| archive_verify_failure_total | 任意校验失败 |
| archive_pending_age_seconds | 超过 24 小时 |
| http_5xx_ratio | 5 分钟超过 1%，且请求数至少 100 |
| http_request_duration | p95 超过 1 秒持续 10 分钟（初始值） |
| outbox_dead_total | 新增死信告警 |
| log_ingestion_lag_seconds | 超过 5 分钟 |

阈值为初始工程基线，按实际 SLO 调整。告警投递复用 outbox 或外部监控；数据库不可用告警必须由外部监控发出。PostgreSQL 生产禁止 log_statement=all，慢查询日志须评估 SQL 字面量和绑定参数泄露；优先使用 pg_stat_statements 聚合统计，启用扩展需独立运维审批。运行日志采集器故障不应阻塞普通请求，但关键数据库审计失败必须阻断对应写操作。

## 8.11 前端与部署

平台端：操作审计、安全事件、跨租户审计、导出任务、保全管理。租户端：本租户审计、导出任务。Vue 3 Options API + Element Plus 表格、时间范围、事件筛选、详情抽屉、游标分页；敏感字段不传前端，不依赖前端隐藏。菜单及按钮由阶段三/六权限目录控制。详情 JSON 以纯文本渲染，禁止 v-html 渲染日志内容。

部署目录沿用 monorepo：`database/migrations`、`database/repeatable`、`database/tests`、`server`、`web-platform`、`web-tenant`、`deploy`、`docs`。日志采集默认采用部署环境 stdout 采集及集中检索，暂不强制引入 Elasticsearch、Kafka 或独立审计微服务；生产需实际配置日志采集、访问控制和保留期，stdout 本身不提供持久化保证。

## 8.12 迁移顺序与验收

1. 核对前七阶段事件表、权限目录、租户上下文及现有 Flyway 历史。
2. 创建六张新增表、索引、分区、约束、RLS 及最小权限。
3. 增加固定事件目录映射和内部追加函数，接入业务事务。
4. 创建统一查询投影及两端授权 API，接入控制事件。
5. 接入导出 outbox、服务凭据、私有存储和清理流程。
6. 部署分区维护、归档保全及外部日志采集监控。
7. 执行 pgTAP、Fastify 集成测试、并发及故障注入测试，通过后上线。

Flyway 版本号按实际历史分配，不预设冲突编号；Versioned 管理结构与数据迁移，Repeatable 管理函数实现。涉及权限或旧事件结构变更须兼容旧应用版本，先扩展后切换再收缩。回滚优先修复前进，不通过删除审计数据回滚应用。

| 验收场景 | 预期结果 |
|---|---|
| 业务成功与审计失败 | 业务事务回滚 |
| 业务异常 | 无成功事件；独立失败记录或外部告警 |
| 登录失败及限流 | 失败计数与事件提交 |
| API 直接读写审计表 | 权限拒绝 |
| 伪造 actor / tenant / GUC | 不获得额外权限 |
| 租户 A 查询租户 B | 无数据或统一拒绝 |
| 平台无跨租户权限 | 拒绝跨租户查询 |
| 全局认证事件 | 不向租户泄露其他身份活动 |
| 模块事件统一查询 | 无重复写入，来源标识稳定 |
| 多事件相同时间 | 游标排序稳定 |
| 导出后撤销权限 | 下载拒绝 |
| CSV 恶意公式 | 按文本输出 |
| Worker 重复执行 | 不重复生成有效任务结果 |
| 分区跨月及 UTC 边界 | 正确路由 |
| 分区缺失 | 关键操作失败并告警 |
| 归档校验失败 | 源数据不删除 |
| 保全与清理并发 | 保全优先，禁止误删 |
| 日志含秘密的输入 | 白名单过滤，不泄露 |
| 日志采集不可用 | 外部告警，普通请求不被阻塞 |
| 备份恢复 | 可恢复并校验审计与清单 |

## 8.13 最终设计结论

本阶段自主确定分类存储、六张新增表、原模块事件复用、月度分区、在线与归档分层、独立导出授权及双人保全审批。默认保留期和告警阈值是工程基线，需要上线前按合规与实际负载校核。既有事件表不强制立即分区，避免未经容量验证的迁移风险。

至此八个阶段的设计文档全部完成。本文不包含完整可执行迁移、完整 PL/pgSQL、Worker 实现或已执行测试结果；后续实施须以八阶段契约为依据，先核对跨模块依赖，再生成 SQL 和应用代码。尤其需要验证阶段六可信上下文、阶段七服务凭据、归档维护权限及真实角色 RLS 行为。

**文档结束。**
