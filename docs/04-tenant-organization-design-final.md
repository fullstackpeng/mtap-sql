# 阶段四：租户与组织架构设计规范

> 版本：V1.0｜状态：设计定稿（自主选型）｜尚未实施或运行测试

## 4.1 架构与职责边界

依赖 `01-database-foundation-final.md`、`02-auth-design-final.md`、`03-platform-rbac-design-final.md`。沿用 PostgreSQL + SQL/PL/pgSQL、Node.js + Fastify + pg、Vue 3 Options API + Element Plus；无 ORM；11 个规划 Schema、9 个数据库角色不变。

采用共享数据库、共享表、tenant_id 隔离。一个全局账号可以加入多个租户；租户成员是账号在某个租户中的独立业务身份。平台成员与租户成员相互独立，平台管理员不自动获得租户成员权限。

- 平台端负责租户开户、激活、暂停、恢复、关闭及受控所有者恢复。
- 租户端负责组织资料、部门、岗位、成员、邀请及所有者交接。
- 第五阶段负责套餐、订阅、配额及功能权益；本阶段不创建虚拟订阅记录。
- 第六阶段负责租户 RBAC、菜单、数据范围及完整 RLS 策略；本阶段必须先建立租户表的安全隔离基线，不等待第六阶段才保护数据。
- 第八阶段负责统一审计查询、归档与保留策略。本阶段记录组织安全事件，不重复写入同一事件。

认证沿用不透明 Access Token 的 SHA-256 摘要；每次调用在数据库验证会话、账号、audience、成员身份及租户状态。tenant_id 是待验证的目标选择器，不是身份凭据。禁止信任客户端 actor_user_id、角色或自定义 GUC。Node 不直接访问业务表。

## 4.2 核心表关系

```mermaid
erDiagram
    TENANTS ||--o{ MEMBERS : contains
    AUTH_USERS ||--o{ MEMBERS : joins
    TENANTS ||--o{ DEPARTMENTS : contains
    DEPARTMENTS o|--o{ DEPARTMENTS : parent
    DEPARTMENTS o|--o{ MEMBERS : primary_department
    TENANTS ||--o{ POSITIONS : defines
    MEMBERS ||--o{ MEMBER_POSITIONS : holds
    POSITIONS ||--o{ MEMBER_POSITIONS : assigned
    TENANTS ||--o{ INVITATIONS : issues
    AUTH_USERS ||--o{ INVITATIONS : target
    TENANTS ||--o{ OWNERSHIP_TRANSFERS : transfers
    TENANTS ||--o{ ORGANIZATION_EVENTS : records
```

8 张核心表：tenants、members、departments、positions、member_positions、invitations、ownership_transfers、organization_events；另设 tenant.organization_guards 技术锁表。所有对象位于 tenant Schema。

约定：ID = BIGINT GENERATED ALWAYS AS IDENTITY；TS = TIMESTAMPTZ；? 表示可空，其他字段 NOT NULL。实体 id 为 PK；created_at 默认 now()；可变实体 updated_at 使用 common.tf_set_updated_at；version INTEGER DEFAULT 1 且大于 0。所有租户子实体具有 tenant_id FK → tenants.id；需要被租户内部引用的实体建立 UNIQUE(tenant_id,id)。联合外键默认 RESTRICT，显式命名。API JSON 中 BIGINT 使用字符串。

## 4.3 租户主体与生命周期

### tenant.tenants

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| code | TEXT | 全局唯一，3–64 字符，小写字母数字及连字符，创建后不可修改 |
| name | TEXT | trim 后 1–150 字符 |
| description | TEXT? | 最多 2000 字符 |
| logo_url | TEXT? | HTTPS 或受控资源地址 |
| timezone | TEXT | 默认 UTC，校验 IANA 名称 |
| locale | TEXT | 默认 zh-CN，受支持语言集合 |
| status | TEXT | pending / active / suspended / closed，默认 pending |
| owner_member_id | BIGINT? | 联合 FK (id,owner_member_id) → members(tenant_id,id) |
| activated_at | TS? | 首次激活时间 |
| suspended_at | TS? | 当前暂停时间 |
| closed_at | TS? | 关闭时间 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 乐观锁 |

索引 UNIQUE(code)、(status,id)。code 永久保留，不因关闭而释放。租户主体不设置 deleted_at。owner_member_id 是唯一所有权事实来源，不在 members 冗余 is_owner；所有者不等于某个可任意编辑的 RBAC 角色。pending 可无所有者，active/suspended 必须有所有者；closed 保留历史指针。循环外键在 members 创建后通过 ALTER TABLE 添加。所有者成员有效性由受控事务维护，不能仅靠 FK 判断。

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> active
    pending --> closed
    active --> suspended
    suspended --> active
    active --> closed
    suspended --> closed
```

激活必须存在有效所有者、根部门及初始化记录；第五、六阶段上线后追加权益和内置角色初始化检查。暂停阻断该租户业务访问，保留组织关系；恢复重新检查所有者与初始化条件；关闭为终态，撤销未消费邀请及交接请求，禁止普通业务写入。关闭不级联删除历史数据。跨租户账号会话不因单个租户暂停而全局撤销；每次业务调用重新验证目标租户状态。租户关闭后的数据清理由独立合规流程完成。

## 4.4 租户成员

### tenant.members

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| user_id | BIGINT | FK auth.users.id |
| department_id | BIGINT? | 联合 FK departments |
| employee_code | TEXT? | 1–64 字符，租户内唯一（非空且未退出） |
| display_name | TEXT? | 租户内展示名，空时使用全局展示名 |
| status | TEXT | pending / active / suspended / removed |
| joined_at | TS? | 首次加入时间 |
| removed_at | TS? | 退出时间 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 乐观锁 |

UNIQUE(tenant_id,user_id)、UNIQUE(tenant_id,id)；部分唯一索引(tenant_id,employee_code) WHERE employee_code IS NOT NULL AND status <> 'removed'；索引(tenant_id,status,id)、(tenant_id,department_id,id)、(user_id,status,tenant_id)。

同一账号在同一租户只有一个稳定成员身份。pending → active，active ↔ suspended，pending/active/suspended → removed。removed 不走普通恢复接口；重新加入须新邀请、重新确认身份，并清空旧角色、岗位和部门后显式重新激活原成员记录，保留历史审计。不得通过邀请绕过 suspended 状态。removed_at 仅 removed 时非空；joined_at 保留首次加入时间，重新加入事件单独记录。

成员暂停保留岗位及未来角色关联但不授予有效权限；移除清除岗位和未来角色关联、解除部门、撤销相关待处理邀请及交接。所有者不得被普通暂停、移除或自行退出，必须先完成交接。全局账号停用或关闭不自动删除成员关系；主动账号关闭若涉及所有者必须先交接，安全强制停用不得被阻止，进入平台受控恢复流程。租户有效性检查必须结合 auth 账号状态。

## 4.5 部门树

### tenant.departments

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| parent_id | BIGINT? | 联合自引用 FK |
| code | TEXT | 1–64 字符 |
| name | TEXT | trim 后 1–100 字符 |
| sort_order | INTEGER | 默认 0 |
| is_enabled | BOOLEAN | 默认 TRUE |
| deleted_at | TS? | 软删除 |
| deleted_by | BIGINT? | FK auth.users.id |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 乐观锁 |

采用邻接表（Adjacency List）+ PostgreSQL WITH RECURSIVE，不引入 ltree 或闭包表。每租户恰有一个未删除根部门，parent_id NULL；部分唯一索引(tenant_id) WHERE parent_id IS NULL AND deleted_at IS NULL；根部门不可移动、删除或停用。初始化根部门 code='root'，名称默认“总部门”。普通部门必须有有效父节点。CHECK(parent_id IS NULL OR parent_id <> id)；UNIQUE(tenant_id,id)；部分唯一索引(tenant_id,code) WHERE deleted_at IS NULL；索引(tenant_id,parent_id,sort_order,id) WHERE deleted_at IS NULL。

最大深度 20（根深度 1）。新增和移动在租户 guard 锁内验证目标父节点、递归祖先及子树深度；拒绝自引用、移动到后代、跨租户关联及超过深度限制。查询递归带路径防环和深度保护，异常数据报错而非静默忽略。部门停用要求没有启用子部门和有效成员；恢复要求祖先有效。删除要求无未删除子部门、无非 removed 成员引用；恢复检查父节点、深度、编码冲突。成员只能分配到未删除且启用的部门；无部门成员允许存在。删除/移动不隐式转移成员。

示例查询（内部函数，p_tenant_id 已验证）：

```sql
WITH RECURSIVE tree AS (
    SELECT d.id, d.parent_id, d.name, 1 AS depth,
           ARRAY[d.id] AS path
    FROM tenant.departments AS d
    WHERE d.tenant_id = p_tenant_id
      AND d.parent_id IS NULL AND d.deleted_at IS NULL
    UNION ALL
    SELECT d.id, d.parent_id, d.name, t.depth + 1,
           t.path || d.id
    FROM tenant.departments AS d
    JOIN tree AS t ON d.parent_id = t.id
    WHERE d.tenant_id = p_tenant_id
      AND d.deleted_at IS NULL AND t.depth < 20
      AND NOT d.id = ANY(t.path)
)
SELECT * FROM tree;
```

此示例只展示递归机制；正式实现另做异常检测、权限过滤及兄弟节点排序。

## 4.6 岗位与成员岗位关系

### tenant.positions

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| code | TEXT | 1–64 字符 |
| name | TEXT | 1–100 字符 |
| description | TEXT? | 描述 |
| sort_order | INTEGER | 默认 0 |
| is_enabled | BOOLEAN | 默认 TRUE |
| deleted_at | TS? | 软删除 |
| deleted_by | BIGINT? | FK auth.users.id |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 乐观锁 |

UNIQUE(tenant_id,id)；部分唯一索引(tenant_id,code) WHERE deleted_at IS NULL；索引(tenant_id,is_enabled,sort_order,id) WHERE deleted_at IS NULL。岗位属于租户，不固定绑定部门，可跨部门使用。岗位只表达组织职能，不自动授予系统权限。

### tenant.member_positions

| 字段 | 类型 | 规则 |
|---|---|---|
| tenant_id | BIGINT | FK tenants |
| member_id | BIGINT | 联合 FK members |
| position_id | BIGINT | 联合 FK positions |
| is_primary | BOOLEAN | 默认 FALSE |
| created_at | TS | 创建时间 |
| created_by | BIGINT? | FK auth.users.id |

PK(tenant_id,member_id,position_id)；部分唯一索引(tenant_id,member_id) WHERE is_primary；反向索引(tenant_id,position_id,member_id)。一个成员可有多个岗位，最多一个主岗位，不强制存在主岗位。新增仅允许有效成员和有效岗位；停用或删除岗位前必须解除全部关联；关联物理删除，历史由事件保留。设置主岗位先清除旧主岗位再设置新主岗位，整个操作同事务且受 guard 保护。

## 4.7 邀请与开户

### tenant.invitations

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| target_user_id | BIGINT | FK auth.users.id |
| invited_by | BIGINT? | 联合 FK members；平台开户时为空 |
| issued_by_user_id | BIGINT | FK auth.users.id |
| department_id | BIGINT? | 联合 FK departments |
| token_hash | BYTEA | UNIQUE，32 字节 |
| purpose | TEXT | member / initial_owner |
| status | TEXT | pending / accepted / revoked / expired |
| expires_at | TS | 默认创建后 24 小时 |
| accepted_at | TS? | 接受时设置 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

部分唯一索引(tenant_id,target_user_id) WHERE status='pending'；部分唯一索引(tenant_id) WHERE status='pending' AND purpose='initial_owner'；索引(tenant_id,status,expires_at)。初始所有者邀请仅平台开户/恢复流程可签发，普通成员邀请仅 active 租户授权成员签发。邀请绑定指定全局账号，不允许凭邮箱字符串临时绑定他人。不存在账号时由 auth 受控开户，验证邮箱并设置密码后才允许接受邀请。

Node crypto 生成 32 随机字节，数据库仅保存 SHA-256 摘要；原文通过已验证邮箱送达，不写日志。过期以实际时间判定，不依赖定时清理。重发先撤销旧邀请；发信失败可重试或重新签发。邀请接受通过 api_auth 的受限 onboarding 接口，验证目标账号、tenant audience 或受控 onboarding 身份、令牌、期限和目标租户状态；不得要求已存在 active 成员。普通邀请只允许 active 租户；initial_owner 仅 pending 租户。接受、成员激活、部门校验、所有者设置（如适用）和事件写入在同一事务完成。普通邀请不自动分配岗位或权限。第五阶段上线后邀请接受需检查成员配额；第六阶段上线后按明确规则分配默认最小角色，不自动授予管理员。

## 4.8 所有者保护与交接

### tenant.ownership_transfers

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| from_member_id | BIGINT | 联合 FK members |
| to_member_id | BIGINT | 联合 FK members |
| status | TEXT | pending / accepted / cancelled / expired |
| expires_at | TS | 创建后 24 小时 |
| accepted_at | TS? | 接受时间 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

CHECK(from_member_id <> to_member_id)；部分唯一索引(tenant_id) WHERE status='pending'；索引(tenant_id,status,expires_at)。

每租户只有一个所有者。交接由当前有效所有者发起，目标必须为同租户 active 成员且全局账号有效。双方分别完成 5 分钟内的近期完整认证（已启用 MFA 的账号必须完成 MFA），目标本人接受；不得由发起人代为确认。接受时重新检查当前所有者、目标身份、租户状态和有效期，锁内原子更新 owner_member_id、关闭交接请求并记录事件。旧所有者不自动退出；第六阶段上线后必须同步撤销其受保护所有者角色并赋予新所有者，不能保留隐式所有者权限。普通角色是否保留由明确授权规则决定。

所有者失联或账号被安全停用时，由平台受控双人运维流程核验组织归属和恢复证据，指定有效目标成员；首版不提供普通 HTTP 强制转移接口。数据库记录执行人、目标、原因及审批证据引用；双人审批由独立运维流程保证，不宣称数据库自动验证外部审批。不得绕过平台 owner 保护。恢复过程不解除全局账号安全停用。

## 4.9 事务、并发与初始化

### tenant.organization_guards

`tenant_id BIGINT PRIMARY KEY REFERENCES tenant.tenants(id) ON DELETE RESTRICT`。每租户一行，创建租户时初始化。组织变更、邀请消费、所有者交接、生命周期变更和未来租户 RBAC 管理写入共享此锁。低频管理写入按租户串行化，不影响不同租户并行；普通查询不加 guard 锁。

READ COMMITTED：先初步验证会话，取得 guard 的 SELECT FOR UPDATE 后通过独立 SQL 重新验证会话、权限、租户状态和目标数据。统一锁顺序：涉及平台治理时 platform.rbac_guard → tenant guard（多租户按 ID 升序）→ auth 用户行（按 ID 升序）→ tenant 主体及成员 → 部门/岗位 → 关联及邀请。全局账号主动状态变更须遵循同一顺序；涉及所有者集合变化时使用平台 guard 作为协调锁，重新读取所有权集合，避免检查遗漏。安全强制停用允许导致暂时无有效所有者，但必须阻断所有者操作并记录恢复事件。禁止持有 auth 用户行锁再等待 guard。跨模块锁协议需在实现时统一验证，避免死锁；高频业务不使用组织 guard。

开户事务：平台权限校验 → 创建 pending 租户 → 创建 guard → 初始化根部门 → 签发初始所有者邀请 → 写入事件 → 提交。接受初始邀请后设置所有者；平台显式激活。邮件发送、外部账号开户不假定与不同连接池处于同一事务，采用幂等状态及受控补偿。第六阶段加入角色初始化，第五阶段加入订阅初始化；激活前必须通过已上线模块的完整性检查。未完成初始化不得开放业务端。

## 4.10 权限与 RLS 安全基线

业务表归 db_owner；platform_api、tenant_api、auth_api 仅获各自 API Schema USAGE 和逐函数 EXECUTE。业务函数 SECURITY DEFINER 归对应 executor，固定 search_path = pg_catalog, pg_temp，全限定对象名；撤销 PUBLIC EXECUTE，配置实际创建者的默认权限。executor 不拥有业务表、不具备 BYPASSRLS，不向 API 角色授予 executor 成员资格。

租户子表 ENABLE/FORCE ROW LEVEL SECURITY；tenants 使用 id 作为租户归属键。平台仅通过明确的平台租户管理函数访问必要字段，不能默认查询租户业务数据。平台跨租户策略仅授予 platform_executor 所需表及操作；函数内必须验证 platform audience、MFA 和明确权限。认证 executor 不直接访问组织表，仅执行受控 onboarding/身份保护内部函数。

租户 executor 的 RLS 采用事务局部 tenant 上下文作为行过滤器，但该上下文不是身份凭据。每个对外入口先清空上下文，调用受控会话验证及成员解析函数，验证成功后才由可信函数设置目标 tenant_id；任何未设置或非法值默认拒绝。成员解析存在 RLS 引导依赖：使用专门的受控 SECURITY DEFINER 查询函数（归 db_owner，且只针对必要成员表设置明确的 owner SELECT 策略，FORCE RLS 下仍适用），只返回已验证会话对应的成员与租户最小状态；不得对 API 角色直接授权。该函数固定 search_path、无动态 SQL、不可接受任意 actor ID。内部调用不得切换租户上下文；连接池事务结束后局部设置自动失效。所有 API 函数独立验证身份，不依赖调用者预设 GUC。RLS 作为纵深防御，联合 FK 负责完整性，两者均不可省略。

第六阶段前，租户管理接口只允许有效所有者执行明确的组织管理操作，其他成员仅可查看本人身份及租户选择列表；不是通用 RBAC 绕过。第六阶段上线后替换为显式权限校验，并为所有者配置受保护权限。平台端按第三阶段 RBAC 注册 platform:tenant:list/get/create/activate/suspend/resume/close/update；运营角色仅获明确授予的普通运营权限，关闭和所有者恢复为高风险受保护操作。租户权限编码预留 tenant:member:list/create/update/suspend/resume/remove、tenant:department:list/create/update/move/delete/restore、tenant:position:list/create/update/delete/assign、tenant:invitation:create/revoke/list、tenant:organization:update；第六阶段再正式注册，未实现权限不提前授予。

## 4.11 API 与 PL/pgSQL 契约

所有普通业务接口由 Node 提取令牌摘要传入函数；租户接口同时传入目标 tenant_id。分页默认 20、最大 100，稳定排序；列表不返回认证凭证或邀请摘要。修改接口传入 version，状态操作在锁内检查当前状态。HTTP 错误映射沿用前阶段：401 无效认证，403 无权，404 不可见资源，409 状态/版本/唯一性冲突，422 参数非法。不得将数据库内部异常、SQL 或其他租户信息返回客户端。

| HTTP | 数据库函数 | 职责 |
|---|---|---|
| GET /api/platform/tenants | api_platform.list_tenants | 平台分页查询 |
| GET /api/platform/tenants/:id | api_platform.get_tenant | 平台详情 |
| POST /api/platform/tenants | api_platform.create_tenant | 开户与初始化 |
| PATCH /api/platform/tenants/:id | api_platform.update_tenant | 资料更新 |
| POST /api/platform/tenants/:id/activate | api_platform.activate_tenant | 激活 |
| POST /api/platform/tenants/:id/suspend | api_platform.suspend_tenant | 暂停 |
| POST /api/platform/tenants/:id/resume | api_platform.resume_tenant | 恢复 |
| POST /api/platform/tenants/:id/close | api_platform.close_tenant | 关闭 |
| GET /api/tenant/tenants | api_tenant.list_my_tenants | 当前账号租户选择；受控跨租户最小投影 |
| GET /api/tenant/:tid/me | api_tenant.get_my_membership | 当前成员 |
| PATCH /api/tenant/:tid/profile | api_tenant.update_tenant_profile | 组织资料 |
| GET /api/tenant/:tid/members | api_tenant.list_members | 成员列表 |
| PATCH /api/tenant/:tid/members/:id | api_tenant.update_member | 资料及部门 |
| POST /api/tenant/:tid/members/:id/suspend | api_tenant.suspend_member | 暂停 |
| POST /api/tenant/:tid/members/:id/resume | api_tenant.resume_member | 恢复 |
| DELETE /api/tenant/:tid/members/:id | api_tenant.remove_member | 移除 |
| GET /api/tenant/:tid/departments | api_tenant.list_departments | 部门树 |
| POST /api/tenant/:tid/departments | api_tenant.create_department | 创建 |
| PATCH /api/tenant/:tid/departments/:id | api_tenant.update_department | 修改资料 |
| POST /api/tenant/:tid/departments/:id/move | api_tenant.move_department | 移动 |
| POST /api/tenant/:tid/departments/:id/enable | api_tenant.enable_department | 启用 |
| POST /api/tenant/:tid/departments/:id/disable | api_tenant.disable_department | 停用 |
| DELETE /api/tenant/:tid/departments/:id | api_tenant.delete_department | 软删除 |
| POST /api/tenant/:tid/departments/:id/restore | api_tenant.restore_department | 恢复 |
| GET /api/tenant/:tid/positions | api_tenant.list_positions | 岗位列表 |
| POST /api/tenant/:tid/positions | api_tenant.create_position | 创建 |
| PATCH /api/tenant/:tid/positions/:id | api_tenant.update_position | 修改资料/启停 |
| DELETE /api/tenant/:tid/positions/:id | api_tenant.delete_position | 软删除 |
| PUT /api/tenant/:tid/members/:id/positions | api_tenant.set_member_positions | 原子替换岗位集合 |
| GET /api/tenant/:tid/invitations | api_tenant.list_invitations | 邀请列表 |
| POST /api/tenant/:tid/invitations | api_tenant.create_invitation | 签发 |
| DELETE /api/tenant/:tid/invitations/:id | api_tenant.revoke_invitation | 撤销 |
| POST /api/auth/tenant-invitations/accept | api_auth.accept_tenant_invitation | 受控接受 |
| POST /api/tenant/:tid/ownership-transfers | api_tenant.create_ownership_transfer | 发起 |
| POST /api/tenant/:tid/ownership-transfers/:id/accept | api_tenant.accept_ownership_transfer | 目标接受 |
| DELETE /api/tenant/:tid/ownership-transfers/:id | api_tenant.cancel_ownership_transfer | 发起人取消 |

内部函数规划：tenant.initialize_tenant、tenant.require_membership、tenant.require_owner、tenant.lock_organization、tenant.validate_department_move、tenant.consume_invitation、tenant.assert_owner_integrity、tenant.record_organization_event。仅按调用链授予必要 EXECUTE。租户列表采用受控最小投影引导函数，不使用任意 tenant_id 的 RLS 绕过。高风险关闭和所有权交接要求近期认证；状态变更需记录原因。

## 4.12 组织审计事件

### tenant.organization_events

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| tenant_id | BIGINT | FK tenants |
| actor_user_id | BIGINT? | FK auth.users.id；系统事件可空 |
| actor_member_id | BIGINT? | 联合 FK members |
| actor_platform_member_id | BIGINT? | FK platform.members.id |
| event_code | TEXT | 稳定事件编码 |
| target_type | TEXT | tenant/member/department/position/invitation/ownership |
| target_id | BIGINT? | 逻辑目标，不设多态 FK |
| reason | TEXT? | 高风险事件必填 |
| before_data | JSONB? | 脱敏对象 |
| after_data | JSONB? | 脱敏对象 |
| request_id | UUID | 请求关联标识 |
| created_at | TS | 默认 now() |

索引(tenant_id,created_at DESC,id DESC)、(tenant_id,target_type,target_id,created_at DESC)、(request_id)。只允许受控 INSERT，运行时禁止 UPDATE/DELETE。成功变更与事件同事务提交；失败安全事件由 Node 在回滚后经受控安全事件接口记录，不能假设事务回滚后日志仍存在。禁止保存令牌、摘要、密码、验证码、完整敏感身份信息。第八阶段统一读取和归档，不重复记录。

## 4.13 迁移与测试验收

迁移顺序：创建 tenants → guards → departments → members → 添加 owner 联合 FK → positions/member_positions → invitations/ownership_transfers/events → 创建必要引导函数与触发器 → RLS/GRANT → 平台权限种子 → Repeatable 业务函数。版本号接续前三阶段实际 Flyway 序列，不预占具体编号。Versioned 依赖的函数必须先在 Versioned 创建。生产不执行开发 seeds。跨阶段 auth 需补充租户 onboarding、最小身份投影、所有者状态保护及近期认证验证；第五阶段需接入配额和订阅检查，第六阶段需接入显式 RBAC 和所有者角色交接。上述为明确实施依赖，不是待选方案。

| 测试类别 | 验收条件 |
|---|---|
| 租户隔离 | A 不能查询、修改、关联 B 的成员/部门/岗位；联合 FK 拒绝跨租户引用 |
| RLS | 无上下文、伪造 GUC、连接池复用、直接表访问均不能获得未授权数据 |
| 身份 | platform token 不能调用 tenant API；账号停用即时阻断新请求 |
| 生命周期 | pending/暂停/关闭限制正确；关闭不可恢复；开户失败整体回滚 |
| 部门 | 拒绝循环、跨租户移动、超深度、删除根、删除有成员部门 |
| 岗位 | 多岗位正常；并发设置主岗位最多一个；无效岗位不可分配 |
| 邀请 | 过期、重复消费、目标不符、跨租户、暂停租户均拒绝 |
| 所有者 | 普通移除拒绝；双方认证；并发交接只有一个成功；旧权限正确处理 |
| 并发 | 同租户 guard 串行；不同租户可并行；账号状态与交接锁序无死锁 |
| 审计 | 成功操作原子记录；失败独立记录；无敏感凭证 |
| 迁移 | 全新安装与前三阶段升级通过；真实 API 角色执行 pgTAP 与集成测试 |

## 4.14 定稿结论

确定共享表多租户、全局账号多租户成员、单一受保护所有者、单根邻接部门树、成员单主部门、多岗位及可选主岗位、受控邀请、租户级组织锁、联合外键、RLS 安全基线。首版不引入多部门兼职、矩阵组织、动态组织类型、通用审批引擎或岗位自动授权。默认语言 zh-CN、根部门深度上限 20、邀请及交接有效期 24 小时为本阶段自主确定的默认值。当前为设计定稿，不代表完整 DDL、PL/pgSQL、迁移脚本已生成或数据库已通过实测。
