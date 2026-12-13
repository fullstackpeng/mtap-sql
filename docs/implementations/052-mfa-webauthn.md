# 052 P0 安全：WebAuthn MFA 与 5 分钟近期认证

- 日期：2026-12-13
- 实现批次：P0 第 2 步，WebAuthn 多因素认证与近期认证收紧
- 关联设计文档：[02 统一认证](../02-auth-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[051 P0 安全基线](051-p0-security-baseline.md)

## 实现范围

本批实现：

- WebAuthn 凭证注册、登录二次验证、重新认证。
- 平台端与租户端登录页 MFA 步骤。
- 两端设置页安全密钥管理（列表、添加、移除）。
- 高风险操作近期认证窗口从 15 分钟收紧到 5 分钟。
- 全局“重新认证”对话框，处理 `STALE_CREDENTIAL`。
- 已注册安全密钥的账号，未完成 MFA 的会话被业务 API 拒绝。
- 完整 WebAuthn 自动化测试：使用本地虚拟 ES256 认证器完成注册、登录和重新认证。

不包含：TOTP、短信/邮箱二次验证、平台账号人工恢复流程、MFA 凭证最低数量的开户强制、多实例共享限流。

## 设计依据与契约选择

- 文档 02：平台成员强制 WebAuthn MFA，租户成员可选；MFA 变更递增 `security_version` 并撤销会话；高风险操作要求最近 5 分钟完整认证。
- 已注册凭证后，`auth.verify_access_token` 对 `mfa_verified_at` 为空的会话返回 `MFA_REQUIRED`，覆盖所有业务 API。
- 注册/撤销凭证时递增账号安全版本；当前会话同步到新版本并标记 MFA 已完成，其他会话撤销。这样不会把正在操作的浏览器直接踢出。
- 平台账号移除凭证时要求剩余凭证不少于 2 个，返回 `MFA_MIN_CREDENTIALS`；因此平台账号需要注册第三个凭证后才能移除一个，符合“至少保留两个”的基线。
- 平台强制 MFA 的部署开关为 `AUTH_MFA_PLATFORM_REQUIRED`，默认关闭。原因：首次安全密钥必须在登录后注册，若默认强制会锁死未注册账号。生产应在首批密钥注册完成后显式开启。
- WebAuthn RP ID 默认取平台端 Origin 主机名，可通过 `WEBAUTHN_RP_ID` 覆盖；平台端和租户端必须同源或同 RP。
- 挑战绑定用户、受众、用途和安全版本，有效期 5 分钟，最多 5 次失败；成熟库生成 48 字节挑战，因此 V050 将长度约束从固定 32 字节放宽到 32–128 字节。

## 落地内容

### 数据库

- `database/migrations/V049__auth_webauthn_mfa.sql`
  - `auth.webauthn_credentials`
  - `auth.mfa_challenges`
  - 表与序列授权、PUBLIC 撤销。
- `database/migrations/V050__mfa_challenge_length.sql`
  - 允许 32–128 字节 WebAuthn 挑战。
- `database/repeatable/R__081_auth_mfa.sql`
  - `auth.verify_access_token` 增加 MFA 强制与认证时间返回。
  - `begin_login` 返回 MFA 状态与凭证 ID。
  - `begin_mfa_challenge`
  - `begin_mfa_registration`
  - `begin_reauth_mfa`
  - `get_mfa_challenge`
  - `get_mfa_credential`
  - `fail_mfa_challenge`
  - `finish_mfa_login`
  - `finish_mfa_registration`
  - `list_mfa_credentials`
  - `revoke_mfa_credential`
  - `get_reauth_secret`
  - `finish_reauth_password`
  - `finish_reauth_mfa`
- 近期认证窗口调整：
  - `R__041_platform_tenant_management.sql`
  - `R__047_platform_member_management.sql`
  - `R__060_product_functions.sql`
  - `R__061_plan_functions.sql`
  - `R__062_subscription_functions.sql`
  - `R__064_platform_entitlement_functions.sql`
- `database/README.md`：补充 MFA 函数签名与返回值。

### 后端

- `server/src/config/index.js`
  - `webauthn.rpID`、`rpName`、`platformRequired`。
- `server/src/modules/auth/webauthn.js`（新增）
  - SimpleWebAuthn 注册/认证选项与响应校验。
- `server/src/modules/auth/service.js`
  - 登录 MFA 分支、MFA 验证、注册、撤销、重新认证。
- `server/src/modules/auth/repository.js`
  - MFA 与重新认证函数调用。
- `server/src/modules/auth/routes.js`
  - `POST /api/auth/mfa/verify`
  - `GET /api/auth/mfa`
  - `POST /api/auth/mfa/register/options`
  - `POST /api/auth/mfa/register/verify`
  - `DELETE /api/auth/mfa/:id`
  - `POST /api/auth/reauth`
  - `POST /api/auth/reauth/verify`
- `server/src/modules/auth/schemas.js`
  - MFA 与重新认证请求体校验。
- `server/src/shared/errors.js`
  - `MFA_REQUIRED`、`MFA_ENROLLMENT_REQUIRED`、`INVALID_MFA`、`INVALID_CHALLENGE`、`CHALLENGE_EXPIRED`、`MFA_NOT_ENROLLED`、`MFA_MIN_CREDENTIALS`、`CREDENTIAL_NOT_FOUND`、`CREDENTIAL_CONFLICT`。
- `server/package.json`
  - `@simplewebauthn/server`。
- `server/tests/auth-mfa.test.js`（新增）
  - 本地虚拟 ES256 认证器，覆盖注册、错误凭证、登录强制、MFA 登录、重新认证、平台最低凭证数量。

### 前端

- `web-platform/src/api/auth.js`
- `web-tenant/src/api/auth.js`
  - MFA 与重新认证 API。
- `web-platform/src/stores/auth.js`
- `web-tenant/src/stores/auth.js`
  - 登录返回 MFA 挑战、`verifyMfa`。
- `web-platform/src/views/Login.vue`
- `web-tenant/src/views/Login.vue`
  - 登录后 WebAuthn 二次验证步骤。
- `web-platform/src/views/Settings.vue`
- `web-tenant/src/views/Settings.vue`
  - 安全密钥列表、添加、移除、重新认证入口。
- `web-platform/src/components/ReauthDialog.vue`
- `web-tenant/src/components/ReauthDialog.vue`
  - 5 分钟近期认证刷新对话框。
- `web-platform/src/layouts/AppLayout.vue`
- `web-tenant/src/layouts/AppLayout.vue`
  - 全局注册重新认证对话框与事件监听。
- `web-platform/src/utils/http.js`
- `web-tenant/src/utils/http.js`
  - 捕获 `STALE_CREDENTIAL` 并触发重新认证。
- `web-platform/package.json`
- `web-tenant/package.json`
  - `@simplewebauthn/browser`。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V050、R__010–R__081 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；85 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；13/13，无跳过 |
| MFA 注册 | 虚拟认证器 + `/api/auth/mfa/register/verify` | 成功保存凭证，`credential_count=1` |
| MFA 登录 | 密码登录返回 `mfa_required`，虚拟认证器验证 | 成功建立 `mfa_verified_at` 会话 |
| MFA 强制 | 已注册凭证后的纯密码会话访问 `/api/auth/me` | 返回 401 `MFA_REQUIRED` |
| 错误断言 | 非法 clientData/签名 | 返回 401 `INVALID_MFA`，失败次数递增 |
| 重新认证 | 密码 + WebAuthn | `authenticated_at` 刷新成功 |
| 平台凭证保护 | 仅有 1–2 个凭证时移除 | 返回 409 `MFA_MIN_CREDENTIALS` |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 浏览器平台设置页 | 登录后 `/settings` | MFA 区域正常，无控制台错误 |
| 浏览器租户设置页 | 登录后 `/settings` | MFA 区域正常，无控制台错误 |
| 浏览器重新认证 | 设置页点击“重新认证”并输入密码 | 提示“认证已刷新，请重试刚才的操作” |
| 健康检查 | `/health/live`、`/health/ready` | 200 |
| 前端入口 | `5173`、`5174` | 200 |

验证完成后数据库已恢复为干净种子状态，测试账号与凭证均已清理。

## 未验证 / 后续

- 未使用真实硬件安全密钥或 Touch ID 手工完成浏览器注册；自动化测试使用本地虚拟认证器。
- 平台强制 MFA 开关默认关闭；生产启用前必须完成首批安全密钥注册，否则未注册账号无法登录。
- 平台账号人工恢复、双人审批与审计流程尚未实现。
- TOTP、短信/邮箱二次验证未实现。
- 平台账号“至少两个凭证”的开户强制尚未实现，仅在撤销时保护最低数量。
- 重新认证后的原请求不会自动重放，需要用户重试。
- 未执行 Flyway CLI 原生 validate/migrate。
