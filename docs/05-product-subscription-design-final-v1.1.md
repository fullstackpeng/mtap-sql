# 第五阶段：产品、套餐与订阅体系设计规范

版本：V1.1 ｜ 状态：设计定稿 ｜ 技术栈：PostgreSQL + PL/pgSQL + Node.js/Fastify

## 5.1 范围与架构

沿用第一阶段的 11 Schema、9 角色、BIGINT IDENTITY、TEXT + CHECK、TIMESTAMPTZ/UTC、联合外键、Flyway 和 pgTAP；沿用第二阶段不透明会话令牌与可信身份校验、第三阶段平台 RBAC、第四阶段租户生命周期与组织 guard。第六阶段负责租户 RBAC 的最终接入。

本阶段实现产品目录、功能与配额定义、不可变套餐版本、租户订阅、权益覆盖、资源用量、幂等变更和审计。采用平台人工开通/续期/变更模式，支持免费试用；不实现支付网关、订单、发票、税务、自动扣款、按比例退款或财务总账。订阅不代表付款成功。产品定义不承担业务权限管理。

- 一个租户可订阅多个产品，每个产品在任一时刻最多一个有效订阅周期；不支持叠加多个同产品套餐。
- 功能开关、资源配额分别建模；缺失权益默认拒绝；无限配额显式表示，不使用 -1。
- 已发布套餐版本不可变；订阅固定引用版本，不跟随目录更新。
- 有效权益 = 当前订阅版本权益 + 有效覆盖；最终访问还需账号、会话、租户状态及 RBAC 通过。平台治理接口不受租户套餐限制，但必须通过平台授权。

```mermaid
erDiagram
    PRODUCTS ||--o{ FEATURES : defines
    PRODUCTS ||--o{ QUOTAS : defines
    PRODUCTS ||--o{ PLANS : offers
    PLANS ||--o{ PLAN_VERSIONS : versions
    PLAN_VERSIONS ||--o{ PLAN_FEATURES : includes
    FEATURES ||--o{ PLAN_FEATURES : references
    PLAN_VERSIONS ||--o{ PLAN_QUOTAS : includes
    QUOTAS ||--o{ PLAN_QUOTAS : references
    TENANTS ||--o{ SUBSCRIPTIONS : owns
    PRODUCTS ||--o{ SUBSCRIPTIONS : covers
    SUBSCRIPTIONS ||--o{ SUBSCRIPTION_PERIODS : schedules
    PLAN_VERSIONS ||--o{ SUBSCRIPTION_PERIODS : pins
    SUBSCRIPTIONS ||--o{ FEATURE_OVERRIDES : overrides
    SUBSCRIPTIONS ||--o{ QUOTA_OVERRIDES : overrides
    SUBSCRIPTIONS ||--o{ QUOTA_USAGE : measures
    SUBSCRIPTIONS ||--o{ SUBSCRIPTION_EVENTS : records
```

## 5.2 产品目录与套餐表

以下为逻辑字段契约，不是可直接执行的 DDL。约定：未标注 nullable 的字段均 NOT NULL；普通实体 id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY；所有 *_id 为 BIGINT；时间为 TIMESTAMPTZ；created_at 默认 now()；可变实体 updated_at 由 common.tf_set_updated_at 维护。所有外键显式命名，默认 RESTRICT；业务编码为小写 ASCII snake_case，长度 1～64，展示名称非空且最多 100 字符。除明确列出的默认值外，必填业务值由函数提供。

### product.products

| 字段 | 类型/约束 | 说明 |
|---|---|---|
| id | BIGINT PK | 产品 ID |
| code | TEXT UNIQUE | 永久稳定编码 |
| name | TEXT | 产品名称 |
| description | TEXT nullable | 描述 |
| status | TEXT default draft | draft/active/retired |
| created_at, updated_at | TIMESTAMPTZ | 时间 |
| created_by, updated_by | BIGINT nullable FK auth.users | 操作者 |

产品退休禁止新增订阅、续期及发布版本，不影响已承诺的有效周期。产品编码不可修改或复用。草稿可激活，active 可退休；不物理删除已发布对象。

### product.features

字段：id；product_id FK products；code TEXT；name TEXT；description TEXT nullable；status TEXT default active（active/retired）；created_at、updated_at。
约束 UNIQUE(product_id,code)、UNIQUE(product_id,id)。编码发布后不可变；退休仅阻止新版本引用，不自动撤销已有权益。功能由代码注册并与应用能力对应，新增目录记录不会自动实现功能。

### product.quotas

字段：id；product_id；code；name；unit TEXT（count/bytes/requests）；meter_type TEXT（gauge/monthly_counter）；description nullable；status active/retired；created_at、updated_at。
约束同 features；meter_type、unit 发布后不可变。gauge 表示当前占用，monthly_counter 表示 UTC 自然月累计消耗，不因换套餐而重置。禁止客户端自定义计量维度或任意上报用量。

### product.plans

字段：id；product_id；code；name；description nullable；status draft/active/retired；created_at、updated_at、created_by、updated_by（人员字段 nullable）。
UNIQUE(product_id,code)、UNIQUE(product_id,id)。套餐退休阻止新签及续期，已有周期继续有效。

### product.plan_versions

| 字段 | 类型/约束 |
|---|---|
| id | BIGINT PK |
| product_id, plan_id | 联合 FK plans(product_id,id) |
| version_no | INTEGER CHECK > 0 |
| status | TEXT draft/published/retired，默认 draft |
| currency | TEXT，三位大写 ISO 4217，默认 CNY |
| price_amount | NUMERIC(18,4) CHECK >= 0 |
| duration_days | INTEGER CHECK 1..3660 |
| trial_days | INTEGER CHECK 0..90，默认 0 |
| published_at | TIMESTAMPTZ nullable |
| created_at, updated_at | TIMESTAMPTZ |
| created_by | BIGINT nullable FK auth.users |

UNIQUE(plan_id,version_no)、UNIQUE(product_id,id)。价格是目录报价而非财务凭证；默认按固定天数周期（一天定义为 UTC 24 小时），不实现自然月计费。金额传 JSON 字符串。发布后价格、时长及权益行不可修改；仅允许 published→retired。版本编号在平台 guard 内分配。发布校验产品与套餐 active、权益定义有效、价格与周期合法；退休版本不可用于新周期。

### product.plan_features

字段：product_id、plan_version_id、feature_id、is_enabled BOOLEAN NOT NULL DEFAULT TRUE、created_at。PK(plan_version_id,feature_id)；联合 FK(product_id,plan_version_id)→plan_versions、(product_id,feature_id)→features。缺失记录视为 false。

### product.plan_quotas

字段：product_id、plan_version_id、quota_id、limit_value BIGINT nullable、is_unlimited BOOLEAN DEFAULT FALSE、created_at。PK(plan_version_id,quota_id)；两个联合 FK 同上。CHECK ((is_unlimited AND limit_value IS NULL) OR (NOT is_unlimited AND limit_value IS NOT NULL AND limit_value >= 0))。缺失记录视为有限 0。草稿权益可增删，发布后不可修改；由业务函数及防误操作触发器共同保证。

## 5.3 订阅与周期

### billing.subscriptions

| 字段 | 类型/约束 | 说明 |
|---|---|---|
| id | BIGINT PK | 稳定订阅容器 |
| tenant_id | FK tenant.tenants | 租户 |
| product_id | FK product.products | 产品 |
| status | TEXT default open | open/suspended/closed |
| trial_used_at | TIMESTAMPTZ nullable | 防重复试用 |
| created_at, updated_at | TIMESTAMPTZ | 时间 |
| created_by, updated_by | BIGINT nullable FK auth.users | 操作者 |
| version | INTEGER default 1 CHECK > 0 | 并发版本 |

UNIQUE(tenant_id,product_id)、UNIQUE(tenant_id,id)、UNIQUE(tenant_id,product_id,id)。closed 为终态；关闭前终止当前及取消未来周期。过期不修改容器状态，允许 open 容器重新开通；suspended 不延长有效期。试用资格每租户每产品一次，历史不删除。

### billing.subscription_periods

| 字段 | 类型/约束 |
|---|---|
| id | BIGINT PK |
| tenant_id, product_id, subscription_id | 联合 FK subscriptions |
| plan_version_id | 与 product_id 联合 FK plan_versions |
| period_type | TEXT trial/standard |
| status | TEXT valid/cancelled，默认 valid |
| starts_at, ends_at | TIMESTAMPTZ，CHECK ends_at > starts_at |
| quoted_amount | NUMERIC(18,4) CHECK >= 0 |
| currency | TEXT ISO 4217 |
| cancelled_at | TIMESTAMPTZ nullable |
| created_at | TIMESTAMPTZ |
| created_by | BIGINT nullable FK auth.users |

UNIQUE(tenant_id,id)。安装 btree_gist 扩展（受控 bootstrap）；EXCLUDE USING gist (subscription_id WITH =, tstzrange(starts_at,ends_at,'[)') WITH &&) WHERE (status='valid')，阻止同订阅有效周期重叠。取消状态与 cancelled_at 一致。周期不删除；提前终止仅允许缩短 ends_at，原始期限在事件中保留；尚未开始的周期可取消。周期报价复制版本报价，试用为 0，不作为账单。

有效周期判断：status=valid AND starts_at <= t AND t < ends_at；t 在取得必要锁后采集一次 clock_timestamp()。订阅有效还需容器 open、租户 active。查询时动态推导 trialing/active/scheduled/expired/suspended/closed，不依赖定时任务写状态。暂停优先于周期状态，关闭优先于暂停。

```mermaid
stateDiagram-v2
    [*] --> open
    open --> suspended: suspend
    suspended --> open: resume
    open --> closed: close
    suspended --> closed: close
    closed --> [*]
```

开通：创建或复用 open 容器，校验版本已发布且产品/套餐 active，插入周期；试用需 trial_days>0 且 trial_used_at 为空。续期：从当前或最后已排期周期结束时间开始；已过期则从当前时间开始。续期允许选择同产品新版本。默认套餐切换在下个周期生效；立即切换须显式授权，截断当前周期并创建新周期，拒绝已有未来排期（先显式取消），不自动退款。任何变更均写事件。未来排期取消不改变当前权益。

## 5.4 特殊授权与权益解析

### billing.feature_overrides

字段：id；tenant_id、product_id、subscription_id 联合 FK；feature_id 与 product_id 联合 FK；is_enabled BOOLEAN；starts_at、ends_at（必填且 ends_at>starts_at）；reason TEXT 非空；created_by FK auth.users；created_at；revoked_at、revoked_by nullable。排斥约束：subscription_id、feature_id 相等且时间范围重叠，WHERE revoked_at IS NULL。撤销字段成对；禁止修改已签发记录，变更采用撤销再创建。

### billing.quota_overrides

同上，将 feature_id/is_enabled 替换为 quota_id、limit_value nullable、is_unlimited，沿用 plan_quotas 的 CHECK。排斥约束按 subscription_id、quota_id、有效范围。覆盖是绝对值替换而非增量叠加。默认最长授权期限 90 天，平台需专门授权权限及理由。覆盖仅在订阅有效时生效，不允许绕过暂停、关闭或过期；允许跨续期保留至自身期限。授权不得针对其他产品。

解析顺序：可信会话→有效租户成员→租户 active→订阅 open 且有效周期→覆盖优先于套餐→功能/配额默认拒绝→业务 RBAC。平台治理读取可绕过租户权益门槛但不能绕过平台权限。租户所有者也不能绕过套餐。第六阶段提供最终业务权限函数；在其上线前不开放尚未完成授权校验的租户业务接口。

内部函数（非直接对外）：billing.resolve_feature(tenant_id,product_code,feature_code,t) RETURNS BOOLEAN；billing.resolve_quota(...) RETURNS TABLE(is_unlimited BOOLEAN,limit_value BIGINT)；billing.require_feature(...)；billing.consume_quota(...)；billing.release_quota(...)。调用方必须已验证身份，tenant_id 来自可信上下文或已授权目标。不存在的产品/权益拒绝，不返回其他租户信息。

## 5.5 用量、配额与并发

### billing.quota_usage

字段：tenant_id、product_id、subscription_id 联合 FK；quota_id 与 product_id 联合 FK；bucket_start DATE；used_value BIGINT DEFAULT 0 CHECK >=0；updated_at TIMESTAMPTZ。PK(tenant_id,subscription_id,quota_id,bucket_start)。gauge 固定 bucket_start='1970-01-01'（内部明确的计量桶标识，不表示缺失时间）；monthly_counter 使用 UTC 月初。计量桶由服务端生成。无限配额仍记录用量；月度计数只增不减，gauge 随资源创建/释放增减。不得在客户端直接修改。

### billing.quota_operations

字段：id；tenant_id、product_id、subscription_id 联合 FK；quota_id 联合 FK；operation_key UUID；bucket_start DATE；delta BIGINT CHECK <>0；request_hash BYTEA CHECK octet_length=32；result_used BIGINT CHECK >=0；created_at。UNIQUE(tenant_id,subscription_id,quota_id,operation_key)。用于需要重试的计量事件，重复键同请求返回原结果，异请求拒绝。记录与业务变更同事务提交；不把此表当作整个业务 API 的幂等保障，业务资源创建也需自身唯一键。月度操作记录至少保留 180 天，超过窗口的旧请求拒绝；gauge 操作保留至对应业务幂等生命周期结束。

### 事务与锁协议

沿用第四阶段 platform.rbac_guard → tenant.organization_guards → auth 用户 → tenant 主体/成员 → 部门/岗位 → 关联的顺序。新增订阅行作为权益读写协调锁：管理变更先取得平台 guard（若为平台治理）和组织 guard，再锁订阅行 FOR UPDATE；高频资源操作不锁组织 guard，先完成身份校验，再对订阅行 FOR SHARE，随后按 quota_id、bucket_start 升序锁计量行。高频路径不得在持有订阅锁后回头获取组织 guard 或成员行锁；组织变更涉及配额时必须在组织锁内先完成成员校验，再取得订阅锁，最后修改组织数据。实现阶段统一核对第四阶段锁顺序及外键隐式锁；死锁/序列化失败仅重试完整幂等事务。

租户暂停、关闭及成员撤销与高频业务的并发语义：已通过身份校验并进入事务的请求允许完成；新请求必须拒绝。订阅变更则通过订阅锁与计量事务串行化。要求即时撤销的敏感业务须额外采用第六阶段统一锁协议，不以普通快照校验承诺即时撤销。

计量步骤：验证业务权限→锁订阅→重新读取有效权益→创建计量行 ON CONFLICT DO NOTHING→锁计量行→验证幂等键→检查新用量→更新计量→写业务资源及事件→提交。使用 NUMERIC 中间计算防 BIGINT 溢出，最终范围检查后转换。禁止先查询剩余额度再在独立事务写入。

```sql
-- 示意：已持有订阅及计量行锁，参数由内部函数验证
UPDATE billing.quota_usage AS u
SET used_value = (u.used_value::numeric + p_delta)::bigint,
    updated_at = statement_timestamp()
WHERE u.tenant_id = p_tenant_id
  AND u.subscription_id = p_subscription_id
  AND u.quota_id = p_quota_id
  AND u.bucket_start = p_bucket_start
  AND u.used_value::numeric + p_delta BETWEEN 0 AND 9223372036854775807
  AND (p_delta < 0 OR p_is_unlimited OR
       u.used_value::numeric + p_delta <= p_limit_value)
RETURNING u.used_value;
```

降级或覆盖到期后若已超限，不删除已有资源，禁止增加用量，允许释放资源及读取必要的管理信息。过期/暂停时仍允许经授权的资源清理路径释放 gauge，不允许新增资源。定期对 gauge 与权威业务表核对，修复需锁定对应订阅和计量行并写审计；月度计数不从当前资源数重建。

第四阶段成员配额：核心产品固定 code=core，quota code=members，gauge/count；计数对象为 active 和 suspended 成员，邀请未接受不计数，removed 不计数。接受邀请/恢复 removed 时增加，移除时减少；暂停/恢复 suspended 不改变。初始所有者接受邀请前必须已有有效的 core 周期（pending 租户的专用 onboarding 例外仅允许初始所有者配额操作）；租户激活前校验 core 有效周期和成员配额。历史租户迁移先回填实际用量再开启强制检查，不默认为无限。

## 5.6 平台操作、接口与权限

### billing.subscription_events

字段：id；tenant_id、product_id、subscription_id 联合 FK；event_type TEXT；actor_user_id BIGINT nullable FK auth.users；actor_kind TEXT user/system；request_id UUID；before_data、after_data JSONB nullable；reason TEXT nullable；created_at TIMESTAMPTZ。索引(tenant_id,subscription_id,created_at DESC,id DESC)、(request_id)。事件 append-only，记录开通、续期、切换、取消、暂停、恢复、关闭、覆盖签发/撤销、配额修复；不记录令牌、密码或敏感凭证。第八阶段接入统一审计，不重复赋予普通角色修改权限。

### billing.management_requests

字段：id；actor_user_id FK auth.users；operation TEXT；idempotency_key UUID；request_hash BYTEA 长度32；result JSONB；created_at；UNIQUE(actor_user_id,operation,idempotency_key)。用于平台订阅写接口；同键同请求返回原结果，异请求冲突。每次重放仍验证当前身份与权限。保留至少 180 天；客户端仅允许在 24 小时内重试，超期重新查询业务状态。请求摘要使用服务端规范化后的参数，包含目标租户及版本。

| HTTP 接口（前缀 /api/platform） | api_platform 函数 | 权限编码 |
|---|---|---|
| GET /products | list_products | platform:product:list |
| POST /products | create_product | platform:product:create |
| PATCH /products/:id | update_product | platform:product:update |
| POST /products/:id/retire | retire_product | platform:product:retire |
| POST /products/:id/features | create_feature | platform:product:update |
| POST /products/:id/quotas | create_quota | platform:product:update |
| POST /plans | create_plan | platform:plan:create |
| POST /plans/:id/versions | create_plan_version | platform:plan:update |
| PUT /plan-versions/:id/entitlements | update_plan_entitlements | platform:plan:update |
| POST /plan-versions/:id/publish | publish_plan_version | platform:plan:publish |
| POST /plan-versions/:id/retire | retire_plan_version | platform:plan:retire |
| GET /tenants/:id/subscriptions | list_tenant_subscriptions | platform:subscription:list |
| POST /tenants/:id/subscriptions | create_subscription | platform:subscription:create |
| POST /subscriptions/:id/renew | renew_subscription | platform:subscription:renew |
| POST /subscriptions/:id/change-plan | change_subscription_plan | platform:subscription:change |
| POST /subscriptions/:id/suspend | suspend_subscription | platform:subscription:suspend |
| POST /subscriptions/:id/resume | resume_subscription | platform:subscription:resume |
| POST /subscriptions/:id/close | close_subscription | platform:subscription:close |
| POST /subscription-periods/:id/cancel | cancel_subscription_period | platform:subscription:change |
| POST /subscriptions/:id/overrides | create_entitlement_override | platform:subscription:override |
| POST /subscriptions/:id/overrides/:kind/:overrideId/revoke | revoke_entitlement_override | platform:subscription:override |
| POST /subscriptions/:id/reconcile | reconcile_quota_usage | platform:subscription:reconcile |

补充目录激活、草稿编辑、定义退休等操作使用明确函数和相同模块权限，不开放任意状态修改。敏感订阅变更、覆盖和配额修复要求近期认证（沿用第二、三阶段标准），必须填写原因。权限种子通过 Migration 创建，不自动授予所有自定义角色。

租户端：GET /api/tenant/subscriptions、/entitlements、/quota-usage，分别映射 api_tenant.list_subscriptions、get_entitlements、get_quota_usage。仅返回当前租户数据，需 tenant:subscription:list、tenant:subscription:usage（第六阶段注册）；不暴露平台内部报价策略、其他租户信息或授权人员敏感数据。订阅过期仍允许有效成员通过这些管理查询了解状态，但不开放产品业务能力。菜单显示仅为体验优化，后端必须校验。

Node 使用参数化 SQL、对应连接池和第二阶段可信会话契约；不接受客户端提供的 actor_user_id 作为身份。所有 API 返回 BIGINT/NUMERIC 字符串，时间 ISO 8601 UTC。业务错误统一映射：无效身份 401、权限/权益拒绝 403、不可见资源 404、版本/排期/幂等冲突 409、参数错误 400、配额不足 409（稳定业务码 QUOTA_EXCEEDED），不泄露 SQL 错误细节。列表采用稳定排序与有界分页。

## 5.7 数据库安全、索引及迁移

product 为全局目录，不使用 tenant_id；billing 租户表全部 tenant_id NOT NULL，启用 RLS，核心表 FORCE ROW LEVEL SECURITY。平台 executor 通过明确平台治理策略访问授权目标；tenant_executor 仅在可信租户上下文访问当前租户，auth_executor 仅授予初始邀请所需的窄范围内部函数调用。不得信任可由 API 登录角色任意 SET 的 GUC 作为唯一身份来源；沿用前阶段受控会话验证与上下文方案。API 登录角色仅 USAGE 对应 API Schema 和逐函数 EXECUTE，不直接读写 product/billing；executor 不拥有业务表、不具 BYPASSRLS。SECURITY DEFINER 固定 search_path=pg_catalog,pg_temp，所有业务对象全限定名，撤销 PUBLIC EXECUTE。跨模块函数显式授权，不能让通用 helper 成为越权入口。

索引：所有外键引用端按实际查询建立索引（避免与 PK/UNIQUE 重复）；subscriptions(tenant_id,status)、subscription_periods(tenant_id,subscription_id,starts_at DESC)、plan_versions(product_id,status)、overrides(tenant_id,subscription_id,ends_at)；计量及事件索引见各表。排斥索引支持时间范围检查。不得用 now() 构造部分索引谓词。所有跨租户关联均使用联合 FK；全局产品引用使用 product_id 联合约束。

迁移顺序：受控安装 btree_gist → product 目录表 → 套餐版本及权益 → billing 容器/周期 → 覆盖 → 计量及幂等 → 事件 → 必要触发器及 RLS/GRANT → 权限种子与 core 产品定义 → Repeatable 函数 → 历史租户用量回填 → 开启强制配额。Flyway 版本号接续实际序列，依赖函数先在 Versioned 创建；发布后不修改历史脚本。若托管数据库不允许安装 btree_gist，部署前必须解决扩展权限，不静默降级约束。

core 产品由 Migration 注册；套餐价格和成员额度由平台运营通过草稿发布流程配置，不在代码中虚构商业定价。新租户开户须显式选择已发布 core 版本；第四阶段开户函数在同一事务初始化订阅与根部门、guard、邀请，外部通知在提交后处理。未配置可用套餐时开户失败并返回明确错误。

## 5.8 测试与验收

| 测试 | 通过标准 |
|---|---|
| 版本不可变 | 发布后不能修改价格、期限或权益；旧订阅不受新版本影响 |
| 周期边界 | 起点包含、终点排除；重叠写入失败；相邻周期合法 |
| 试用 | 同租户同产品并发试用仅一次成功 |
| 续期/切换 | 正确排期，立即切换原周期截断，失败整体回滚 |
| 覆盖 | 覆盖优先、过期恢复套餐、撤销即时生效、无订阅时拒绝 |
| 配额 | 并发争抢最后一个名额仅一个成功；失败不残留用量 |
| 降级 | 超限不删数据，新增拒绝、释放允许 |
| 月度计量 | UTC 月界切桶，换套餐不重置，重试不重复计数 |
| 幂等 | 同键同参数返回原结果，不同参数冲突 |
| 组织集成 | 初始所有者、邀请接受、移除成员与计量原子一致 |
| 安全 | 真实 API 角色不能直接读表、跨租户查询或执行未授权函数 |
| 迁移 | 空库安装、历史升级、权限种子与回填均成功 |
| 审计 | 变更与事件同事务；失败不产生成功事件 |

pgTAP 验证结构、函数、RLS、约束；Node 集成测试验证 HTTP 契约及多连接并发，覆盖订阅暂停与资源新增竞争、跨月、超大整数及事务回滚。测试数据不得进入生产 seeds。

## 定稿结论

采用独立产品目录 + 不可变套餐版本 + 多产品订阅容器 + 不重叠周期 + 限时覆盖 + 原子配额计量。共 15 张逻辑表（product 7 张、billing 8 张）。本阶段设计决策已确定；具体商业价格由运营配置，不属于待确认技术事项。第六阶段完成租户 RBAC 接入，第八阶段统一审计。本文为设计契约，尚未生成完整可执行迁移或运行 PostgreSQL 测试；上线前必须验证跨阶段锁协议、可信身份传递及扩展权限。
