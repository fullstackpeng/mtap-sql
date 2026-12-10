# 阶段一：数据库基础设计规范

> 版本：V1.0 | 状态：设计定稿 | 适用范围：通用多租户 SaaS 平台

## 0. 技术架构与范围

- 前端：Vue 3 + Options API + JavaScript + Element Plus，平台端与租户端独立。
- 后端：Node.js + Fastify + node-postgres（pg），不使用 ORM。
- 数据库：PostgreSQL，SQL + PL/pgSQL 承载核心业务规则、事务、约束和授权。
- Node.js 负责 HTTP、身份认证相关密码学操作、外部服务集成和连接池；通过授权 API 函数访问数据库。
- 多租户：共享数据库、共享表，通过 tenant_id、联合外键、业务授权及 RLS 隔离。
- 数据库原生角色用于服务身份隔离；业务用户使用独立 RBAC，不为每个用户或租户创建数据库角色。
- Git + Flyway 管理变更，pgTAP 与集成测试验证。

本文件为设计规范，不是完整可执行迁移脚本。具体业务表及接口在后续阶段定义。

## 1.1 Schema 划分

| Schema | 职责 |
|---|---|
| `auth` | 全局账号、身份标识、凭证、会话 |
| `platform` | 平台成员、角色、权限、菜单 |
| `tenant` | 租户、成员、组织、租户角色 |
| `product` | 产品、功能、套餐、配额 |
| `billing` | 订阅、订单、支付、账单 |
| `system` | 参数、字典、公告、文件 |
| `audit` | 登录、操作、安全审计 |
| `common` | 公共函数、类型、工具 |
| `api_auth` | 对外认证函数 |
| `api_platform` | 对外平台函数 |
| `api_tenant` | 对外租户函数 |

规范：业务 Schema 存放表、内部函数、视图及触发器；API Schema 仅存放对外函数或过程，不存放业务表；common 不承担业务数据所有权。public 不存放自定义业务对象，撤销非受信角色的 CREATE 权限。按模块而非租户划分 Schema；行业模块按需扩展。11 个 Schema 为规划范围，按迁移依赖逐步创建。

```mermaid
flowchart TD
  N[Node.js / Fastify] --> A[api_auth]
  N --> P[api_platform]
  N --> T[api_tenant]
  A --> AU[auth]
  P --> PL[platform]
  P --> PR[product / billing]
  P --> TE[tenant]
  T --> TE
  A --> C[common / audit / system]
  P --> C
  T --> C
```

## 1.2 数据库角色与权限

### 角色清单

| 角色 | LOGIN | 职责 |
|---|---|---|
| db_owner | 否 | 数据库及核心业务表所有者 |
| db_migrator | 是 | 初始化、DDL、版本迁移 |
| auth_executor | 否 | 认证函数所有者及执行身份 |
| platform_executor | 否 | 平台函数所有者及执行身份 |
| tenant_executor | 否 | 租户函数所有者及执行身份 |
| auth_api | 是 | 认证连接池 |
| platform_api | 是 | 平台连接池 |
| tenant_api | 是 | 租户连接池 |
| db_readonly | 否 | 可选受控只读权限集合 |

### 运行时权限矩阵

| 权限 | auth_api | platform_api | tenant_api |
|---|---|---|---|
| api_auth 授权函数 | 是 | 否 | 否 |
| api_platform 授权函数 | 否 | 是 | 否 |
| api_tenant 授权函数 | 否 | 否 | 是 |
| 直接读写业务表 | 否 | 否 | 否 |
| 执行内部业务函数 | 否 | 否 | 否 |
| DDL / 角色管理 / BYPASSRLS | 否 | 否 | 否 |

API 角色只获得对应 Schema 的 USAGE 与逐函数 EXECUTE 权限。不得成为 executor 或 owner 的成员，不允许 SET ROLE 到这些身份。

| 业务 Schema | auth_executor | platform_executor | tenant_executor |
|---|---|---|---|
| auth | 认证相关读写 | 必要授权 | 必要授权 |
| platform | 必要查询 | 授权读写 | 禁止 |
| tenant | 必要查询 | 管理相关读写 | 租户范围内读写 |
| product | 禁止 | 授权读写 | 授权查询 |
| billing | 禁止 | 授权读写 | 按需授权 |
| system | 必要查询 | 按需授权 | 按需授权 |
| audit | 写入 | 写入及授权查询 | 写入及授权查询 |
| common | 执行 | 执行 | 执行 |

矩阵仅定义职责上限，实际按表、列、函数及序列逐项授权。IDENTITY 与显式序列操作所需权限按实际语句验证。只读角色按授权视图或表授予，不默认读取凭证及敏感数据。

```mermaid
flowchart TD
  M[db_migrator] -->|受控 SET ROLE| O[db_owner]
  A[auth_api] --> F[api_auth 函数]
  P[platform_api] --> G[api_platform 函数]
  T[tenant_api] --> H[api_tenant 函数]
  F --> AE[auth_executor]
  G --> PE[platform_executor]
  H --> TE[tenant_executor]
  AE --> D[(授权业务数据)]
  PE --> D
  TE --> D
```

### 强制安全规则

1. 应用不得使用超级用户、迁移账号或对象所有者连接。
2. executor 不拥有业务表，不具有 LOGIN、BYPASSRLS、CREATEROLE、CREATEDB 或超级用户权限。
3. SECURITY DEFINER 函数使用受控 executor 所有者，固定 `search_path = pg_catalog, pg_temp`，业务对象使用完整 Schema 名称；动态 SQL 必须安全参数化或严格白名单。
4. 撤销 PUBLIC 的默认函数 EXECUTE 权限；对实际创建对象的每个角色设置全局默认权限，并显式处理已存在函数。授权与函数创建在同一事务内完成。
5. RLS 在租户数据表启用；必要时 FORCE ROW LEVEL SECURITY。平台跨租户访问必须有明确策略、业务授权及审计，不默认绕过 RLS。
6. 业务身份必须来自可信认证流程，不能直接信任客户端传入的 user_id、tenant_id 或可由调用者随意设置的会话变量。连接池上下文必须限制在事务内并防止串用。
7. 所有权限变更纳入 Migration；迁移账号仅部署环境可用，拥有必要的受控角色切换权限以创建对象和设置函数所有者。
8. 业务函数内部仍须验证权限和数据范围；函数授权不能替代业务 RBAC，也不能消除 SQL 注入风险。

Node.js 使用三个独立连接池：authPool → auth_api（/api/auth/*），platformPool → platform_api（/api/platform/*），tenantPool → tenant_api（/api/tenant/*）。平台与租户请求需要验证会话和业务权限；认证验证的跨模块调用由受控内部函数或认证连接池完成，不开放任意认证表访问。三个池不能隔离整个 Node.js 进程被攻破的风险。

## 1.3 命名规范

全部小写、snake_case、英文完整词、避免保留字及带引号标识符；默认标识符长度不超过 63 字节。SQL 关键字大写，缩进 4 空格，业务对象引用带 Schema。

| 对象 | 规则 | 示例 |
|---|---|---|
| 表 | 复数，无 tbl_ 前缀 | tenant.members |
| 关联表 | 关联对象复数 | tenant.member_roles |
| 视图 | v_ | tenant.v_member_details |
| 物化视图 | mv_ | tenant.mv_member_statistics |
| 函数/过程 | 动词 + 对象，无 fn_ | api_tenant.create_member |
| 触发器 | trg_表_动作 | trg_members_set_updated_at |
| 触发器函数 | tf_动作 | common.tf_set_updated_at |
| 自定义类型 | t_ | common.t_data_scope |
| RLS | rls_表_用途 | rls_members_tenant_isolation |
| 主键 | pk_表 | pk_members |
| 外键 | fk_表_字段或关系 | fk_members_user_id |
| 唯一约束 | uq_表_字段 | uq_members_tenant_id_user_id |
| 普通索引 | idx_表_字段 | idx_members_tenant_id |
| 唯一索引 | uidx_表_字段 | uidx_members_email |
| CHECK | ck_表_规则 | ck_members_status |
| 排斥约束 | ex_表_规则 | ex_bookings_time_range |

联合索引按字段顺序命名，过长时使用明确的业务简称。约束显式命名。

字段：id、tenant_id、user_id、department_id、parent_id、name、code、description、status、sort_order、created_at、updated_at、deleted_at、created_by、updated_by、deleted_by、metadata、version、remark。布尔值使用 is_/has_/can_；时间戳 _at，日期 _date，数量 _count，金额 _amount，比率 _rate，大小 _bytes，持续时间明确单位如 timeout_ms。

PL/pgSQL：输入 p_、输出 o_、局部变量 v_、常量 c_、记录变量 r_；表别名简短明确，字段使用别名限定。

函数动词统一：create、update、delete、get（单条）、list（列表）、search、count、exists、enable、disable、assign、revoke、validate、has、initialize、restore。避免 add/insert/create 混用。

权限编码：`端:模块:操作`，如 `platform:tenant:create`、`tenant:member:list`、`tenant:role:assign`。编码独立于菜单名称、HTTP 路径和数据库 ID。

## 1.4 主键与 ID 生成策略

- 普通实体采用 `id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`，数据库生成；不用 SERIAL/BIGSERIAL。
- ID 仅用于关联，不承载业务含义，不保证连续或事务提交顺序。
- 纯关联表可使用联合主键，不强制额外 id。
- 租户业务表必须有 `tenant_id BIGINT NOT NULL`，引用 tenant.tenants。
- 租户实体按需建立 `UNIQUE (tenant_id, id)`，租户内部引用使用联合外键防止跨租户关联。
- 业务编码独立，按需 `UNIQUE (tenant_id, code)`。
- 默认单主库，不引入雪花 ID；特殊场景可使用 UUID/public_id，不能依赖不可预测 ID 做授权。

```sql
-- 示例：假设 tenant.tenants 已存在
CREATE TABLE tenant.departments (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id BIGINT NOT NULL REFERENCES tenant.tenants(id),
    name TEXT NOT NULL,
    CONSTRAINT pk_departments PRIMARY KEY (id),
    CONSTRAINT uq_departments_tenant_id_id UNIQUE (tenant_id, id)
);
CREATE TABLE tenant.members (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id BIGINT NOT NULL REFERENCES tenant.tenants(id),
    department_id BIGINT,
    CONSTRAINT pk_members PRIMARY KEY (id),
    CONSTRAINT fk_members_department FOREIGN KEY (tenant_id, department_id)
        REFERENCES tenant.departments (tenant_id, id) ON DELETE RESTRICT
);
```

示例仅展示约束，不是最终表结构。RLS 负责访问隔离，联合外键负责完整性。

### JavaScript 精度

数据库和 PL/pgSQL 使用 BIGINT，Node.js、JSON API、Vue 使用字符串。pg 默认直接返回 int8 字符串，但 JSONB 中的数字可能被解析为 Number，必须显式转换：

```sql
SELECT jsonb_build_object('id', m.id::TEXT, 'tenant_id', m.tenant_id::TEXT)
FROM tenant.members AS m;
```

禁止对 ID 使用 Number()/parseInt() 进行转换。精确金额同样使用字符串传输。

## 1.5 公共字段与数据类型

| 类型 | 场景 |
|---|---|
| BIGINT | ID、超大整数、文件字节数 |
| INTEGER / SMALLINT | 数量、排序、版本 / 小范围整数 |
| TEXT | 名称、编码、手机号、邮箱、URL、密码哈希 |
| BOOLEAN | 二元标志 |
| NUMERIC(p,s) | 金额及精确小数 |
| DOUBLE PRECISION | 传感器及科学计算 |
| TIMESTAMPTZ | 时间点 |
| DATE / TIME / INTERVAL | 日期、每日固定时间、间隔 |
| JSONB | 动态配置、扩展属性、审计快照 |
| UUID | 特殊唯一标识 |
| INET | IPv4/IPv6 |
| BYTEA | 小型二进制 |
| TEXT[] | 简单字符串集合 |

字符串默认 TEXT，业务长度用 CHECK；例如 `CHECK (char_length(name) BETWEEN 1 AND 100)`。不机械使用 VARCHAR(255)。文件默认外部存储，数据库保存元数据。

| 公共字段 | 类型 | 使用要求 |
|---|---|---|
| id | BIGINT | 普通实体必须 |
| tenant_id | BIGINT | 租户表必须 |
| created_at | TIMESTAMPTZ | 普通实体、关联及日志按职责使用 |
| updated_at | TIMESTAMPTZ | 可变实体必须 |
| created_by / updated_by / deleted_by | BIGINT | 按需，全局 auth.users.id |
| deleted_at | TIMESTAMPTZ | 软删除表 |
| version | INTEGER | 并发编辑实体 |
| metadata | JSONB | 动态扩展 |
| remark | TEXT | 按需 |

不可变日志无需 updated_at，纯关联表无需独立 id 或软删除字段。系统自动操作身份在审计阶段定义，不伪造用户 ID。

### NULL 与默认值

必填字段 NOT NULL；可选字段允许 NULL；不使用 0、-1、空字符串、1970-01-01 伪装缺失值。排序默认 0，布尔默认值按业务语义设置。

```sql
metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
CONSTRAINT ck_members_metadata CHECK (jsonb_typeof(metadata) = 'object')
```

JSONB 适合配置、第三方数据、扩展属性和快照；核心关系、租户归属、角色关系、订单明细等使用关系型结构。

### 精度与乐观锁

金额默认 NUMERIC(18,2)，单价 NUMERIC(18,4)，汇率 NUMERIC(18,8)，比例 NUMERIC(10,6)，具体按币种和业务调整。禁止浮点类型存储精确金额。金额计算在 PostgreSQL 完成，JSON 输出字符串。

```sql
-- 字段：version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0)
UPDATE tenant.members
SET name = p_name, version = version + 1
WHERE tenant_id = p_tenant_id AND id = p_member_id AND version = p_version;
```

业务函数根据受影响行数处理冲突；仅在已授权范围内区分不存在与版本冲突，避免泄露资源存在性。乐观锁不替代库存等原子更新或事务控制。

## 1.6 时间、状态与软删除规范

### 时间

TIMESTAMPTZ 存储时间点，会话默认 UTC；API 返回 ISO 8601 UTC 字符串，Vue 按用户或租户时区展示。租户 timezone 使用 IANA 名称（如 Asia/Shanghai），默认 UTC，写入时校验。TIMESTAMPTZ 不保留原始时区名称。租户业务日期按租户时区计算。

| 函数 | 用途 |
|---|---|
| now()/CURRENT_TIMESTAMP | 事务开始时间，默认业务时间 |
| statement_timestamp() | 语句开始时间，更新时间 |
| clock_timestamp() | 实际调用时间、耗时 |
| CURRENT_DATE | 会话日期，注意时区 |

```sql
-- 字段默认值：created_at / updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
CREATE OR REPLACE FUNCTION common.tf_set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := statement_timestamp();
    RETURN NEW;
END;
$$;
CREATE TRIGGER trg_members_set_updated_at
BEFORE UPDATE ON tenant.members
FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*)
EXECUTE FUNCTION common.tf_set_updated_at();
```

审计人员字段由业务函数维护，current_user 代表数据库角色而非业务用户。时间戳不作为严格单调版本号。

### 状态

默认 TEXT + CHECK，状态值小写 snake_case；二元标志用 BOOLEAN；动态业务分类按需使用字典表。避免 status 与 is_enabled 重复表达同一语义。

```sql
status TEXT NOT NULL DEFAULT 'active',
CONSTRAINT ck_tenants_status CHECK (status IN ('pending','active','suspended','closed'))
```

```mermaid
stateDiagram-v2
    pending --> active
    active --> suspended
    suspended --> active
    active --> closed
    suspended --> closed
```

状态仅为租户生命周期示例，最终由对应模块定义。使用 activate_tenant、suspend_tenant、resume_tenant、close_tenant 等明确业务函数，校验权限、前置状态及关联条件，在同一事务内通过行锁或条件更新确保并发正确，记录审计。

### 删除策略

| 数据 | 策略 |
|---|---|
| 用户 | 注销、停用、合规清理 |
| 租户 | 生命周期管理 |
| 部门、自定义角色 | 软删除 |
| 成员 | 软删除或退出状态 |
| 纯关联表 | 物理删除 |
| 会话 | 撤销后定期清理 |
| 验证码、临时数据 | 过期物理删除 |
| 日志 | 按保留周期清理 |
| 财务记录 | 保留原记录，冲销修正 |

软删除使用 deleted_at TIMESTAMPTZ、deleted_by BIGINT，不重复添加 is_deleted。正常查询 `deleted_at IS NULL`。允许编码复用时：

```sql
CREATE UNIQUE INDEX uidx_departments_tenant_id_code_active
ON tenant.departments (tenant_id, code)
WHERE deleted_at IS NULL;
```

恢复时检查唯一冲突；外键不能判断被引用对象是否软删除，业务函数须校验有效性。部分唯一索引不能作为普通外键引用目标。软删除是 UPDATE，不触发 ON DELETE。

外键默认 RESTRICT；纯关联或完全依赖数据可 CASCADE；可选关联可 SET NULL（联合外键不得误清空非空 tenant_id）；需要延迟约束检查时使用适当的 NO ACTION / DEFERRABLE。禁止核心实体随意级联删除。日志保留期限、恢复期限在业务模块定义。

## 1.7 SQL 文件与版本管理

### 工程目录

```text
saas-platform/
├── database/
│   ├── bootstrap/
│   │   ├── roles.sql
│   │   └── database.sql
│   ├── migrations/
│   │   ├── V001__create_schemas.sql
│   │   ├── V002__configure_privileges.sql
│   │   └── V003__create_common_functions.sql
│   ├── repeatable/
│   │   ├── R__010_common_functions.sql
│   │   ├── R__020_auth_functions.sql
│   │   ├── R__030_platform_functions.sql
│   │   └── R__040_tenant_functions.sql
│   ├── seeds/development/
│   ├── tests/
│   │   ├── auth/
│   │   ├── platform/
│   │   ├── tenant/
│   │   └── security/
│   ├── scripts/
│   ├── flyway.toml
│   └── README.md
├── server/
├── web-platform/
├── web-tenant/
├── deploy/
└── docs/database/
```

Monorepo，数据库独立工程。Flyway 配置扫描 migrations 和 repeatable，bootstrap、开发 seeds 和 tests 不作为生产迁移自动执行。凭证通过环境或密钥管理注入，不提交 Git。CREATE DATABASE 等集群级初始化由受控部署流程单独执行。

| 对象 | 管理方式 |
|---|---|
| 数据库、初始角色 | Bootstrap |
| Schema、表、字段、索引、约束 | Versioned |
| RLS、触发器绑定、权限结构变更 | Versioned |
| 视图、业务函数、API 函数、触发器函数 | Repeatable |
| 系统内置权限、角色、字典 | Versioned |
| 开发测试数据 | Seeds |
| 租户默认组织、角色、配置 | 业务函数，同一事务 |

Versioned：`V<版本号>__<描述>.sql`，发布后不可修改；变更新增版本。Repeatable：`R__<顺序>_<模块>.sql`，校验值变化时重跑，按描述顺序执行。版本迁移先于可重复迁移；版本脚本依赖新函数时必须提前创建。对依赖变化导致未修改的 Repeatable 需要重建的情况，显式安排迁移或更新对应脚本，不能假设 Flyway 自动重建依赖。

### 函数维护

内部逻辑修改使用 CREATE OR REPLACE；参数类型变化可能产生重载；返回类型、删除、重命名及不兼容签名变更使用 Versioned 管理依赖与旧签名清理。函数所有者、search_path、授权必须脚本化。替换函数时保留或显式校验权限，新增函数撤销 PUBLIC EXECUTE。不要将删除后的对象继续留在 Repeatable 中。

### 发布与测试

1. 开发 SQL、提交 Git、代码审查。
2. CI 创建临时数据库，验证全新安装及历史版本升级。
3. Flyway validate / migrate，执行 pgTAP 和集成测试。
4. 生产备份并确认恢复能力、锁及迁移风险。
5. 使用 db_migrator 执行生产迁移。
6. 按兼容性顺序发布 Node.js 与 Vue，进行冒烟验证。

不兼容变更采用 Expand-Contract；优先向前修复，必要时恢复备份。禁止 ORM 自动同步、常规生产手动改表或改函数。初始管理员通过受控流程创建，不保存默认密码。

测试覆盖 Schema、约束、业务函数、真实运行时角色权限、RLS 跨租户访问、联合外键、事务回滚、并发冲突、迁移兼容性。禁止仅以超级用户测试权限。非事务型 DDL（如 CREATE INDEX CONCURRENTLY）单独安排并验证失败恢复。

## 2. 阶段验收与后续衔接

| 小节 | 状态 |
|---|---|
| 1.1 Schema 划分 | 已确认 |
| 1.2 数据库角色与权限 | 已确认 |
| 1.3 命名规范 | 已确认 |
| 1.4 主键与 ID 生成策略 | 已确认 |
| 1.5 公共字段与数据类型 | 已确认 |
| 1.6 时间、状态与软删除 | 已确认 |
| 1.7 SQL 文件与版本管理 | 已确认 |

后续阶段：统一认证与账号体系（02-auth-design-final.md）、平台管理与权限、租户与组织、产品套餐与订阅、租户权限与数据隔离、系统公共能力、日志与审计。

本规范沿用已确认的 11 Schema、9 角色方案；补充了默认权限、迁移依赖、可信身份及并发安全等实施细节。工具具体版本及部署环境不在本阶段固定。所有 SQL 片段为规范示例，尚未生成完整工程或执行数据库实测。
