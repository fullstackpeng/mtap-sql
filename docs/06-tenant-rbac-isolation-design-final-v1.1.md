# 阶段六：租户权限与数据隔离设计规范

版本：V1.1 \| 状态：设计定稿 \| 日期：2026-12-10

## 6.1 范围与架构

依赖同目录 01-database-foundation-final.md 至 05-product-subscription-design-final.md。沿用 11 Schema、9 Role、BIGINT IDENTITY、TEXT + CHECK、UTC、Flyway、pgTAP、不透明令牌及三个连接池。新增对象放在 tenant Schema，不新增数据库角色。平台 RBAC 与租户 RBAC 不共享角色或授权关系。岗位不自动授权。默认拒绝，无角色继承、显式 deny、动态 SQL 权限表达式或跨租户共享数据。

授权顺序：认证会话（tenant audience）→ 有效账号、租户及成员 → 产品订阅和功能权益 → RBAC → 记录范围 → 配额 → 业务写入及审计。菜单只用于展示；所有者也必须满足权益和显式权限。租户选择、邀请接受等 onboarding 以及只读订阅状态/续期指引是明确列举的例外，不允许借此调用普通业务。暂停/过期租户仅开放本人身份及最小订阅状态；关闭租户不开放业务。平台治理使用独立平台权限和目标租户策略，不复用租户管理员身份。

## 6.2 核心表关系

```mermaid
erDiagram
    TENANTS ||--o{ ROLES : owns
    MEMBERS ||--o{ MEMBER_ROLES : assigned
    ROLES ||--o{ MEMBER_ROLES : grants
    ROLES ||--o{ ROLE_PERMISSIONS : contains
    PERMISSIONS ||--o{ ROLE_PERMISSIONS : defines
    ROLE_PERMISSIONS ||--o{ ROLE_PERMISSION_DEPARTMENTS : limits
    DEPARTMENTS ||--o{ ROLE_PERMISSION_DEPARTMENTS : selected
    PERMISSIONS ||--o{ MENUS : gates
    MENUS o|--o{ MENUS : parent
    TENANTS ||--o{ RBAC_EVENTS : records
```

新增 7 张表：roles、permissions、member_roles、role_permissions、role_permission_departments、menus、rbac_events。复用 tenant.organization_guards，不新增 guard。permissions、menus 为全局受控目录，不含 tenant_id；其余均为租户表。目录仅由迁移管理，租户不可编辑。所有字段默认 NOT NULL，标记 ? 为可空；ID = BIGINT GENERATED ALWAYS AS IDENTITY，TS = TIMESTAMPTZ；创建时间默认 now()，可变实体更新时间由公共触发器维护。用户审计字段引用 auth.users.id；历史事件不级联删除。所有租户实体 FK 指向 tenant.tenants(id)，租户内关联使用联合 FK，默认 RESTRICT。

### tenant.roles

| 字段                    | 类型    | 规则                 |
|:------------------------|:--------|:---------------------|
| id                      | ID      | PK                   |
| tenant_id               | BIGINT  | FK                   |
| code                    | TEXT    | 1–64，租户内永久唯一 |
| name                    | TEXT    | 1–100                |
| description             | TEXT?   | 描述                 |
| is_builtin              | BOOLEAN | 默认 false           |
| is_enabled              | BOOLEAN | 默认 true            |
| version                 | INTEGER | 默认 1，\>0          |
| created_at / updated_at | TS      | 公共字段             |
| created_by / updated_by | BIGINT? | 系统初始化允许 NULL  |
| deleted_at              | TS?     | 软删除               |
| deleted_by              | BIGINT? | 删除人               |

UNIQUE(tenant_id,id)、UNIQUE(tenant_id,code)；索引(tenant_id,is_enabled,id) WHERE deleted_at IS NULL。内置角色不可删除、改码、停用或通过普通 API 修改权限。自定义角色删除前必须解除所有成员关联；恢复不自动恢复授权，重新启用须重新验证权限上限。

### tenant.permissions

| 字段                    | 类型    | 规则                     |
|:------------------------|:--------|:-------------------------|
| id                      | ID      | PK                       |
| code                    | TEXT    | UNIQUE，tenant:模块:操作 |
| name                    | TEXT    | 1–100                    |
| description             | TEXT?   | 说明                     |
| feature_id              | BIGINT  | FK product.features.id   |
| scope_kind              | TEXT    | none / record            |
| is_delegable            | BOOLEAN | 是否允许普通管理员转授   |
| risk_level              | TEXT    | normal / high            |
| is_enabled              | BOOLEAN | 默认 true                |
| created_at / updated_at | TS      | 公共字段                 |

权限编码与 feature 绑定不可由租户修改；功能目录通过 feature 所属产品解析，禁止调用者指定替代 feature。none 表示操作不涉及记录范围，不等于跳过租户隔离。record 必须提供经过注册的资源范围适配器。未实现权限不注册；停用立即影响后续请求。索引(feature_id,is_enabled)。

### tenant.member_roles

| 字段       | 类型    | 规则                          |
|:-----------|:--------|:------------------------------|
| tenant_id  | BIGINT  | 租户 FK                       |
| member_id  | BIGINT  | 联合 FK members(tenant_id,id) |
| role_id    | BIGINT  | 联合 FK roles(tenant_id,id)   |
| created_at | TS      | 授权时间                      |
| created_by | BIGINT? | 系统授权可空                  |

PK(tenant_id,member_id,role_id)，反向索引(tenant_id,role_id,member_id)。撤销物理删除并记录事件。removed 成员解除全部角色；suspended 成员不产生有效权限，恢复需检查原授权及当前授权者权限。所有者角色仅由初始化/交接专用函数维护。

### tenant.role_permissions

| 字段          | 类型    | 规则                                                                  |
|:--------------|:--------|:----------------------------------------------------------------------|
| tenant_id     | BIGINT  | 租户 FK                                                               |
| role_id       | BIGINT  | 联合 FK roles                                                         |
| permission_id | BIGINT  | FK permissions.id                                                     |
| data_scope    | TEXT    | none / self / department / department_tree / custom_departments / all |
| created_at    | TS      | 授权时间                                                              |
| created_by    | BIGINT? | 授权者                                                                |

PK(tenant_id,role_id,permission_id)；索引(tenant_id,permission_id,role_id)。scope_kind=none 仅允许 none，record 禁止 none；跨表约束由受控写函数和防御性触发器维护。all 仅代表本租户。每角色每权限一个范围，多角色按同一权限的范围并集计算，不将 A 权限的数据范围用于 B 权限。

### tenant.role_permission_departments

字段：tenant_id BIGINT、role_id BIGINT、permission_id BIGINT、department_id BIGINT、created_at TS、created_by BIGINT?。PK(tenant_id,role_id,permission_id,department_id)；联合 FK 指向 role_permissions 主键及 departments(tenant_id,id)。仅 custom_departments 可存在关联，至少一个有效部门；切换范围时原关联同事务清除。删除部门前必须清理授权引用；停用部门不产生有效范围，恢复不得隐式扩大授权，需重新审核相关授权。反向索引(tenant_id,department_id,role_id,permission_id)。

### tenant.menus

字段：id ID PK、parent_id BIGINT? FK 自身、code TEXT UNIQUE、name TEXT、route_path TEXT?、component_key TEXT?、icon TEXT?、menu_type TEXT（group/page）、permission_id BIGINT? FK permissions、sort_order INTEGER DEFAULT 0、is_visible BOOLEAN DEFAULT true、is_enabled BOOLEAN DEFAULT true、created_at TS、updated_at TS。page 必须绑定权限、路由和组件键；group 不直接授权页面。索引(parent_id,sort_order,id)，路由唯一部分索引 WHERE route_path IS NOT NULL。迁移验证无环，最大深度 10。前端组件采用固定白名单映射，不加载数据库提供的任意 URL 或脚本。只返回有权限且有权益的页面及其有效祖先；隐藏菜单不撤销 API 权限。

### tenant.rbac_events

字段：id ID PK、tenant_id BIGINT FK、actor_user_id BIGINT?、actor_member_id BIGINT?、session_id BIGINT?、event_type TEXT、target_type TEXT、target_id BIGINT?、before_data JSONB?、after_data JSONB?、reason TEXT?、request_id UUID、created_at TS。历史 actor/target 标识不设指向可删除对象的 FK；写入时验证归属。事件包括角色创建/修改/删除/恢复、授权/撤销、范围变化、所有者交接、成员恢复。索引(tenant_id,created_at DESC,id DESC)、(tenant_id,target_type,target_id,created_at)、(request_id)。仅追加，禁止普通 executor UPDATE/DELETE；查询需专门权限。成功事件与业务同事务；拒绝事件通过独立受控安全日志路径记录，不假定异常回滚后仍能保留日志。默认保留 365 天，阶段八统一归档策略；不记录令牌、密码、凭证摘要或完整敏感请求体。

## 6.3 内置角色及授权策略

| 角色           | 职责                           | 规则                                |
|:---------------|:-------------------------------|:------------------------------------|
| tenant_owner   | 租户治理、所有权交接、授权管理 | 仅 owner_member_id 对应成员，受保护 |
| tenant_admin   | 普通组织和授权管理             | 不可操作所有者及内置角色            |
| tenant_member  | 本人资料、最小工作台           | 普通邀请默认角色                    |
| tenant_auditor | 授权范围内的审计查询           | 只读                                |

所有角色均通过显式 role_permissions 授权。owner_member_id 是所有权事实来源，受保护角色必须与其一致；不设置 owner 自动绕过。初始化 pending 租户时创建角色与权限映射，初始所有者接受邀请时分配 owner，普通邀请接受分配 member；不自动授予 admin。交接在组织 guard 内同步撤销旧 owner、授予新 owner、更新指针及事件；旧成员原有普通角色保留，不自动添加管理员角色。关闭租户保留历史关系。已有租户上线前回填并验证唯一所有者角色，发现异常停止迁移开放流程。

初始权限种子（O=owner，A=admin，M=member，U=auditor）：

| 权限编码                                                 | 默认角色 | 范围                           |
|:---------------------------------------------------------|:---------|:-------------------------------|
| tenant:member:get_self                                   | O/A/M/U  | self                           |
| tenant:member:list                                       | O/A      | all                            |
| tenant:member:create/update/suspend/resume/remove        | O/A      | all                            |
| tenant:department:list/create/update/move/delete/restore | O/A      | all                            |
| tenant:position:list/create/update/delete/assign         | O/A      | all                            |
| tenant:invitation:create/revoke/list                     | O/A      | all（列表及撤销）/none（创建） |
| tenant:organization:update                               | O/A      | none                           |
| tenant:role:list/create/update/delete/restore            | O/A      | none                           |
| tenant:role:assign/revoke                                | O/A      | none                           |
| tenant:role:grant_permission/revoke_permission           | O/A      | none                           |
| tenant:permission:list                                   | O/A      | none                           |
| tenant:owner:transfer                                    | O        | none                           |
| tenant:audit:list                                        | O/U      | all                            |

斜线表示分别注册独立编码，不是通配符。成员创建及部门/岗位创建使用目标部门/父部门范围验证；无记录范围的创建操作注册 none 并另行验证目标关联权限。上述表为初始映射，实施时按此规则拆分创建操作；目录种子绑定第五阶段 core 产品的明确功能，不能凭空授予未发布功能。owner 交接、内置角色授予、权限管理类权限标记不可普通转授；owner 可在明确受保护流程中授予/撤销 admin、auditor 等内置角色，但不能普通授予 owner。admin 的权限管理能力来自内置角色，不允许复制到自定义角色。新增业务权限由迁移明确分配，不自动给 owner 全权限。

## 6.4 数据范围与防提权

| 范围               | 语义                                  |
|:-------------------|:--------------------------------------|
| self               | 资源 owner_member_id 等于当前成员     |
| department         | 资源 department_id 等于当前有效主部门 |
| department_tree    | 当前有效主部门及其有效后代            |
| custom_departments | 显式选择的有效部门，仅本级            |
| all                | 本租户全部符合业务过滤条件的记录      |
| none               | 仅无记录范围操作                      |

资源适配器必须在代码/迁移中固定资源归属字段及语义，不接受客户端字段名或 SQL 表达式。成员记录 self 使用 members.id；部门记录使用部门自身 id；普通资源使用联合 FK 的 owner_member_id、department_id。无部门成员仅可获得 self 或 all 等适用范围；无归属记录不能被 self/department 命中。部门树沿用阶段四邻接表及 20 层限制，递归防环，遇异常拒绝。部门移动会改变范围，属于高风险操作。

读取按权限范围过滤 SQL 后再分页、统计；更新/删除先验证旧记录，修改归属时还需验证新记录及目标关联；批量操作逐条校验，任一失败整体回滚；导出、搜索、聚合和关联查询使用同一范围。禁止先查全量再在 Node/Vue 过滤。范围并集通过 EXISTS 或集合查询实现，避免 JOIN 重复记录。

防提权：普通管理员只能管理自定义角色；授予权限必须为自身持有且可转授的权限，目标范围必须是授权者有效范围子集。保守比较：all 可覆盖任意同租户范围；相同 self 仅在同一主体时成立，因此普通管理员不能向其他主体转授 self；动态 department/department_tree 仅由 owner 管理（成员移动可能扩大范围）；custom_departments 仅在授权者拥有 all 或明确覆盖相同静态部门集合时允许。无法证明包含关系一律拒绝。角色分配时逐权限重新校验；编辑角色时验证所有受影响成员，禁止修改自己持有的角色、给自己授权、通过恢复成员/角色或组织变更间接提权。普通管理员不能操作 owner、内置角色持有者的授权或安全状态；组织移动若影响动态范围或受保护成员，要求 owner 及近期认证。高风险操作要求最近 5 分钟完整认证，已启用 MFA 必须完成 MFA。平台恢复沿用阶段四双人运维，不提供通用越权接口。

## 6.5 PostgreSQL RLS 与可信上下文

API 角色只有对应 API schema USAGE 和逐函数 EXECUTE。tenant_executor 拥有必要表/列权限，不拥有表、不登录、不具 BYPASSRLS。db_owner 持有表；SECURITY DEFINER 固定 search_path=pg_catalog,pg_temp，所有对象全限定名；撤销 PUBLIC EXECUTE，配置实际创建角色的默认权限。权限目录只读，跨模块仅调用受控 helper。禁止通用 SQL 执行器、任意表名/字段名参数。

每个外部 API 入口独立清空上下文 → 验证 access_token_hash、会话 audience、过期/撤销、账号 security_version → 使用阶段四受控 db_owner 引导函数解析目标租户和成员 → 验证租户状态 → 设置事务局部 app.tenant_id / app.member_id → 权益和 RBAC 校验 → 执行业务。GUC 仅为行过滤器，不是身份凭证；API 调用者可以自行 SET，故不得信任预设值。引导函数只返回验证后的最小身份投影，明确 owner SELECT 策略仅覆盖必要表，不授予 API 直接执行权。内部 helper 不得切换上下文；每次入口重新验证，不依赖前一请求。连接池使用参数化单函数调用或同一 client 的显式事务，异常 rollback，禁止跨请求复用事务。

RLS 示例（示意，依赖 helper 实现）：

```sql
ALTER TABLE tenant.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant.roles FORCE ROW LEVEL SECURITY;
CREATE POLICY rls_roles_tenant_isolation ON tenant.roles
    FOR ALL TO tenant_executor
    USING (tenant_id = common.current_tenant_id())
    WITH CHECK (tenant_id = common.current_tenant_id());
```

common.current_tenant_id() 为 STABLE、SECURITY INVOKER，安全解析 current_setting('app.tenant_id',true)，空值、非正整数、溢出返回 NULL；不得标记 IMMUTABLE。无上下文时比较为 UNKNOWN，默认拒绝。tenant.tenants 使用 id 作为归属键；所有租户表（包括 billing、关联、事件及未来业务表）启用 ENABLE/FORCE RLS。全局 auth/platform/product 和租户目录不套用 tenant_id 策略。按操作配置 SELECT/INSERT/UPDATE/DELETE 及列权限，示例 FOR ALL 不代表授予所有操作。平台治理仅对必要表设置 platform_executor 的明确目标租户策略并先验证平台会话/MFA/权限；跨租户列表使用专用最小投影函数，不提供通用业务查询。auth_executor 仅通过受控 onboarding helper 访问必要数据。多个 permissive 策略为 OR，禁止宽泛策略意外扩大访问；需要额外强制条件时使用 restrictive 策略并测试组合。避免 RLS 策略递归读取同表；RBAC/数据范围在受控业务函数内执行，RLS 负责租户边界而非替代业务授权。

联合 FK 示例：FOREIGN KEY (tenant_id,role_id) REFERENCES tenant.roles(tenant_id,id)。所有租户内关系均执行此规则；FK/唯一约束可能产生存在性侧信道，API 对不可见对象统一 404，不暴露数据库原始异常。禁止普通 API TRUNCATE、DDL、SET ROLE 到 executor、直接访问分区子表；未来分区必须验证父子表授权和 RLS。备份、迁移、复制账号是独立高权限信任边界，不宣称 RLS 能抵御超级用户或被攻破的数据库所有者。

## 6.6 API、事务及跨阶段集成

内部函数（仅授予必要调用链）：tenant.require_membership(token_hash,tenant_id)、tenant.require_permission(token_hash,tenant_id,permission_code)、tenant.resolve_data_scope(...)、tenant.assert_record_scope(...)、tenant.assert_grantable(...)、tenant.initialize_roles(...)、tenant.sync_owner_role(...)、tenant.record_rbac_event(...)。require_permission 返回可信 actor user/member/session/tenant 及权限标识，内部再根据目录调用 billing.require_feature；不接受任意 actor ID。函数签名为设计契约，具体返回复合类型与阶段二身份投影统一。高频列表使用集合 SQL，不逐行调用会话验证函数。

| HTTP（前缀 /api/tenant/:tid） | API 函数                            |
|:------------------------------|:------------------------------------|
| GET /me/permissions           | api_tenant.list_my_permissions      |
| GET /me/menus                 | api_tenant.list_my_menus            |
| GET /permissions              | api_tenant.list_permissions         |
| GET /roles                    | api_tenant.list_roles               |
| POST /roles                   | api_tenant.create_role              |
| PATCH /roles/:id              | api_tenant.update_role              |
| DELETE /roles/:id             | api_tenant.delete_role              |
| POST /roles/:id/restore       | api_tenant.restore_role             |
| PUT /roles/:id/permissions    | api_tenant.replace_role_permissions |
| GET /members/:id/roles        | api_tenant.list_member_roles        |
| PUT /members/:id/roles        | api_tenant.replace_member_roles     |
| GET /rbac-events              | api_tenant.list_rbac_events         |

替换接口对新增及撤销分别检查对应权限，角色/成员版本必须匹配；关联修改递增父实体 version，避免丢失更新。ID 与精确数字使用字符串，分页默认 20 最大 100，稳定排序；统一 {code,data,request_id}。401 无效会话，403 无权/权益不足，404 不可见对象，409 版本/状态冲突，422 参数非法。前端权限列表仅用于展示，切换租户清除旧状态，403 后刷新；不跨请求缓存服务端授权结果。

组织及 RBAC 管理写入复用 organization_guards FOR UPDATE：初步认证→按阶段四锁序取得 guard→独立 SQL 重新认证/授权→目标锁→变更→事件。平台治理先 platform.rbac_guard，多租户 guard 按 ID 升序，再 auth 用户、租户主体/成员、部门/岗位、角色及关联；涉及订阅遵循阶段五订阅锁及计量锁顺序。普通高频请求不锁组织 guard，已通过校验的在途请求允许完成；新请求实时拒绝。需要严格撤权串行化的敏感写入（授权、所有权、组织安全变更）使用 guard，并与撤权路径共享锁协议；不承诺会话撤销可追溯中断已执行事务。订阅配额写入按阶段五 FOR SHARE 订阅锁、计量行锁及幂等事务，禁止持有订阅锁后反向获取 guard。实现阶段验证隐式 FK 锁及死锁重试；仅重试完整幂等事务。

阶段四所有者专用临时授权入口在本阶段替换为显式 RBAC；邀请接受和开户事务接入默认角色；阶段五产品权益与配额接入所有普通业务入口。阶段二账号安全状态变更与阶段三/四所有者保护协议保持一致。阶段八接入 rbac_events 统一审计查询及归档，不重复写同一事件。

## 6.7 迁移、测试与验收

迁移顺序：目录 permissions → roles → member_roles/role_permissions → 自定义部门关联 → menus/events → 必要引导函数及约束触发器 → RLS/GRANT → core 功能和权限种子 → 内置角色回填 → Repeatable 函数 → 替换阶段四临时入口 → 验收后开放。Flyway 版本接续实际序列；Versioned 不依赖尚未执行的 Repeatable。新旧 API 兼容采用 Expand-Contract；生产不执行开发 seeds。回填期间暂停相关管理写入或使用同一 guard，异常租户不得开放。所有权限与函数所有者显式部署。

| 测试     | 验收标准                                                             |
|:---------|:---------------------------------------------------------------------|
| 真实角色 | API 不能直接读写表、调用内部 helper、SET ROLE、DDL 或绕过 RLS        |
| 身份     | 伪造 user_id、tenant_id、GUC、平台令牌、过期或撤销会话均拒绝         |
| RLS      | 无上下文默认拒绝；跨租户读写、插入、更新归属均失败；连接池复用无泄露 |
| FK       | 跨租户成员角色、部门范围及业务关联均失败                             |
| RBAC     | 多角色并集、停用角色、删除成员、无权限默认拒绝                       |
| 数据范围 | self、部门、子树、自定义、all、无部门、跨权限范围混用、批量及导出    |
| 防提权   | 自我授权、修改自身角色、超范围授予、动态范围间接提权、恢复绕过均拒绝 |
| 所有者   | 初始化、交接、恢复及并发撤销保持唯一受保护角色与指针一致             |
| 权益     | 未订阅、过期、暂停、功能禁用、超额均按契约拒绝；owner 无绕过         |
| 并发     | 授权替换版本冲突、撤权与敏感写入、组织移动、订阅计量及死锁重试       |
| 审计     | 成功变更与事件原子提交，失败不泄露秘密，审计查询按租户授权           |
| 迁移     | 全新安装、历史升级、回填失败、默认权限、函数签名兼容                 |

使用 pgTAP 与 Node 多连接集成测试；EXPLAIN (ANALYZE, BUFFERS) 在测试库检查租户前缀索引、权限 EXISTS、部门递归及列表分页。禁止以超级用户测试代替运行时角色验证。性能目标在实际数据规模与压测基线确定，不虚构吞吐量。

## 6.8 定稿说明

自主确定四种内置角色、权限级数据范围、多角色并集、保守转授规则、10 层菜单深度、365 天 RBAC 事件默认保留期及复用组织 guard。首版不引入 ABAC DSL、角色继承、跨租户共享、通用审批引擎或 Redis 授权缓存。本文为设计定稿，不含完整可执行 DDL/PL/pgSQL，尚未运行迁移、权限测试或并发测试；跨阶段集成是明确实施依赖而非待确认事项。
