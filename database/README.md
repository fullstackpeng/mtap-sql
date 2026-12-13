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
| `begin_login` | `p_username TEXT, p_audience TEXT, p_request_id UUID` | `{ok, user_id?, password_hash?, security_version?, audience?, mfa_enabled?, credential_ids?, error?}` |
| `finish_login` | `p_user_id BIGINT, p_expected_version BIGINT, p_password_ok BOOLEAN, p_audience TEXT, p_access_token_hash BYTEA, p_refresh_token_hash BYTEA, p_request_id UUID, p_ip_address INET DEFAULT NULL, p_user_agent TEXT DEFAULT NULL` | `{ok, session_id?, access_expires_at?, refresh_expires_at?, error?}` |
| `get_current_user` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, user?:{id,display_name,status,audience}, error?}` |
| `refresh_session` | `p_refresh_token_hash BYTEA, p_new_access_hash BYTEA, p_new_refresh_hash BYTEA, p_request_id UUID, p_ip_address INET DEFAULT NULL, p_user_agent TEXT DEFAULT NULL` | `{ok, access_expires_at?, refresh_expires_at?, error?}` |
| `logout` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok}` |

### api_auth（WebAuthn MFA 与近期认证）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `begin_mfa_challenge` | `p_user_id BIGINT, p_security_version BIGINT, p_audience TEXT, p_purpose TEXT, p_ticket_hash BYTEA, p_challenge BYTEA, p_ttl_seconds INTEGER, p_request_id UUID` | `{ok, expires_at?, error?}` |
| `begin_mfa_registration` | `p_access_token_hash BYTEA, p_ticket_hash BYTEA, p_challenge BYTEA, p_request_id UUID` | `{ok, expires_at?, error?}` |
| `begin_reauth_mfa` | `p_access_token_hash BYTEA, p_ticket_hash BYTEA, p_challenge BYTEA, p_request_id UUID` | `{ok, expires_at?, error?}` |
| `get_mfa_challenge` | `p_ticket_hash BYTEA, p_purpose TEXT, p_request_id UUID` | `{ok, user_id?, audience?, security_version?, challenge?, attempts?, max_attempts?, expires_at?, error?}` |
| `get_mfa_credential` | `p_ticket_hash BYTEA, p_purpose TEXT, p_credential_id BYTEA, p_request_id UUID` | `{ok, credential_row_id?, public_key?, sign_count?, user_id?, error?}` |
| `fail_mfa_challenge` | `p_ticket_hash BYTEA, p_request_id UUID` | `{ok, attempts?, locked?, error?}` |
| `finish_mfa_login` | `p_ticket_hash BYTEA, p_challenge BYTEA, p_credential_id BYTEA, p_new_sign_count BIGINT, p_access_token_hash BYTEA, p_refresh_token_hash BYTEA, p_request_id UUID, p_ip_address INET DEFAULT NULL, p_user_agent TEXT DEFAULT NULL` | `{ok, session_id?, access_expires_at?, refresh_expires_at?, error?}` |
| `finish_mfa_registration` | `p_access_token_hash BYTEA, p_ticket_hash BYTEA, p_challenge BYTEA, p_credential_id BYTEA, p_public_key BYTEA, p_sign_count BIGINT, p_transports TEXT[], p_label TEXT, p_request_id UUID` | `{ok, mfa_credential_id?, mfa_enabled?, credential_count?, security_version?, error?}` |
| `list_mfa_credentials` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, credentials?:[{id,credential_id,label,created_at,last_used_at}], mfa_verified?, error?}` |
| `revoke_mfa_credential` | `p_access_token_hash BYTEA, p_request_id UUID, p_credential_row_id BIGINT` | `{ok, revoked?, remaining?, security_version?, error?}` |
| `get_reauth_secret` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, user_id?, security_version?, password_hash?, mfa_enabled?, credential_ids?, audience?, error?}` |
| `finish_reauth_password` | `p_access_token_hash BYTEA, p_password_ok BOOLEAN, p_request_id UUID` | `{ok, mfa_required?, authenticated_at?, error?}` |
| `finish_reauth_mfa` | `p_access_token_hash BYTEA, p_ticket_hash BYTEA, p_challenge BYTEA, p_credential_id BYTEA, p_new_sign_count BIGINT, p_request_id UUID` | `{ok, mfa_required?, authenticated_at?, error?}` |

`auth.verify_access_token` 额外返回 `mfa_verified` 与 `authenticated_at`；已注册 WebAuthn 凭证的账号，若会话未完成 MFA，返回 `MFA_REQUIRED`。高风险操作要求 `authenticated_at` 在最近 5 分钟内。

### api_auth（租户邀请接受）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `accept_tenant_invitation` | `p_access_token_hash BYTEA, p_request_id UUID, p_token_hash BYTEA` | `{ok, tenant_id?, tenant_code?, tenant_name?, member_id?, user_id?, status?, joined_at?, error?}` |
| `complete_account_onboarding` | `p_token_hash BYTEA, p_password_hash TEXT, p_display_name TEXT, p_request_id UUID` | `{ok, tenant_id?, tenant_code?, tenant_name?, member_id?, user_id?, username?, display_name?, error?}` |

### billing（邀请配额内部函数）

| 函数 | 参数 | 用途 |
| --- | --- | --- |
| `consume_invitation_member_quota` | `p_tenant_id BIGINT, p_operation_key UUID, p_request_hash BYTEA` | 接受普通邀请时消费 core `members` 配额 |

### api_platform

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `create_tenant` | `p_access_token_hash BYTEA, p_request_id UUID, p_code TEXT, p_name TEXT, p_owner_user_id BIGINT, p_invite_token_hash BYTEA, p_core_plan_version_id BIGINT, p_description TEXT DEFAULT NULL, p_timezone TEXT DEFAULT 'UTC', p_locale TEXT DEFAULT 'zh-CN'` | `{ok, tenant?, core_subscription?, error?}` |
| `get_me` | `p_access_token_hash BYTEA, p_request_id UUID` | `{ok, member?:{id,user_id,status}, permissions?:TEXT[], error?}` |
| `list_tenants` | `p_access_token_hash BYTEA, p_request_id UUID, p_limit INTEGER DEFAULT 20, p_cursor BIGINT DEFAULT NULL, p_status TEXT DEFAULT NULL, p_keyword TEXT DEFAULT NULL, p_offset INTEGER DEFAULT 0` | `{ok, items?:[{id,code,name,status,owner_member_id,created_at}], total?:TEXT, limit?:INTEGER, offset?:INTEGER, next_cursor?:TEXT, error?}` |

### api_platform（产品与套餐）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `list_products` | `p_access_token_hash BYTEA, p_request_id UUID, p_limit INTEGER DEFAULT 20, p_offset INTEGER DEFAULT 0, p_status TEXT DEFAULT NULL, p_keyword TEXT DEFAULT NULL` | `{ok, items, total, limit, offset, error?}` |
| `get_product` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT` | `{ok, product, features, quotas, error?}` |
| `create_product` | `p_access_token_hash BYTEA, p_request_id UUID, p_code TEXT, p_name TEXT, p_description TEXT DEFAULT NULL` | `{ok, product_id?, version?, error?}` |
| `update_product` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT, p_name TEXT, p_description TEXT, p_version INTEGER` | `{ok, product_id?, version?, error?}` |
| `activate_product` / `retire_product` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT, p_version INTEGER` | `{ok, product_id?, version?, error?}` |
| `create_feature` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT, p_code TEXT, p_name TEXT, p_description TEXT DEFAULT NULL` | `{ok, feature_id?, version?, error?}` |
| `update_feature` | `p_access_token_hash BYTEA, p_request_id UUID, p_feature_id BIGINT, p_name TEXT, p_description TEXT, p_version INTEGER` | `{ok, feature_id?, version?, error?}` |
| `retire_feature` | `p_access_token_hash BYTEA, p_request_id UUID, p_feature_id BIGINT, p_version INTEGER` | `{ok, feature_id?, version?, error?}` |
| `create_quota` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT, p_code TEXT, p_name TEXT, p_unit TEXT, p_meter_type TEXT, p_description TEXT DEFAULT NULL` | `{ok, quota_id?, version?, error?}` |
| `update_quota` | `p_access_token_hash BYTEA, p_request_id UUID, p_quota_id BIGINT, p_name TEXT, p_description TEXT, p_version INTEGER` | `{ok, quota_id?, version?, error?}` |
| `retire_quota` | `p_access_token_hash BYTEA, p_request_id UUID, p_quota_id BIGINT, p_version INTEGER` | `{ok, quota_id?, version?, error?}` |
| `list_plans` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT DEFAULT NULL, p_limit INTEGER DEFAULT 20, p_offset INTEGER DEFAULT 0, p_status TEXT DEFAULT NULL, p_keyword TEXT DEFAULT NULL` | `{ok, items, total, limit, offset, error?}` |
| `create_plan` | `p_access_token_hash BYTEA, p_request_id UUID, p_product_id BIGINT, p_code TEXT, p_name TEXT, p_description TEXT DEFAULT NULL` | `{ok, plan_id?, version?, error?}` |
| `update_plan` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_id BIGINT, p_name TEXT, p_description TEXT, p_version INTEGER` | `{ok, plan_id?, version?, error?}` |
| `activate_plan` / `retire_plan` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_id BIGINT, p_version INTEGER` | `{ok, plan_id?, version?, error?}` |
| `list_plan_versions` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_id BIGINT, p_limit INTEGER DEFAULT 20, p_offset INTEGER DEFAULT 0` | `{ok, items, total, limit, offset, error?}` |
| `create_plan_version` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_id BIGINT, p_currency TEXT, p_price_amount TEXT, p_duration_days INTEGER, p_trial_days INTEGER DEFAULT 0` | `{ok, plan_version_id?, version_no?, version?, error?}` |
| `get_plan_version` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_version_id BIGINT` | `{ok, version, plan, product, features, quotas, error?}` |
| `replace_plan_entitlements` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_version_id BIGINT, p_features JSONB, p_quotas JSONB, p_version INTEGER` | `{ok, plan_version_id?, version?, feature_count?, quota_count?, error?}` |
| `publish_plan_version` / `retire_plan_version` | `p_access_token_hash BYTEA, p_request_id UUID, p_plan_version_id BIGINT, p_version INTEGER, p_reason TEXT DEFAULT NULL` | `{ok, plan_version_id?, status?, version?, error?}` |

### api_platform（订阅）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `list_tenant_subscriptions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER DEFAULT 20, p_offset INTEGER DEFAULT 0, p_status TEXT DEFAULT NULL` | `{ok, items, total, limit, offset, error?}` |
| `get_subscription` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT` | `{ok, subscription, periods, events, error?}` |
| `create_subscription` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_product_id BIGINT, p_plan_version_id BIGINT, p_period_type TEXT, p_idempotency_key UUID, p_request_hash BYTEA, p_reason TEXT DEFAULT NULL` | `{ok, subscription_id?, period_id?, status?, effective_status?, starts_at?, ends_at?, error?}` |
| `renew_subscription` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_plan_version_id BIGINT, p_idempotency_key UUID, p_request_hash BYTEA, p_reason TEXT DEFAULT NULL` | `{ok, subscription_id?, period_id?, starts_at?, ends_at?, error?}` |
| `change_subscription_plan` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_plan_version_id BIGINT, p_immediate BOOLEAN, p_idempotency_key UUID, p_request_hash BYTEA, p_reason TEXT DEFAULT NULL` | `{ok, subscription_id?, period_id?, immediate?, starts_at?, ends_at?, error?}` |
| `change_subscription_status` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_action TEXT, p_idempotency_key UUID, p_request_hash BYTEA, p_reason TEXT DEFAULT NULL` | `{ok, subscription_id?, status?, effective_status?, error?}` |
| `cancel_subscription_period` | `p_access_token_hash BYTEA, p_request_id UUID, p_period_id BIGINT, p_idempotency_key UUID, p_request_hash BYTEA, p_reason TEXT DEFAULT NULL` | `{ok, subscription_id?, period_id?, status?, error?}` |
| `billing.effective_status` | `p_container_status TEXT, p_subscription_id BIGINT, p_at TIMESTAMPTZ` | `trialing / active / scheduled / expired / suspended / closed` |

### api_platform（权益与配额）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `get_subscription_entitlements` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT` | `{ok, subscription, plan_version, features, quotas, overrides, error?}` |
| `create_entitlement_override` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_kind TEXT, p_target_id BIGINT, p_is_enabled BOOLEAN, p_limit_value BIGINT, p_is_unlimited BOOLEAN, p_starts_at TIMESTAMPTZ, p_ends_at TIMESTAMPTZ, p_reason TEXT, p_idempotency_key UUID, p_request_hash BYTEA` | `{ok, subscription_id?, kind?, override_id?, error?}` |
| `revoke_entitlement_override` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_kind TEXT, p_override_id BIGINT, p_reason TEXT, p_idempotency_key UUID, p_request_hash BYTEA` | `{ok, subscription_id?, kind?, override_id?, error?}` |
| `reconcile_quota_usage` | `p_access_token_hash BYTEA, p_request_id UUID, p_subscription_id BIGINT, p_quota_id BIGINT, p_used_value BIGINT, p_reason TEXT, p_idempotency_key UUID, p_request_hash BYTEA` | `{ok, subscription_id?, quota_id?, used_value?, error?}` |

### billing（内部函数，仅授予执行角色）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `resolve_feature` | `p_tenant_id BIGINT, p_product_code TEXT, p_feature_code TEXT, p_at TIMESTAMPTZ` | `BOOLEAN` |
| `resolve_quota` | `p_tenant_id BIGINT, p_product_code TEXT, p_quota_code TEXT, p_at TIMESTAMPTZ` | `TABLE(is_unlimited BOOLEAN, limit_value BIGINT)` |
| `require_feature` | 同上 | `BOOLEAN` |
| `consume_quota` | `p_tenant_id BIGINT, p_product_code TEXT, p_quota_code TEXT, p_operation_key UUID, p_amount BIGINT, p_request_hash BYTEA` | `{ok, used_value, is_unlimited, limit_value, bucket_start, replayed?, error?}` |
| `release_quota` | 同上 | `{ok, used_value, is_unlimited, limit_value, bucket_start, replayed?, error?}` |

### api_tenant（订阅）

| 函数 | 参数 | 返回 |
| --- | --- | --- |
| `list_subscriptions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER DEFAULT 20, p_offset INTEGER DEFAULT 0` | `{ok, subscriptions, total?, limit?, offset?, error?}` |
| `get_entitlements` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` | `{ok, subscriptions, error?}` |
| `get_quota_usage` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` | `{ok, items, error?}` |
| `list_my_permissions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` | `{ok, permissions, error?}` |
| `list_my_menus` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` | `{ok, menu_tree, error?}` |
| `list_departments` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` | `{ok, items, error?}` |
| `create_department` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_parent_id BIGINT, p_code TEXT, p_name TEXT, p_sort_order INTEGER DEFAULT 0` | `{ok, department_id?, version?, error?}` |
| `update_department` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_department_id BIGINT, p_name TEXT, p_sort_order INTEGER, p_is_enabled BOOLEAN, p_version INTEGER` | `{ok, department_id?, version?, error?}` |
| `move_department` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_department_id BIGINT, p_parent_id BIGINT, p_version INTEGER` | `{ok, department_id?, version?, error?}` |
| `delete_department` / `restore_department` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_department_id BIGINT, p_version INTEGER` | `{ok, department_id?, version?, error?}` |

### tenant（RBAC 内部函数）

| 函数 | 用途 |
| --- | --- |
| `tenant.initialize_roles(BIGINT)` | 初始化租户内置角色与已实现权限 |
| `tenant.sync_owner_role(BIGINT)` | 按 `owner_member_id` 同步唯一 owner 角色 |
| `tenant.require_permission(BYTEA, BIGINT, TEXT)` | 验证租户成员与权限码，并设置事务局部租户上下文 |
| `tenant.write_rbac_event(...)` | 追加租户 RBAC 事件 |

### api_tenant（租户 RBAC 管理）

| 函数 | 参数 |
| --- | --- |
| `list_permissions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` |
| `list_roles` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER, p_offset INTEGER` |
| `create_role` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_code TEXT, p_name TEXT, p_description TEXT` |
| `update_role` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_role_id BIGINT, p_name TEXT, p_description TEXT, p_is_enabled BOOLEAN, p_version INTEGER` |
| `delete_role` / `restore_role` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_role_id BIGINT, p_version INTEGER` |
| `replace_role_permissions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_role_id BIGINT, p_permissions JSONB, p_version INTEGER` |
| `list_members` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER, p_offset INTEGER, p_status TEXT` |
| `list_member_roles` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT` |
| `replace_member_roles` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT, p_role_ids JSONB, p_version INTEGER` |
| `update_member_department` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT, p_department_id BIGINT, p_version INTEGER` |
| `change_member_status` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT, p_action TEXT, p_version INTEGER, p_reason TEXT DEFAULT NULL` |
| `list_positions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` |
| `create_position` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_code TEXT, p_name TEXT, p_description TEXT, p_sort_order INTEGER` |
| `update_position` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_position_id BIGINT, p_name TEXT, p_description TEXT, p_sort_order INTEGER, p_is_enabled BOOLEAN, p_version INTEGER` |
| `delete_position` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_position_id BIGINT, p_version INTEGER` |
| `list_member_positions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT` |
| `set_member_positions` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_member_id BIGINT, p_positions JSONB, p_version INTEGER` |
| `list_rbac_events` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER, p_offset INTEGER` |
| `create_invitation` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_target_username TEXT, p_department_id BIGINT, p_token_hash BYTEA, p_allow_onboarding BOOLEAN DEFAULT FALSE` |
| `list_invitations` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_limit INTEGER, p_offset INTEGER, p_status TEXT` |
| `revoke_invitation` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_invitation_id BIGINT` |
| `get_ownership` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` |
| `initiate_ownership_transfer` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_to_member_id BIGINT` |
| `accept_ownership_transfer` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` |
| `cancel_ownership_transfer` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT` |
| `list_audit_events` | `p_access_token_hash BYTEA, p_request_id UUID, p_tenant_id BIGINT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ, p_event_type TEXT, p_outcome TEXT, p_limit INTEGER, p_cursor_created TIMESTAMPTZ, p_cursor_source TEXT, p_cursor_id TEXT` |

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
| `tenant.actor_permission_scope(BIGINT, BIGINT, BIGINT)` | `tenant_executor` | 计算成员对指定权限的有效数据范围 |
| `tenant.can_grant_data_scope(JSONB, TEXT, BIGINT[])` | `tenant_executor` | 判断数据范围是否可转授 |
| `tenant.role_grantable_by_actor(BIGINT, BIGINT, BIGINT)` | `tenant_executor` | 判断角色权限是否是授权人可转授子集 |
| `tenant.role_assignable_to_member(BIGINT, BIGINT, BIGINT, BIGINT)` | `tenant_executor` | 判断角色能否分配给目标成员（含目标数据范围） |
| `tenant.record_organization_event(...)` | `tenant_executor` | 写入租户组织审计事件 |
| `tenant.session_recently_authenticated(BIGINT, INTEGER)` | `tenant_executor` | 判断会话是否在指定分钟内完成完整认证 |
| `tenant.consume_member_invitation(BIGINT, BIGINT, UUID)` | `tenant_executor` | 消费邀请、成员配额、默认角色与激活成员 |
| `auth.create_pending_account(TEXT, TEXT, BIGINT, UUID)` | `auth_executor` | 创建待激活全局账号 |
| `auth.register_account_onboarding(BIGINT, BIGINT, BYTEA, TIMESTAMPTZ, UUID)` | `auth_executor` | 登记邀请链接对应的开户记录 |

### 契约决策

- `common.current_tenant_id()` 只做行过滤，不作为身份凭证；调用方不能通过预设 GUC 提权。
- 租户自举函数由 `db_owner` 拥有，配合 V005 中 `db_owner` 的显式 SELECT 策略解决 FORCE RLS 下的解析问题；不授予任何 API 登录角色。
- 函数创建与函数级授权写在同一个 Repeatable 文件；V006 只负责 Schema USAGE、表级 GRANT 与非函数对象权限。
- 后续新增函数签名必须同步更新本文件；不兼容变更通过新的 Versioned 迁移处理。
