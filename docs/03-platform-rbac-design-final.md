# 阶段三：平台管理与权限体系设计规范

> 版本：V1.0｜状态：设计定稿（自主选型）｜尚未实施或运行测试

## 3.1 架构与边界

依赖 `01-database-foundation-final.md`、`02-auth-design-final.md`。沿用 PostgreSQL + SQL/PL/pgSQL、Node.js + Fastify + pg、Vue 3 Options API + Element Plus，无 ORM；9 个数据库角色及 11 个规划 Schema 不变。

平台是 SaaS 运营控制面，负责平台人员、平台权限、租户运营及产品运营入口。全局账号由 auth 管理；平台成员是账号在平台侧的授权身份；租户成员、租户 RBAC、套餐订阅和通用审计实体分别由后续阶段定义。本阶段不提前创建这些业务表，也不授予平台人员默认访问租户业务数据的能力。

采用显式授权 RBAC：成员可拥有多个角色，权限取有效角色权限并集，默认拒绝；不引入角色继承、显式拒绝规则、个人直接授权、通配符权限或部门数据范围。平台角色与 PostgreSQL Role 完全独立。菜单只负责导航展示，不是授权凭据。

```mermaid
flowchart TD
  V[Vue 平台端] --> N[Fastify / platformPool]
  N --> A[api_platform]
  A --> S[auth 内部会话验证]
  A --> P[platform RBAC]
  P --> B[经授权的平台业务操作]
  B --> L[审计事件]
```

每次调用传递 Access Token 的 SHA-256 摘要，由数据库验证有效会话、platform audience、账号状态、安全版本、WebAuthn MFA，再验证平台成员及权限。禁止信任请求中的 actor_user_id、角色编码或前端菜单；禁止以调用者可设置的 GUC 作为身份凭据。

## 3.2 核心表关系

```mermaid
erDiagram
  AUTH_USERS ||--o| MEMBERS : belongs
  MEMBERS ||--o{ MEMBER_ROLES : receives
  ROLES ||--o{ MEMBER_ROLES : assigned
  ROLES ||--o{ ROLE_PERMISSIONS : grants
  PERMISSIONS ||--o{ ROLE_PERMISSIONS : includes
  MENUS o|--o{ MENUS : parent
  PERMISSIONS o|--o{ MENUS : gates
  MEMBERS ||--o{ INVITATIONS : issues
  AUTH_USERS ||--o{ INVITATIONS : target
  MEMBERS ||--o{ RBAC_EVENTS : acts
```

8 张本阶段核心表：members、roles、permissions、member_roles、role_permissions、menus、invitations、rbac_events（均在 platform Schema）。另设 `platform.rbac_guard` 单行技术锁表，不属于业务实体。rbac_events 是本阶段安全变更记录，后续通用审计阶段可接入统一查询和归档，但不重复写入相同事件。

字段约定：ID = BIGINT GENERATED ALWAYS AS IDENTITY；TS = TIMESTAMPTZ；`?` 表示可空，其他字段 NOT NULL。所有主外键 BIGINT；实体 id 为 PK；时间默认 UTC，created_at 默认 now()，updated_at 由 common 触发器维护。约束显式命名，外键默认 RESTRICT。平台表不含 tenant_id。JSON 中 BIGINT 一律字符串。

## 3.3 平台成员与邀请

### platform.members

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| user_id | BIGINT | FK auth.users.id，UNIQUE |
| status | TEXT | pending / active / suspended / removed，默认 pending |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id；仅初始化允许 NULL |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 默认 1，正数 |

账号与平台成员一对零或一；不复制用户名、密码、邮箱。pending 仅用于开户和 MFA 注册，不授予平台业务访问。active 必须对应有效全局账号，登录时仍需实时检查 auth 状态。suspended 可恢复；removed 为终止状态，保留历史身份，不自动复用。若需重新聘用同一账号，通过受控恢复流程显式重建授权（removed 不走普通恢复接口；首版不开放此流程）。停用和移除撤销平台会话，不能误撤销同一账号的租户会话；移除清空角色关联，暂停保留关联。恢复不自动创建会话。成员列表只通过 auth 内部最小投影函数取得展示名和必要身份标识，不直接读取凭证。

索引(status,id)，UNIQUE(user_id)。

### platform.invitations

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| target_user_id | BIGINT | FK auth.users.id |
| invited_by | BIGINT | FK platform.members.id |
| token_hash | BYTEA | UNIQUE，长度32 |
| status | TEXT | pending / accepted / revoked / expired |
| expires_at | TS | 创建后24小时 |
| accepted_at | TS? | 接受时设置 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

部分唯一索引(target_user_id) WHERE status='pending'；索引(status,expires_at)。过期判断始终依据 expires_at，不依赖定时任务；重新邀请先在事务内关闭旧邀请。令牌由 Node crypto 生成32随机字节，数据库只存 SHA-256 摘要，原文仅通过已验证邮箱送达，禁止日志记录。邀请绑定指定全局账号，不按邮箱字符串临时绑定其他账号。

开户采用第二阶段受控 auth 流程；尚无账号时先创建 pending 全局账号并验证邮箱、设置密码、注册 WebAuthn。平台邀请不替代身份验证。接受接口由 api_auth 的受限 onboarding 流程调用 platform 内部函数，要求已验证目标账号、完整 MFA、有效一次性邀请；不要求已有 active 平台成员，避免循环依赖。普通平台 API 不开放此例外。接受邀请只激活成员，不自动授予角色；授权管理员随后显式分配角色。开户、发信失败可重试，跨连接池步骤不假定同一事务；使用幂等状态与受控补偿。邀请消费、成员激活、审计在同一数据库事务。

## 3.4 角色、权限与授权关系

### platform.roles

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| code | TEXT | 全局 UNIQUE，不可变，snake_case，3–64字符 |
| name | TEXT | 1–100字符 |
| description | TEXT? | 描述 |
| is_builtin | BOOLEAN | 默认 false |
| is_enabled | BOOLEAN | 默认 true |
| deleted_at | TS? | 软删除 |
| deleted_by | BIGINT? | FK auth.users.id |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| created_by | BIGINT? | FK auth.users.id |
| updated_by | BIGINT? | FK auth.users.id |
| version | INTEGER | 默认1，正数 |

编码永久保留，不因软删除复用。内置角色不能由运行时修改、停用或删除；自定义角色删除前要求无成员关联，清理角色权限关系并记录审计。停用角色立即停止其授权效果。恢复角色前重新校验权限和授权范围，首版删除不开放恢复。

### platform.permissions

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| code | TEXT | UNIQUE，platform:模块:操作 |
| name | TEXT | 1–100字符 |
| description | TEXT? | 描述 |
| module | TEXT | 模块标识，与 code 一致 |
| risk_level | TEXT | normal / high |
| is_delegable | BOOLEAN | 是否允许自定义角色获得 |
| is_enabled | BOOLEAN | 默认 true |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

权限是代码契约，仅 Migration 创建、修改和停用，不提供运行时新增权限接口。权限编码不可复用。停用权限立即失效；废弃权限保留历史记录。索引(module,is_enabled)。

### platform.member_roles

| 字段 | 类型 | 规则 |
|---|---|---|
| member_id | BIGINT | FK members.id |
| role_id | BIGINT | FK roles.id |
| created_at | TS | 授权时间 |
| created_by | BIGINT? | FK auth.users.id |

PK(member_id,role_id)，反向索引(role_id,member_id)。撤销使用物理删除，历史由审计保留。禁止重复授权；幂等重复请求不产生重复关系。

### platform.role_permissions

| 字段 | 类型 | 规则 |
|---|---|---|
| role_id | BIGINT | FK roles.id |
| permission_id | BIGINT | FK permissions.id |
| created_at | TS | 创建时间 |
| created_by | BIGINT? | FK auth.users.id |

PK(role_id,permission_id)，反向索引(permission_id,role_id)。无额外 id。内置角色权限仅由 Migration 修改。

## 3.5 内置角色与权限目录

| 角色编码 | 职责 |
|---|---|
| platform_owner | 平台治理、受保护授权及全部已显式分配权限 |
| security_admin | 成员管理、邀请、普通角色管理及授权 |
| operations_admin | 租户运营、产品运营（后续模块实现） |
| auditor | 只读审计、成员与角色查询 |

不使用 owner 自动绕过检查；所有角色均通过 role_permissions 显式授予权限。新增权限必须在 Migration 中明确分配，不自动赋予任何角色。以下为本阶段初始权限；O=owner，S=security_admin，P=operations_admin，A=auditor。

| 权限编码 | 内置角色 | 风险 | 可委派 |
|---|---|---|---|
| platform:member:list | O,S,A | normal | 是 |
| platform:member:get | O,S,A | normal | 是 |
| platform:member:invite | O,S | high | 是 |
| platform:member:suspend | O,S | high | 是 |
| platform:member:resume | O,S | high | 是 |
| platform:member:remove | O,S | high | 是 |
| platform:role:list | O,S,A | normal | 是 |
| platform:role:get | O,S,A | normal | 是 |
| platform:role:create | O,S | high | 是 |
| platform:role:update | O,S | high | 是 |
| platform:role:delete | O,S | high | 是 |
| platform:role:assign | O,S | high | 是 |
| platform:role:revoke | O,S | high | 是 |
| platform:role:grant_permission | O,S | high | 是 |
| platform:permission:list | O,S,A | normal | 是 |
| platform:menu:list | O,S,P,A | normal | 是 |
| platform:audit:list | O,A | normal | 是 |
| platform:owner:manage | O | high | 否 |

`platform:owner:manage` 不可放入自定义角色。所有内置角色的授权和撤销均要求 owner:manage；security_admin 只可管理普通自定义角色。后续阶段增加 platform:tenant:*、platform:product:* 等明确权限，当前不注册未实现功能。operations_admin 当前仅有菜单权限，待对应模块迁移后才具备运营能力。

## 3.6 授权算法与防提权

有效权限查询连接 members → member_roles → roles → role_permissions → permissions，过滤成员 active、角色 enabled 且 deleted_at IS NULL、权限 enabled；账号与会话有效性由 auth 验证。禁止缓存授权结果跨请求使用；前端权限缓存仅用于展示。数据库内部提供 `platform.require_permission(p_access_token_hash BYTEA, p_permission_code TEXT)`，返回可信 actor member/user/session 标识；具体函数返回类型实施时按第二阶段契约定义。普通 API 函数不允许传入任意 actor。

所有角色变更、授权、成员状态变更、权限种子变更通过单行 `platform.rbac_guard(id SMALLINT PRIMARY KEY CHECK(id=1))` 的 SELECT FOR UPDATE 串行化。先验证会话，再锁 guard，再重新检查会话与权限，随后检查目标、更新和审计。首版低频管理写入采用这一简单方案；读取不锁 guard，已开始的事务不追溯撤销。统一锁顺序为 guard → 目标成员 → 角色 → 关联；涉及 auth 账号安全变更的跨模块路径必须遵循统一锁协议，不得持有 auth 用户锁再等待 guard。使用 READ COMMITTED，并在锁取得后执行独立 SQL 查询重新校验。

防提权规则：

- 普通授权者只能授予自身当前有效且可委派的权限；角色分配时检查目标角色全部有效权限，修改角色权限时检查变更后的全部权限。禁止普通管理员编辑或分配自己不具备全部权限的角色，撤销高权限角色也受同等限制。
- 禁止普通管理员修改自己的角色关系，禁止通过修改自己持有的角色、启用已停用角色、恢复成员等间接扩大自身权限；涉及受保护内置角色的目标成员状态变更要求 owner:manage。
- owner 授权须近期完整认证（5分钟），由另一名 active owner 批准；首版不建设通用审批引擎，使用受控双人运维流程执行 owner 角色变更，不开放普通 HTTP owner 授权接口。审批证据记录在审计中，数据库只能验证执行权限及状态，双人审批由独立运维流程保证。
- 首次初始化通过独立受控迁移/运维流程绑定至少两名已验证且完成 WebAuthn 的 owner；无默认密码。初始化完成前不开放平台业务服务。
- 所有可减少有效 owner 的路径（撤销角色、停用/移除成员、全局账号关闭或停用、内置权限变更）必须在同一 guard 锁协议下检查至少保留一名有效 owner。auth 安全事件引起的强制会话撤销不得被该规则阻止；若凭证丢失导致无法登录，走第二阶段双人恢复流程。后续跨模块实施必须为 auth 状态变更增加受控回调，避免绕过约束。
- 角色修改可能影响多个成员；权限变更即时生效，不依赖重新登录。高风险操作必须检查近期 MFA，禁止使用租户受众会话。

## 3.7 菜单与前端权限

### platform.menus

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| parent_id | BIGINT? | 自引用 FK |
| code | TEXT | UNIQUE，不可变 |
| name | TEXT | 1–100字符 |
| kind | TEXT | group / page |
| route_name | TEXT? | page 必须，group 为空 |
| route_path | TEXT? | page 必须，内部相对应用路径 |
| component_key | TEXT? | page 必须，前端静态白名单键 |
| icon | TEXT? | Element Plus 图标白名单 |
| permission_id | BIGINT? | FK permissions.id；page 必须 |
| sort_order | INTEGER | 默认0 |
| is_visible | BOOLEAN | 默认 true |
| is_enabled | BOOLEAN | 默认 true |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

索引(parent_id,sort_order,id)，page 的 route_name、route_path 分别部分唯一。菜单由 Migration 管理，禁止运行时任意组件路径、外链和脚本。父节点必须为 group，禁止自引用及循环，迁移测试检查最大深度 5。页面权限决定是否返回；隐藏/停用祖先的后代不返回；空分组裁剪。隐藏菜单不等于撤销接口权限。前端通过 component_key 映射预注册 Vue 组件，不动态执行数据库字符串。

登录后 GET /api/platform/me 返回成员信息、有效权限编码、菜单树；GET /api/platform/menus 可重新获取。Vue 使用 Options API 的 computed/methods 或自定义指令控制按钮和路由显示；HTTP 403 时刷新权限并提示。任何前端权限判断都不能代替数据库检查。

## 3.8 审计与接口契约

### platform.rbac_events

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| actor_user_id | BIGINT? | 历史身份，初始化允许 NULL |
| actor_member_id | BIGINT? | 历史身份 |
| session_id | BIGINT? | 历史会话标识 |
| request_id | UUID | 请求关联标识 |
| action | TEXT | 稳定动作编码 |
| target_type | TEXT | member / role / permission / invitation / menu |
| target_id | BIGINT? | 历史对象 ID |
| outcome | TEXT | success / denied / failed |
| before_data | JSONB? | 最小变更快照 |
| after_data | JSONB? | 最小变更快照 |
| reason_code | TEXT? | 稳定错误或原因编码 |
| created_at | TS | 默认 now() |

历史 ID 不设 FK，避免删除或清理阻断审计。索引(created_at)、(actor_member_id,created_at)、(target_type,target_id,created_at)、(request_id)。执行角色仅 INSERT，查询通过专用授权函数；不得记录密码、令牌摘要、邀请秘密或完整敏感请求。成功事件与业务变更同事务；预期拒绝使用正常结果返回并提交拒绝事件，非预期异常由 Node 安全日志及独立受控审计入口记录，不能假设回滚事务内日志会保留。默认保留180天，合规要求优先，后续审计阶段统一管理。

### API 清单

以下均为 `/api/platform` 前缀；函数均位于 api_platform。除 me 外，每个函数执行对应权限检查；高风险权限要求近期完整认证。me 也必须验证 active 成员和 platform MFA。

| HTTP | 函数 | 权限（platform: 前缀省略） |
|---|---|---|
| GET /me | get_me | 有效平台成员 |
| GET /members | list_members | member:list |
| GET /members/:id | get_member | member:get |
| POST /invitations | invite_member | member:invite |
| POST /invitations/:id/revoke | revoke_invitation | member:invite |
| POST /members/:id/suspend | suspend_member | member:suspend |
| POST /members/:id/resume | resume_member | member:resume |
| DELETE /members/:id | remove_member | member:remove |
| GET /roles | list_roles | role:list |
| GET /roles/:id | get_role | role:get |
| POST /roles | create_role | role:create |
| PATCH /roles/:id | update_role | role:update |
| DELETE /roles/:id | delete_role | role:delete |
| POST /members/:id/roles/:roleId | assign_role | role:assign |
| DELETE /members/:id/roles/:roleId | revoke_role | role:revoke |
| PUT /roles/:id/permissions | replace_role_permissions | role:grant_permission |
| GET /permissions | list_permissions | permission:list |
| GET /menus | list_menus | menu:list |
| GET /audit/rbac | list_rbac_events | audit:list |

函数参数统一 p_access_token_hash、p_request_id、业务参数；编辑实体传 p_version，角色权限替换也递增 role.version。列表默认20、最大100条，按稳定 id 或时间+id 游标分页；筛选及排序白名单，禁止拼接用户 SQL。授权关联接口幂等；重复创建由唯一约束及业务错误处理。API 错误使用稳定 code，Node 映射 401（无效会话）、403（权限/MFA不足）、404（不可见或不存在）、409（版本/唯一性/状态冲突）、400（输入非法）；不返回数据库内部异常细节。

```json
{"code":"OK","data":{"id":"1001","version":2},"request_id":"550e8400-e29b-41d4-a716-446655440000"}
```

Node 仅通过 platformPool 参数化调用，例如 `SELECT api_platform.get_member($1::bytea,$2::uuid,$3::bigint)`；不直接查表。此处为接口契约示例，尚未创建函数。

## 3.9 PostgreSQL 权限与迁移

业务表归 db_owner；api_platform 函数归 platform_executor，SECURITY DEFINER 固定 search_path = pg_catalog, pg_temp，所有业务对象全限定名。platform_api 仅有 api_platform USAGE 和逐函数 EXECUTE，无业务表权限、无 executor 成员资格、无 DDL/BYPASSRLS。撤销 PUBLIC 默认执行权限，并对实际创建对象的角色配置 ALTER DEFAULT PRIVILEGES。platform_executor 只获必要表/列及 identity 序列权限，permissions、menus 仅 SELECT，审计仅 INSERT；审计查询通过受控专用函数（可授予必要 SELECT，但不授予 UPDATE/DELETE）。auth_executor 仅获接受邀请等明确内部函数 EXECUTE；platform_executor 仅获 auth 会话验证、最小身份投影、平台会话撤销等内部函数 EXECUTE，不读取认证凭证表。tenant_api/tenant_executor 不获平台 RBAC 表或函数权限。平台全局表不需要 tenant RLS；后续平台跨租户操作必须有明确授权和 RLS 策略。

迁移按实际全局版本号连续编号，以下为逻辑顺序，不预占 Flyway 版本：

1. 创建 members、roles、permissions、rbac_guard。
2. 创建 member_roles、role_permissions、menus、invitations、rbac_events 及索引、触发器。
3. 创建跨模块必要内部函数和权限，落实 auth 状态变更的 owner 保护协议。
4. 初始化 guard、内置角色、权限和菜单；生产 owner 开户单独受控执行。
5. Repeatable 部署平台内部函数与 API 函数，显式设置 owner、REVOKE、GRANT。
6. 执行 pgTAP 与 Node 集成测试，验证空库安装与旧版本升级。

Versioned 迁移不得依赖尚未执行的 Repeatable；必要函数先在 Versioned 创建。生产不执行开发 seed。内置权限变更由迁移受控执行并审查，涉及 owner 有效性时遵循 guard 规则。

## 3.10 验收标准

| 类别 | 必测项 |
|---|---|
| 身份 | 无效/过期/撤销 token、tenant audience、无 MFA、停用账号或成员均拒绝 |
| RBAC | 多角色并集、无权限默认拒绝、停用角色/权限立即失效 |
| 提权 | 超范围授予、自我授权、修改自身角色、普通管理员操作 owner 均拒绝 |
| 并发 | 同时撤销最后 owner、角色替换与分配、邀请重复消费、版本冲突 |
| 邀请 | 过期、重放、错误账号、未完成 MFA、撤销、重复邀请 |
| 菜单 | 无权限页面、隐藏祖先、循环、未知 component_key |
| 数据库权限 | 使用真实 platform_api、tenant_api、auth_api 验证直查、跨模块调用及 SET ROLE 被拒绝 |
| 审计 | 成功原子记录、失败事件保留、敏感字段不泄露、普通角色不可篡改 |
| 迁移 | 全新安装、升级、内置数据幂等性、函数签名兼容性 |
| 接口 | BIGINT 字符串、分页稳定性、错误映射、参数化查询 |

## 3.11 最终决策与后续边界

本阶段设计定稿：独立平台 RBAC、多角色并集、显式权限、固定内置角色、受控自定义角色、菜单与权限分离、实时数据库授权、低频授权写入串行化、平台 MFA、受控邀请、owner 双人运维及最小权限连接池。暂不引入通用审批引擎、角色继承、数据范围 DSL、跨租户默认访问、动态菜单编辑。第三阶段设计不等于实现完成：完整 DDL、PL/pgSQL、跨模块锁协议及测试脚本尚未生成和执行。第二阶段 auth 接口需要按本文补充最小身份投影、邀请 onboarding、平台会话撤销和 owner 状态保护集成；这是新增的跨阶段实现依赖，不改变第二阶段认证选型。

下一阶段：租户与组织架构，设计 tenant.tenants、tenant.members、部门、岗位、成员关系及租户生命周期；租户 RBAC 在第六阶段独立完成。
