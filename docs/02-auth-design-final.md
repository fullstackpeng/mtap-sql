# 阶段二：统一认证与账号体系设计规范

> 版本：1.0｜状态：设计定稿（按授权自主选型）；尚未实施或运行测试。

## 2.1 架构与边界

采用 PostgreSQL + PL/pgSQL、Node.js + Fastify + pg、Vue 3；无 ORM。全局账号不绑定租户，平台成员及租户成员由后续模块管理。认证与授权分离；登录成功不代表拥有任何平台或租户权限。

- `auth`：认证表与内部逻辑；`api_auth`：认证接口；`audit`：安全事件。
- 沿用九角色方案，认证连接 `auth_api`，函数所有者 `auth_executor`，业务表所有者 `db_owner`。
- Node.js 负责 HTTP、Argon2id、随机数、HMAC、邮件短信及 WebAuthn 协议验证；数据库负责状态、会话、原子消费、事务、权限与审计。
- 首版采用用户名/邮箱登录及密码认证，支持已验证邮箱找回密码；手机号标识预留但不开放短信登录。平台成员强制 WebAuthn MFA；租户成员可选 MFA。无公开自助注册，采用受控邀请/开户流程。第三方登录不在首版范围。
- 采用不透明随机令牌，不使用 JWT；每次业务请求在数据库验证会话，实现即时撤销（已开始的事务不追溯撤销）。

```mermaid
erDiagram
    USERS ||--o{ IDENTITIES : owns
    USERS ||--o| PASSWORD_CREDENTIALS : owns
    USERS ||--o{ WEBAUTHN_CREDENTIALS : registers
    USERS ||--o{ SESSIONS : opens
    SESSIONS ||--o{ REFRESH_TOKENS : rotates
    USERS o|--o{ VERIFICATION_CHALLENGES : verifies
    USERS o|--o{ SECURITY_EVENTS : records
    USERS ||--o{ TENANT_MEMBERS : joins
    USERS ||--o| PLATFORM_MEMBERS : belongs
```

成员表属于后续阶段，不在本阶段建立外键。所有认证表均为全局表，不添加 tenant_id；租户上下文由业务接口验证。

## 2.2 全局账号表 auth.users

下文 `ID` 表示 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY；`FK` 表示 BIGINT 外键；`TS` 表示 TIMESTAMPTZ；`?` 表示允许 NULL，其他字段默认 NOT NULL。时间默认 UTC；创建时间默认 now()；可变实体 updated_at 由公共触发器维护。所有外键默认 RESTRICT，所有约束显式命名。

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 全局账号 ID |
| display_name | TEXT | trim 后 1–100 字符 |
| avatar_url | TEXT? | HTTPS 或受控资源地址 |
| status | TEXT | pending / active / disabled / closed，默认 pending |
| security_version | BIGINT | 默认 1，正数；安全变更递增 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |
| closed_at | TS? | 仅 closed 时非空 |

状态流转：pending → active → disabled → active；pending/active/disabled 均可进入 closed，closed 不可恢复。停用、关闭、密码重置、MFA 变更必须递增 security_version 并撤销会话。账号关闭后保留最小审计关联，按合规要求清理个人信息；不得级联删除业务记录。

## 2.3 身份标识与凭证

### auth.identities

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 主键 |
| user_id | FK | users.id |
| kind | TEXT | username / email / phone |
| value | TEXT | 展示值 |
| normalized_value | TEXT | 规范化值 |
| verified_at | TS? | 邮箱/手机号验证时间 |
| created_at | TS | 创建时间 |
| updated_at | TS | 更新时间 |

全局 UNIQUE(kind, normalized_value)，UNIQUE(user_id, kind)，每种标识每人最多一个；user_id 由后一唯一索引覆盖。用户名限制 ASCII 字母数字及 `._-`，3–64 字符，统一小写；邮箱 trim 后 ASCII 小写（产品明确采用不区分大小写的邮箱策略，不做 Gmail 点号或加号折叠），最长 254 字符；手机号 E.164。用户名不要求邮箱式验证；邮箱登录必须已验证。标识更换须验证新标识、近期重新认证、事务内替换并撤销会话。关闭账号的标识默认保留，合规清理时可移除，不自动复用。

### auth.password_credentials

| 字段 | 类型 | 规则 |
|---|---|---|
| user_id | FK / PK | users.id，一人一条 |
| password_hash | TEXT | Argon2id PHC 格式 |
| changed_at | TS | 修改时间 |

Argon2id 初始参数 memory=65536 KiB、time=3、parallelism=1、随机盐至少16字节、输出32字节；部署时压测并限制并发，参数升级在成功登录后重新哈希。密码 15–128 Unicode 字符，不截断、不强制字符组合、不定期强制轮换，拒绝常见及泄露密码。Node.js 不记录密码或哈希。未知账号使用固定 dummy hash 验证以减小枚举差异。哈希读取函数仅授予 auth_api，不对 HTTP 客户端暴露；Node.js 是可信密码验证边界，数据库不能独立证明 Node.js 已正确验证密码。

### auth.webauthn_credentials

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 主键 |
| user_id | FK | users.id |
| credential_id | BYTEA | 全局 UNIQUE |
| public_key | BYTEA | COSE 公钥 |
| sign_count | BIGINT | 非负 |
| label | TEXT | 设备名称 |
| created_at | TS | 创建时间 |
| last_used_at | TS? | 最后使用 |
| revoked_at | TS? | 撤销时间 |

索引(user_id)；WebAuthn 使用成熟服务端库，固定 RP ID、允许的 HTTPS origin，要求 user verification，校验挑战、签名及凭证归属。计数异常作为风险事件，不对始终返回零的同步 passkey 机械拒绝。平台账号开户时注册至少两个凭证或通过受控人工恢复；禁止邮箱验证码直接绕过平台 MFA。平台权限模块必须检查 MFA 强度及会话受众。

## 2.4 会话与 Token

### auth.sessions

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 会话 ID |
| user_id | FK | users.id |
| audience | TEXT | platform / tenant |
| security_version | BIGINT | 创建时账号版本 |
| access_token_hash | BYTEA | UNIQUE，32 字节 |
| access_expires_at | TS | Access Token 过期 |
| authenticated_at | TS | 最近完整认证时间 |
| mfa_verified_at | TS? | MFA 完成时间 |
| created_at | TS | 创建时间 |
| last_seen_at | TS | 最后刷新时间 |
| idle_expires_at | TS | 空闲过期 |
| expires_at | TS | 绝对过期 |
| revoked_at | TS? | 撤销时间 |
| revoke_reason | TEXT? | 撤销原因 |
| ip_address | INET? | 创建时 IP |
| user_agent | TEXT? | 长度上限 512 |

索引(user_id, revoked_at)、(expires_at)。过期时间不得超过绝对过期时间；撤销原因与撤销时间同时为空或非空。

### auth.refresh_tokens

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 主键 |
| session_id | FK | sessions.id |
| token_hash | BYTEA | UNIQUE，32 字节 |
| created_at | TS | 创建时间 |
| expires_at | TS | 不超过会话绝对期限 |
| consumed_at | TS? | 轮换消费时间 |

部分唯一索引(session_id) WHERE consumed_at IS NULL；索引(session_id, created_at)。已消费令牌保留到会话绝对过期后 7 天，用于重用检测。

| 参数 | 平台 | 租户 |
|---|---|---|
| Access Token | 10 分钟 | 15 分钟 |
| 空闲期限 | 30 分钟 | 7 天 |
| 绝对期限 | 12 小时 | 30 天 |
| 同受众并发会话 | 5 | 10 |

Token 使用 CSPRNG 32 字节，base64url 编码；数据库仅存 SHA-256 摘要。Access Token 仅存浏览器内存，通过 Authorization: Bearer 传递；Refresh Token 放 Secure、HttpOnly、SameSite=Strict Cookie，平台与租户使用独立 cookie 名和受控路径。前后端采用同源部署；刷新、注销等 Cookie 接口验证 Origin 并使用 CSRF 防护。禁止 localStorage 存储令牌，禁止 URL 传递令牌。

刷新事务：锁定用户及会话（统一用户→会话→令牌锁顺序），验证状态/版本/受众/期限，消费旧令牌、生成新摘要记录并替换 Access Token 摘要，提交后才返回新令牌。旧 Access Token 立即失效。已消费 Refresh Token 再次出现则撤销整个会话并提交安全事件。客户端跨标签页协调 single-flight 刷新；网络响应丢失或并发重放可能导致重新登录，这是严格轮换的明确取舍。不设置重放宽限窗口。会话上限通过锁定用户后撤销最旧会话实现。

每次业务 API 在同一事务中通过内部验证函数检查 Access Token 摘要、账号状态、版本、会话期限、受众及 MFA 要求，再检查成员身份和业务 RBAC。不得信任请求提供的 user_id 或 tenant_id；不得以可由 API 角色自行设置的 GUC 作为身份凭据。数据库业务函数直接接收令牌摘要并验证；摘要本身视为敏感凭据，不写日志。跨模块只授权内部会话验证函数，不授权读取认证表。业务事务不保证追溯阻断已开始的操作。

## 2.5 验证挑战

### auth.verification_challenges

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 主键 |
| public_id | UUID | UNIQUE，随机 v4 |
| user_id | FK? | users.id，开户前可为空 |
| purpose | TEXT | invite / verify_email / reset_password / bind_email / webauthn_register / webauthn_login |
| audience | TEXT | platform / tenant |
| target | TEXT? | 规范化邮箱等目标 |
| secret_digest | BYTEA | 32 字节 |
| key_id | TEXT? | HMAC 密钥版本 |
| context | JSONB | 默认空对象，保存非秘密协议上下文 |
| security_version | BIGINT? | 已有用户的版本快照 |
| attempts | INTEGER | 默认 0，非负 |
| max_attempts | INTEGER | 默认 5，正数 |
| created_at | TS | 创建时间 |
| expires_at | TS | 大于创建时间 |
| consumed_at | TS? | 成功消费时间 |
| revoked_at | TS? | 取消时间 |

索引(user_id, purpose, created_at)、(expires_at)、(purpose, target, created_at)。邮箱验证码采用 8 位随机数字，10 分钟有效，HMAC-SHA256(server key, public_id + purpose + audience + target + code 的无歧义编码)，密钥由 Node.js 密钥管理系统保管；邀请/重置链接使用 32 字节随机秘密，SHA-256 摘要，邀请24小时、重置15分钟。WebAuthn 挑战随机32字节、5分钟，绑定 RP、origin、用户和用途。验证结果不能跨用途、受众或用户使用。

消费与目标业务动作同事务；锁行后检查期限、尝试次数、版本及状态。错误尝试递增并提交，不因抛异常回滚。新挑战按目标与用途串行撤销旧挑战；邮箱发送在事务提交后执行，失败允许受限重发。邮件服务不得记录秘密。密码重置成功后撤销全部会话，不自动登录；MFA 不被重置。

## 2.6 安全控制与审计

### auth.rate_limits

| 字段 | 类型 | 规则 |
|---|---|---|
| scope | TEXT | login_ip / login_identity / challenge_ip / challenge_target / reset_target |
| key_hash | BYTEA | 32 字节，服务端 HMAC 规范化键 |
| window_start | TS | 固定窗口起点 |
| count | INTEGER | 非负 |
| expires_at | TS | 清理时间 |

联合主键(scope,key_hash,window_start)，索引(expires_at)。原子 UPSERT 计数，在密码哈希或发送邮件前独立提交限流。初始阈值：登录 IP 60次/5分钟、标识10次/5分钟；验证发送 IP 30次/小时、目标5次/小时且间隔60秒；重置目标5次/小时。固定窗口边界可能出现突发，网关另设全局并发限制。按账号限流可能被滥用阻断登录，因此仅短期限制，不永久锁号；可信代理配置后才读取转发 IP。部署压测后通过受控配置调整阈值。

### audit.security_events

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | 主键 |
| user_id | BIGINT? | 历史主体 ID，不级联删除 |
| session_id | BIGINT? | 历史会话 ID |
| event_type | TEXT | 受控事件编码 |
| outcome | TEXT | success / failure / denied |
| audience | TEXT? | platform / tenant |
| request_id | UUID | 请求关联 |
| ip_address | INET? | 来源 |
| details | JSONB | 白名单非秘密字段 |
| created_at | TS | 事件时间 |

索引(user_id,created_at)、(event_type,created_at)、(created_at)。事件包含登录、失败、限流、刷新重用、撤销、密码修改、MFA 变更、账号状态变化。认证角色仅允许追加；查询由审计模块授权。失败事件与失败计数使用正常返回的事务结果提交后再映射 HTTP 错误。禁止记录密码、哈希、验证码、令牌及完整敏感请求体。默认安全事件保留180天，挑战及限流记录过期后7天内清理，失效会话及令牌绝对过期后7天清理；法律或客户保留要求优先。清理任务由受控运维角色执行，不开放给普通 API。

统一登录/找回响应避免账号枚举；HTTPS、参数化 SQL、请求体限制、CSP、密钥轮换、备份加密。高风险操作要求最近5分钟完整认证；平台强制 MFA。人工恢复须独立身份核验、双人审批及审计，不能通过通用管理员接口直接跳过 MFA。

## 2.7 API 与数据库函数契约

所有 ID 在 JSON 中为字符串。统一响应 `{code, data, request_id}`，错误不暴露 SQL、凭证或内部堆栈。HTTP 401 认证失败，403 已认证但无权，409 业务冲突，429 限流；找回密码请求统一202。登录失败统一 INVALID_CREDENTIALS；内部安全原因仅写审计。

| HTTP | 数据库函数 | 事务职责 |
|---|---|---|
| POST /api/auth/login | api_auth.begin_login / finish_login | 限流、获取哈希快照、校验状态与版本、建立会话或 MFA 挑战 |
| POST /api/auth/mfa/verify | api_auth.finish_mfa | 消费挑战、校验凭证版本、创建会话 |
| POST /api/auth/refresh | api_auth.refresh_session | 原子轮换、重用撤销 |
| POST /api/auth/logout | api_auth.revoke_session | 撤销当前会话，幂等 |
| GET /api/auth/me | api_auth.get_current_user | 验证会话并返回最小账号资料 |
| GET /api/auth/sessions | api_auth.list_sessions | 仅当前用户的会话 |
| DELETE /api/auth/sessions/:id | api_auth.revoke_owned_session | 校验会话归属 |
| POST /api/auth/password/change | api_auth.change_password | 近期认证、版本比较、更新哈希及撤销 |
| POST /api/auth/password/reset/request | api_auth.request_verification | 限流、创建挑战 |
| POST /api/auth/password/reset/confirm | api_auth.reset_password | 消费挑战、更新哈希及撤销 |
| POST /api/auth/invite/accept | api_auth.accept_invitation | 消费邀请、设置凭证、激活账号 |
| POST /api/auth/email/change | api_auth.bind_email | 验证新邮箱、原子替换 |
| POST /api/auth/mfa/register/options | api_auth.begin_mfa_registration | 近期认证、创建挑战 |
| POST /api/auth/mfa/register/verify | api_auth.finish_mfa_registration | 验证结果、保存公钥、撤销旧会话 |
| DELETE /api/auth/mfa/:id | api_auth.revoke_mfa_credential | 近期认证、归属与平台最低凭证数量检查 |

函数签名规范：p_ 参数；返回 TABLE 或 JSONB；安全失败用结构化结果而非异常以保留计数。begin_login 返回仅供 Node.js 使用的哈希、账号 ID、security_version；finish_login 接收该快照及 Node.js 验证结果、新令牌摘要、受众，锁定账号重新检查版本和凭证快照。Node.js 是可信认证执行方，auth_api 泄露可能导致伪造认证结果，必须隔离凭证、限制网络并审计；不能宣称数据库角色隔离消除此风险。平台受众登录必须验证平台成员资格，租户受众访问时验证目标租户成员资格；后续模块接入前禁止开放相应生产接口。

## 2.8 迁移、权限及验收

### 迁移组织

以下是实施清单，文件序号按实际 Flyway 历史连续分配；不是已生成的可执行 SQL。

| 顺序 | 内容 |
|---|---|
| 1 | users、identities、password_credentials |
| 2 | webauthn_credentials、sessions、refresh_tokens |
| 3 | verification_challenges、rate_limits、security_events |
| 4 | 索引、触发器、默认权限与授权 |
| 5 | Repeatable 认证内部函数及 API 函数 |
| 6 | pgTAP、Node.js 集成与并发测试 |

DDL 实施以本文件字段字典为准，所有表使用显式 PK/FK/CHECK/UNIQUE，FK 引用列按查询需要建索引；BYTEA 摘要长度 CHECK=32；JSONB 对象类型 CHECK；时间及状态一致性 CHECK。跨表版本、状态和期限检查由锁定后的事务函数执行。版本迁移不可修改；函数签名破坏性变更使用版本迁移。当前未确定实际数据库版本与已有迁移编号，故不虚构可直接执行的完整迁移。

### 权限基线

- db_owner 持有表；auth_executor 持有认证函数及必要表权限，不拥有表、不具备 BYPASSRLS、不登录。
- auth_api 仅拥有 api_auth USAGE 和逐函数 EXECUTE；禁止直接访问 auth/audit 表、DDL、SET ROLE executor。
- platform_executor、tenant_executor 仅获得内部会话验证函数的 EXECUTE 及必要 schema USAGE；不读取密码、令牌或验证挑战表。
- SECURITY DEFINER 固定 `SET search_path = pg_catalog, pg_temp`，完整限定对象名；撤销 PUBLIC EXECUTE，并针对实际创建函数的角色配置 ALTER DEFAULT PRIVILEGES；创建与授权同事务完成。
- 认证全局表依靠角色与函数隔离，不套用 tenant_id RLS；租户业务表后续使用 RLS 与联合外键。
- 迁移角色通过受控角色成员关系切换对象所有者；运行时不得获得该成员关系。

### 验收测试矩阵

| 类别 | 必测场景 |
|---|---|
| 标识 | 大小写重复、非法格式、未验证邮箱、并发绑定 |
| 密码 | 正确/错误/未知账号、参数升级、并发密码修改 |
| 会话 | 过期、停用、关闭、版本变化、受众不匹配、会话上限 |
| 刷新 | 并发刷新仅一次成功、旧令牌重用撤销、响应丢失重新登录 |
| 挑战 | 过期、错误次数、跨用途、跨用户、并发消费、失败计数持久化 |
| MFA | 错误 origin/RP、重放、凭证撤销、平台无 MFA 拒绝 |
| 权限 | 三个真实 API 登录角色直接查表失败、跨端调用失败、伪造 user_id 无效 |
| 审计 | 失败事务记录保留、日志不含秘密、清理权限隔离 |
| 迁移 | 空库安装、历史版本升级、重复迁移、函数权限回归 |
| HTTP | Cookie 属性、CSRF、枚举防护、限流、令牌不落 localStorage |

验收要求：所有测试通过、真实运行时角色越权测试通过、并发轮换及挑战消费验证通过、备份恢复演练通过后方可生产上线。

## 定稿结论

本阶段选型、表结构、生命周期、安全策略与接口契约均已确定，无需再逐项确认。默认采用严格刷新轮换、平台强制 WebAuthn、受控开户及同源部署；这些是自主选定的工程基线。实际 DDL、完整 PL/pgSQL 实现、Flyway 脚本及测试代码尚未生成或验证；本文件是实施依据，不是已部署成果。平台/租户成员资格、邀请业务归属、RBAC 与完整审计查询将在对应阶段实现，不改变全局认证边界。
