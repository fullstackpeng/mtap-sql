# 数据库层说明

本项目唯一数据库为 `mtap-sql`。本目录中的 SQL 保持 Flyway 兼容命名：

- `bootstrap/roles.sql`：部署流程单独执行，创建基础角色，不进入 Flyway 版本历史。
- `migrations/V00N__*.sql`：Versioned，表、约束、索引、RLS、触发器绑定、权限结构与系统内置种子；发布后不可修改。
- `repeatable/R__NNN_*.sql`：Repeatable，业务函数与 API 函数；函数创建与 `REVOKE / GRANT` 在同一文件中。
- `scripts/migrate.mjs`：本地开发执行器，按相同语义执行 bootstrap → Versioned → Repeatable，并把校验和写入 `mtap_meta.dev_migrations`。生产使用 Flyway CLI。
- `scripts/seed-dev.mjs`：本地开发种子，密码从 `DEV_PASSWORD` 读取，不提交任何口令。
- `tests/*.sql`：真实运行时角色的 SQL 验证脚本。

## 首轮函数签名（实施契约）

所有函数返回 JSONB；BIGINT 以 TEXT 输出；参数中的 token 为 32 字节 SHA-256 摘要。

### api_auth

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `begin_login` | `p_username TEXT, p_audience TEXT, p_request_id UUID` | `{ok, user_id?, password_hash?, security_version?, audience?, error?}` |
| `finish_login` | `p_user_id BIGINT, p_expected_version BIGINT, p_password_ok BOOLEAN, p_audience TEXT, p_access_token_hash BYTEA, p_refresh_token_hash BYTEA, p_request_id UUID, p_ip_address INET DEFAULT NULL, p_user_agent TEXT DEFAULT NULL` | `{ok, session_id?, access_expires_at?, refresh_expires_at?, error?}` |
| `get_current_user` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, user?:{id,display_name,status,audience}, error?}` |
| `refresh_session` | `p_refresh_token_hash BYTEA, p_new_access_hash BYTEA, p_new_refresh_hash BYTEA, p_request_id UUID, p_ip_address INET DEFAULT NULL, p_user_agent TEXT DEFAULT NULL` | `{ok, access_expires_at?, refresh_expires_at?, error?}` |
| `logout` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok}` |

### api_platform

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `get_me` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, member?:{id,user_id,status}, permissions?:TEXT[], error?}` |
| `list_tenants` | `p_access_token_hash BYTEA, p_request_id UUID, p_limit INTEGER DEFAULT 20, p_cursor BIGINT DEFAULT NULL, p_status TEXT DEFAULT NULL, p_keyword TEXT DEFAULT NULL, p_offset INTEGER DEFAULT 0` | `{ok, items?:[{id,code,name,status,owner_member_id,created_at}], total?:TEXT, limit?:INTEGER, offset?:INTEGER, next_cursor?:TEXT, error?}` |

### api_tenant

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `list_my_tenants` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, tenants:[{id,code,name,status}]}` |
| `get_my_membership` | `p_access_token_hash BYTEA, p_tenant_id BIGINT, p_request_id UUID` | `{ok, tenant_id?, member_id?, user_id?, department_count?, error?}` |

### 内部函数（不授予 API 登录角色）

| 函数 | 所有者 | 用途 |
| --- | --- | --- |
| `auth.verify_access_token(BYTEA, TEXT, UUID)` | `auth_executor` | 校验会话、audience、版本与有效期 |
| `tenant.list_verified_tenants(BYTEA)` | `db_owner` | 成员自举，列出已验证租户 |
| `tenant.resolve_membership(BYTEA, BIGINT)` | `db_owner` | 成员自举，解析目标租户成员身份 |
| `common.current_tenant_id()` | `db_owner` | 解析事务局部 `app.tenant_id`，非法值返回 NULL |
| `common.tf_set_updated_at()` | `db_owner` | 统一 updated_at 触发器 |

### 契约决策

- `common.current_tenant_id()` 只做行过滤，不作为身份凭证；调用方不能通过预设 GUC 提权。
- 租户自举函数由 `db_owner` 拥有，配合 V005 中 `db_owner` 的显式 SELECT 策略解决 FORCE RLS 下的解析问题；不授予任何 API 登录角色。
- 函数创建与函数级授权写在同一个 Repeatable 文件；V006 只负责 Schema USAGE、表级 GRANT 与非函数对象权限。
- 后续新增函数签名必须同步更新本文件；不兼容变更通过新的 Versioned 迁移处理。
