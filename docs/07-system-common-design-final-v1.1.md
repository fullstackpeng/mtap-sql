# 阶段七：系统公共能力设计规范

版本：V1.1 | 状态：设计定稿 | 日期：2026-12-10

## 7.1 范围与架构

依赖同目录阶段一至六定稿。沿用 11 Schema、9 Role、三个连接池、BIGINT IDENTITY、UTC、TEXT + CHECK、Flyway、pgTAP、独立平台/租户 RBAC、不透明令牌和数据库实时授权。新增业务表均位于 system Schema；API 入口仍位于 api_platform、api_tenant，认证模块仅获得必要内部通知函数权限。对象存储采用私有 S3 兼容存储；Node.js 负责网络 I/O、签名、文件扫描及消息投递，数据库负责业务状态、授权、配额、幂等与事务。

本阶段不实现通用工作流、任意脚本执行、动态 SQL 配置、短信营销、公开文件 CDN 或独立消息中间件。异步任务采用 PostgreSQL transactional outbox，交付语义为至少一次，不承诺外部服务恰好一次。

## 7.2 核心表与公共约定

```mermaid
erDiagram
    PARAMETER_DEFINITIONS ||--o| PLATFORM_PARAMETERS : default_override
    PARAMETER_DEFINITIONS ||--o{ TENANT_PARAMETERS : tenant_override
    DICTIONARIES ||--o{ DICTIONARY_ITEMS : defines
    DICTIONARIES ||--o{ TENANT_DICTIONARY_ITEMS : extends
    TENANTS ||--o{ TENANT_PARAMETERS : owns
    TENANTS ||--o{ TENANT_DICTIONARY_ITEMS : owns
    TENANTS ||--o{ TENANT_FILES : owns
    TENANT_FILES ||--o{ TENANT_FILE_REFERENCES : attached
    PLATFORM_FILES ||--o{ PLATFORM_FILE_REFERENCES : attached
    ANNOUNCEMENTS ||--o{ ANNOUNCEMENT_TARGETS : targets
    ANNOUNCEMENTS ||--o{ ANNOUNCEMENT_RECEIPTS : read
    TENANT_ANNOUNCEMENTS ||--o{ TENANT_ANNOUNCEMENT_RECEIPTS : read
    TENANTS ||--o{ TENANT_ANNOUNCEMENTS : owns
    TENANTS ||--o{ TENANT_NOTIFICATIONS : receives
    PLATFORM_MEMBERS ||--o{ PLATFORM_NOTIFICATIONS : receives
    OUTBOX_EVENTS ||--o{ OUTBOX_ATTEMPTS : attempts
```

共 19 张表。全局表与租户表分离，避免 nullable tenant_id 导致混合 RLS 策略。除明确标记 ? 外均 NOT NULL；ID 表示 BIGINT GENERATED ALWAYS AS IDENTITY；TS 表示 TIMESTAMPTZ；J 表示 JSONB；创建时间默认 now()；可变实体 updated_at 使用 common.tf_set_updated_at。所有租户表 tenant_id BIGINT FK tenant.tenants(id)，实体提供 UNIQUE(tenant_id,id) 供联合 FK 使用。默认 RESTRICT；纯依赖关联允许 CASCADE，但不得绕过文件引用计数、配额和审计流程。所有约束显式命名，ID、精确数值对外用字符串。以下字段字典为实施契约，不是已运行 DDL。

## 7.3 系统参数

### system.parameter_definitions

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| code | TEXT | 全局唯一，模块.名称 |
| name / description | TEXT / TEXT? | 名称与说明 |
| value_type | TEXT | boolean/integer/decimal/string/object/array |
| default_value | J | 类型匹配 |
| validation_rules | J | 默认空对象，固定规则白名单 |
| is_tenant_overridable | BOOLEAN | 默认 false |
| is_enabled | BOOLEAN | 默认 true |
| created_at / updated_at | TS | 公共字段 |

定义由 Migration 管理，不允许用户创建任意配置类型。规则仅允许 min/max、min_length/max_length、allowed_values、max_items；禁止执行配置中的表达式或 SQL。integer/decimal 通过规范十进制字符串表示，避免 JS 精度丢失；对象/数组最大 64 KiB、深度 10。秘密、连接密码、签名密钥不存入参数表，使用部署环境的 secret 管理。

### system.platform_parameters / system.tenant_parameters

共同字段：parameter_id BIGINT FK definitions.id、value J、version INTEGER DEFAULT 1 CHECK >0、created_at/updated_at TS、updated_by BIGINT? FK auth.users.id。平台表 PK(parameter_id)，租户表额外 tenant_id，PK(tenant_id,parameter_id)。仅允许租户覆盖已启用且可覆盖定义；更新校验类型、范围、版本，删除覆盖行表示恢复继承，不以 JSON null 表示继承。

解析顺序：租户覆盖（允许时）→ 平台覆盖 → 定义默认值。停用定义拒绝解析。权限/安全关键配置不允许租户覆盖；用户可读参数通过明确白名单投影，不开放全部配置。参数解析与授权在同一事务完成，不跨请求缓存安全参数。参数变更与定义变更需校验已有覆盖值，不能静默产生非法配置。

初始参数：system.locale 默认 zh-CN（可覆盖）、system.page_size 默认 20（范围 1–100，可覆盖）、system.notification_page_size 默认 20（范围 1–100，可覆盖）。租户时区继续以 tenant.tenants 为唯一来源，不重复存储。认证安全参数沿用阶段二，不在此重复定义。

## 7.4 数据字典

### system.dictionaries

字段：id ID PK、code TEXT UNIQUE、name TEXT、description TEXT?、is_tenant_extensible BOOLEAN DEFAULT false、is_enabled BOOLEAN DEFAULT true、created_at/updated_at TS。字典目录由迁移维护，稳定编码不得重用。

### system.dictionary_items

字段：id ID PK、dictionary_id BIGINT FK、code TEXT、label TEXT、description TEXT?、sort_order INTEGER DEFAULT 0、is_enabled BOOLEAN DEFAULT true、metadata J DEFAULT '{}'、version INTEGER DEFAULT 1、created_at/updated_at TS、updated_by BIGINT?。UNIQUE(dictionary_id,code)，索引(dictionary_id,is_enabled,sort_order,id)。全局项编码不得以 custom_ 开头。

### system.tenant_dictionary_items

字段同 dictionary_items，增加 tenant_id BIGINT FK；UNIQUE(tenant_id,dictionary_id,code)，索引(tenant_id,dictionary_id,is_enabled,sort_order,id)。租户项编码必须以 custom_ 开头，仅允许扩展 is_tenant_extensible=true 的字典。租户不能覆盖、删除全局项。停用而非删除已被引用的字典项；历史记录仍可显示旧标签，新增选择仅返回有效项。业务状态、权限编码、币种等强约束字段不得依赖可编辑字典。核心业务关系应使用明确 FK 或受控稳定编码，不使用 JSONB 代替关系。

字典读取按 sort_order,id 稳定排序，平台与租户项合并后使用 code 作最终排序键；仅返回启用目录及有效项。初始化字典由 Migration 管理，租户扩展默认空。

## 7.5 文件管理

### system.platform_files / system.tenant_files

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| public_id | UUID | UNIQUE，随机生成 |
| tenant_id | BIGINT | 仅租户表 |
| object_key | TEXT | UNIQUE，服务端生成不可复用 |
| original_name | TEXT | 1–255 字符，仅展示 |
| declared_mime / detected_mime | TEXT / TEXT? | 客户端声明与扫描结果 |
| expected_bytes / size_bytes | BIGINT / BIGINT? | 正数，实际大小验证 |
| sha256 | BYTEA? | 长度 32，可信扫描计算 |
| object_version | TEXT? | 对象存储版本标识 |
| status | TEXT | pending/scanning/ready/rejected/deleting/deleted |
| upload_expires_at | TS | 上传授权截止 |
| created_by | BIGINT | auth.users FK |
| created_at / updated_at | TS | 公共字段 |
| deleted_at | TS? | 删除完成时间 |
| version | INTEGER | 默认 1，乐观锁 |

索引(status,upload_expires_at,id)、租户表(tenant_id,status,created_at DESC,id DESC)。ready 必须具有 size_bytes、sha256、detected_mime、object_version；deleted 必须有 deleted_at。平台和租户对象使用不同前缀及存储访问策略，禁止跨租户物理去重。object_key 不使用用户提供路径；禁止覆盖已发布对象，开启版本控制，下载绑定已验证版本。

### system.platform_file_references / system.tenant_file_references

字段：id ID PK、file_id BIGINT FK、resource_type TEXT、resource_id BIGINT、purpose TEXT、created_at TS、created_by BIGINT?；租户表增加 tenant_id 并使用联合 FK(tenant_id,file_id)。唯一约束(资源归属键,resource_type,resource_id,purpose,file_id)，索引(file_id) 或(tenant_id,file_id)。resource_type 为代码白名单；多态 resource_id 不具备真实 FK，必须由对应业务模块受控函数验证目标存在、归属和权限，并在目标删除事务内解除引用。禁止通用客户端传任意资源类型绑定文件。文件删除前锁定文件行并确认无引用，绑定操作也锁定同一行。

### 上传、下载与清理流程

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> scanning
    pending --> deleting
    scanning --> ready
    scanning --> rejected
    rejected --> deleting
    ready --> deleting
    deleting --> deleted
```

1. init_upload：验证会话、权益、RBAC、大小和类型白名单，租户按 expected_bytes 原子预占阶段五存储配额，创建 pending 文件。Node 返回有效期 10 分钟的限定对象键、大小及上传条件的签名上传授权；默认单文件 50 MiB，禁止直接上传可执行文件、HTML、SVG，业务模块可进一步收紧。
2. complete_upload：Node 检查对象实际存在、版本和大小，数据库锁定文件并校验状态/截止时间，创建扫描 outbox 事件。超限或不匹配拒绝，进入清理。客户端提交的 MIME、哈希不能作为可信依据。
3. 扫描 worker 读取固定版本，检查真实 MIME、恶意软件及压缩炸弹；默认拒绝加密压缩包，扫描不可用则保持隔离。通过后原子转 ready，调整预占为实际用量；失败转 rejected 并安排删除。未 ready 不可绑定或下载。
4. 下载：业务函数校验资源级数据权限和文件归属；仅上传者可读取自己未绑定的 ready 文件，绑定后按可访问的资源授权。Node 签发 60 秒 GET URL，固定版本、attachment、安全文件名；URL 不写日志。签名 URL 在到期前无法保证立即撤销，高敏感资源使用 Node 代理下载并实时授权。
5. 删除：事务内标记 deleting、写 outbox，外部删除成功后再标记 deleted、释放存储配额；删除失败重试，不提前释放。清理过期 pending、孤儿对象及拒绝文件；预占到最终确认清理才释放，定期核对对象存储与数据库。上传授权过期且在途上传结束后再做最终清理，生命周期规则兜底清除迟到对象和非当前版本。

对象存储与数据库不存在跨系统原子事务，使用状态机、幂等和对账补偿。文件内容不进 PostgreSQL，凭证、签名 URL 不进 outbox。文件引用与删除并发必须遵守同一锁顺序；租户配额锁顺序沿用阶段五，先取得既定配额锁再锁文件。

## 7.6 公告与站内通知

### system.announcements

平台发布公告。字段：id ID PK、title TEXT(1–200)、body TEXT(最多 64 KiB，纯文本)、audience TEXT(platform/all_tenants/selected_tenants)、status TEXT(draft/published/withdrawn)、publish_at TS?、expires_at TS?、published_by BIGINT?、created_by BIGINT、created_at/updated_at TS、version INTEGER DEFAULT 1。时间约束 expires_at > publish_at（两者非空时）；published 必须有 publish_at。发布后正文不可修改，纠错通过撤回并重新发布。索引(status,publish_at DESC,id DESC)。

### system.announcement_targets

字段：announcement_id BIGINT FK、tenant_id BIGINT FK、created_at TS；PK(announcement_id,tenant_id)，索引(tenant_id,announcement_id)。仅 selected_tenants 使用，发布前至少一个目标；发布后目标不可变。该表是平台治理目标目录，租户无直接表权限，通过受控投影检查可信 tenant_id；明确目标行 RLS 策略，禁止租户修改。

### system.announcement_receipts

平台公告阅读记录分为平台与租户上下文，采用字段 id ID PK、announcement_id BIGINT FK、user_id BIGINT FK、context_type TEXT(platform/tenant)、tenant_id BIGINT? FK、read_at TS DEFAULT now()。CHECK 平台上下文 tenant_id IS NULL，租户上下文 tenant_id IS NOT NULL。部分唯一索引(announcement_id,user_id) WHERE context_type='platform'；(tenant_id,announcement_id,user_id) WHERE context_type='tenant'。这是唯一明确例外的混合上下文表：ENABLE/FORCE RLS，平台和租户策略按 context_type 分离，租户只能读写当前租户本人记录，平台只能访问平台记录；禁止宽泛 OR 策略。若需跨租户阅读统计，使用平台专用聚合接口，不开放个人记录。读取标记使用 INSERT ON CONFLICT DO NOTHING。

### system.tenant_announcements

字段与 announcements 一致，去掉 audience，增加 tenant_id；仅当前租户有效成员可见。租户发布权限与平台发布权限分离。索引(tenant_id,status,publish_at DESC,id DESC)。

### system.tenant_announcement_receipts

字段：tenant_id、announcement_id、member_id BIGINT、read_at TS；PK(tenant_id,announcement_id,member_id)，联合 FK 指向 tenant_announcements 与 tenant.members；仅本人可标记，重复标记幂等。

公告可见性：status=published 且 publish_at<=当前时间，expires_at 为空或大于当前时间，并满足 audience 与成员资格。定时发布通过时间条件实时生效，不依赖定时任务；all_tenants 包含后续加入的有效租户。撤回立即从普通列表隐藏，保留历史。公告按读取时计算受众，不批量生成所有用户通知；已读记录按需写入。正文纯文本渲染，禁止 v-html，链接如需展示由前端安全解析。

### system.platform_notifications / system.tenant_notifications

共同字段：id ID PK、recipient_member_id BIGINT、event_key TEXT、category TEXT、title TEXT、body TEXT、action_type TEXT?、action_data J DEFAULT '{}'、created_at TS、read_at TS?、archived_at TS?、expires_at TS?。平台表 FK platform.members；租户表增加 tenant_id 并联合 FK tenant.members。唯一约束(归属键,recipient_member_id,event_key)，用于业务事件幂等；索引(归属键,recipient_member_id,created_at DESC,id DESC)，未读部分索引同前 WHERE read_at IS NULL AND archived_at IS NULL。expires_at > created_at；action_data 为对象，最多 8 KiB，action_type 仅允许前端路由白名单，不允许任意外链或脚本。通知不得包含密码、令牌、验证码、完整敏感业务数据。

业务事务内创建站内通知，外部邮件/短信另写 outbox；通知仅收件人可读取、标记已读或归档。管理员不能因管理权限查看其他成员私人通知。批量已读采用明确截止 ID/时间与本人范围，避免误标新消息。未读计数实时计算，不维护易漂移的冗余计数。默认通知保留 180 天；公告正文及阅读记录在撤回/过期后保留 365 天，永久公告不自动清理；第八阶段统一审计保留策略，不将通知当审计日志。

## 7.7 异步投递与 Outbox

### system.outbox_events

| 字段 | 类型 | 规则 |
|---|---|---|
| id | ID | PK |
| event_id | UUID | UNIQUE，外部幂等键 |
| event_type | TEXT | 固定处理器白名单 |
| dedupe_key | TEXT | UNIQUE(event_type,dedupe_key) |
| payload | J | 最小非秘密数据，最多 32 KiB |
| status | TEXT | pending/processing/succeeded/dead |
| available_at | TS | 默认 now() |
| attempt_count / max_attempts | INTEGER | 默认 0 / 8，非负及正数 |
| lease_token | UUID? | 每次领取重新生成 |
| lease_until | TS? | 领取租约截止 |
| last_error_code | TEXT? | 脱敏错误编码 |
| created_at / updated_at | TS | 公共字段 |
| finished_at | TS? | 终态时间 |

全局内部队列表，不向租户或平台普通 API 暴露行；payload 中租户标识仅为路由信息，不是权限凭据。事件创建由已授权业务函数完成，处理器按事件类型调用窄范围完成函数并验证 event_id、lease_token、资源归属及状态。索引(available_at,id) WHERE status='pending'；(lease_until,id) WHERE status='processing'；(finished_at,id) WHERE status IN ('succeeded','dead')。processing 必须有租约，其他状态清空租约；终态必须有 finished_at。

### system.outbox_attempts

字段：id ID PK、event_id UUID FK outbox_events.event_id、attempt_no INTEGER、lease_token UUID、started_at TS、finished_at TS?、outcome TEXT(running/succeeded/retry/dead/expired)、error_code TEXT?。UNIQUE(event_id,attempt_no)，索引(started_at,id)。记录每次领取及结果，不存储原始供应商响应、敏感消息或堆栈。仅 worker 内部函数更新，非业务用户可访问。

### Worker 运行规范

沿用九角色基线：独立 Node worker 进程使用 platform_api 凭证，专用 api_platform.worker_* 函数必须额外验证独立的高熵 worker 服务凭据（部署 secret，数据库仅保存摘要于受控配置之外的内部凭据对象；可使用阶段二受控凭据存储扩展，禁止复用用户会话）。为避免增加第十八张业务表，实施时优先使用数据库管理员配置的受保护 worker 凭据验证函数，凭据摘要不得通过普通参数 API 读取。普通平台 HTTP 路由不映射 worker 函数。该方案不提供独立数据库登录身份隔离，platform_api 泄露加 worker secret 泄露可危及队列；生产可进一步拆分 worker 角色，但不属于本版基线。worker 函数所有者 platform_executor，授予最小队列权限，租户业务表仅经受控目标函数访问，不使用 BYPASSRLS。

领取事务使用 FOR UPDATE SKIP LOCKED，默认批次 20、租约 120 秒，领取后提交事务，再进行网络 I/O。处理超时需续租；完成/失败必须匹配当前 lease_token 且租约未过期，过期任务由回收函数转 pending 或 dead。每次领取增加 attempt_count；达到上限进入 dead。退避 30 秒起指数增长，上限 1 小时并加随机抖动。供应商永久错误直接 dead。成功后保留 30 天，dead 默认保留 90 天并告警；人工重放需要独立权限、原因、审计，保持原 event_id 及外部幂等键，且重新验证当前业务状态。

```sql
-- 内部领取逻辑示意：实际函数还需验证 worker 凭据并写 attempts
WITH picked AS (
    SELECT id FROM system.outbox_events
    WHERE status = 'pending' AND available_at <= now()
      AND attempt_count < max_attempts
    ORDER BY available_at, id
    LIMIT 20 FOR UPDATE SKIP LOCKED
)
UPDATE system.outbox_events AS e
SET status = 'processing', attempt_count = attempt_count + 1,
    lease_token = gen_random_uuid(),
    lease_until = clock_timestamp() + interval '120 seconds'
FROM picked AS p WHERE e.id = p.id
RETURNING e.event_id, e.event_type, e.payload, e.lease_token;
```

外部投递可能在成功后、数据库确认前崩溃，必须向支持幂等的供应商传 event_id；不支持时允许重复投递并监控。认证邮件/验证码不在队列存明文秘密：使用阶段二认证专用受控发送路径；需要重试时重新签发挑战并使旧挑战失效，不能从哈希反推原码。普通通知邮件只携带非秘密事件标识，发送前重新验证收件人及业务状态。队列 payload 不允许任意 URL、命令、SQL 或动态处理器名称。

## 7.8 权限、RLS 与跨模块集成

所有租户业务入口沿用阶段六：清空预设 GUC、验证 token hash/audience、账号与会话、解析租户成员、设置事务局部可信上下文、检查权益、RBAC、记录范围，再执行业务。GUC 不作为身份凭据。租户表 ENABLE/FORCE RLS；USING 与 WITH CHECK 限制 tenant_id，收件人表增加本人限制。平台治理需要独立平台权限与明确目标策略，不能使用通用跨租户查询。全局字典/参数仅通过白名单投影；平台公告投影由受控内部函数检查受众，不能直接授予租户 executor 任意目标目录访问。所有 API 角色仅逐函数 EXECUTE；executor 不拥有表、不具 BYPASSRLS；SECURITY DEFINER 固定 search_path=pg_catalog,pg_temp，业务对象全限定名，撤销 PUBLIC EXECUTE。

权限目录新增（迁移注册）：

| 平台权限 | 租户权限 | 说明 |
|---|---|---|
| platform:parameter:list/update | tenant:parameter:list/update | 仅可覆盖项 |
| platform:dictionary:list/update | tenant:dictionary:list/update | 仅可扩展项 |
| platform:file:upload/delete | tenant:file:upload/delete | 记录级资源权限仍必须检查 |
| platform:announcement:create/publish/withdraw | tenant:announcement:create/publish/withdraw | 独立公告管理 |
| platform:outbox:list/replay | 无 | 仅脱敏队列运维 |

表中斜杠为多个独立权限编码的简写，不是实际权限值。公告读取、本人通知及本人已读操作属于明确列举的基础能力，不授予管理权限；仍验证有效会话及成员，暂停/过期租户仅按阶段六例外清单开放，不新增普通业务例外。租户管理权限映射 core 产品对应 feature，迁移注册 system_parameters、system_dictionaries、system_files、system_announcements 功能及 storage_bytes 配额，并按阶段五规则发布套餐新版本，不修改已发布版本。存量租户权益变更须显式迁移订阅或授权，禁止默认绕过权益。

## 7.9 API 与函数契约

以下路径以 /api/platform 或 /api/tenant 为前缀，对应 api_platform / api_tenant Schema。函数输入统一包含 access_token_hash；租户函数包含目标 tenant_id 并验证，禁止客户端指定 actor。返回 ID/BIGINT/精确数值为字符串，时间 UTC ISO 8601；分页使用稳定游标，默认 20、最大 100。

| HTTP | 函数名 | 规则 |
|---|---|---|
| GET /parameters | list_parameters | 有效配置投影 |
| PUT /parameters/:code | update_parameter | 版本校验、审计 |
| DELETE /parameters/:code | reset_parameter | 恢复继承 |
| GET /dictionaries/:code/items | list_dictionary_items | 有效项 |
| POST /dictionaries/:code/items | create_dictionary_item | 范围与编码校验 |
| PATCH /dictionaries/:code/items/:id | update_dictionary_item | 乐观锁 |
| POST /files/uploads | init_upload | 预占配额 |
| POST /files/:id/complete | complete_upload | 可信存储元数据、扫描事件 |
| GET /files/:id | get_file | 元数据与资源权限 |
| POST /files/:id/download | authorize_download | Node 签发短期 URL |
| DELETE /files/:id | delete_file | 无引用、异步清理 |
| GET /announcements | list_announcements | 实时受众过滤 |
| POST /announcements | create_announcement | 草稿 |
| PATCH /announcements/:id | update_announcement | 仅草稿 |
| POST /announcements/:id/publish | publish_announcement | 状态检查 |
| POST /announcements/:id/withdraw | withdraw_announcement | 不可恢复发布 |
| POST /announcements/:id/read | mark_announcement_read | 本人幂等 |
| GET /notifications | list_notifications | 本人 |
| GET /notifications/unread-count | count_unread_notifications | 本人 |
| POST /notifications/:id/read | mark_notification_read | 本人 |
| POST /notifications/read-all | mark_notifications_read | 截止游标 |
| POST /notifications/:id/archive | archive_notification | 本人 |

平台额外 GET /outbox、POST /outbox/:id/replay；租户无对应接口。worker 领取、续租、完成、失败、回收仅为内部调用，不暴露 HTTP。内部 helper：system.resolve_parameter、system.enqueue_event、system.create_notification、system.bind_file、system.unbind_file、system.finalize_scan、system.finalize_delete；按调用链授权，不直接授予 API 登录角色。文件 complete 接口中对象元数据由 Node 服务端获取，不信任请求体。业务错误沿用既有错误映射：未认证 401、权限不足 403、不可见资源 404、版本/状态冲突 409、参数错误 422、配额不足按阶段五契约。所有 SQL 参数化。

## 7.10 迁移、审计与验收

迁移顺序：参数定义及覆盖 → 字典 → 文件及引用 → 公告与阅读记录 → 通知 → outbox 与尝试记录 → RLS/权限 → 系统目录种子与套餐版本集成 → 函数与测试。依赖函数先通过 Versioned 建立，Repeatable 维护最新实现；编号按实际 Flyway 历史分配。所有对象 owner、默认权限及 RLS 显式配置。成功配置变更、字典变更、公告发布撤回、文件管理及人工重放在同一业务事务写受控审计事件；失败日志通过独立事务记录。阶段八统一审计接口、分区、归档与保留，不把 outbox 尝试日志当安全审计。

| 验收项 | 预期结果 |
|---|---|
| 参数 | 覆盖优先级正确，非法类型/越权覆盖拒绝，版本冲突可检测 |
| 字典 | 租户不能修改全局项或他租户项，停用项历史可显示 |
| 文件 | 跨租户引用拒绝，未扫描文件不可下载，实际大小超限拒绝 |
| 文件并发 | 绑定与删除互斥，重复完成/清理不重复扣减或释放配额 |
| 对象存储故障 | 上传孤儿、扫描超时、删除失败可重试及对账 |
| 公告 | 定时生效、过期隐藏、目标租户过滤、撤回即时生效 |
| 通知 | 本人可读，其他成员不可读，重复事件不重复创建 |
| 队列 | 多 worker 不重复领取同一有效租约，过期回收，旧 token 完成拒绝 |
| 外部故障 | 成功后崩溃可重试，幂等键稳定，死信可审计重放 |
| 权限 | API 无直接表权限，伪造 GUC 无效，跨租户查询拒绝 |
| 安全 | 签名 URL/验证码/凭据不进日志，文件名及正文不触发 XSS |
| 迁移 | 全新安装与阶段六升级均通过，权限目录和套餐版本一致 |

pgTAP 验证字段、约束、函数和真实运行时角色；Node 集成测试使用测试对象存储、模拟供应商和多连接并发，注入网络超时、进程崩溃与重复回调。上线监控 pending/dead 数量、最老事件等待时间、文件孤儿、扫描失败率及配额对账差异。默认队列最老可领取事件超过 5 分钟告警，dead 新增即告警。

## 7.11 定稿说明

本版自主确定全局与租户配置分表、受控字典扩展、私有对象存储、文件扫描、公告受众、本人站内通知及 PostgreSQL outbox。公告阅读记录采用显式混合上下文例外，worker 沿用九角色方案并增加独立服务凭据验证要求。实际 worker 凭据存储/验证函数需在实施时与阶段二凭据机制衔接，不能使用普通系统参数保存秘密。文档为设计依据，未生成完整 DDL、PL/pgSQL、Node worker 或执行迁移及测试。第八阶段继续统一日志与审计体系。
