# 055 平台登录强制成员身份

- 日期：2026-12-13
- 实现批次：P0 安全收尾，平台受众登录校验平台成员身份
- 关联设计文档：[02 统一认证](../02-auth-design-final.md)

## 实现范围

- 平台受众密码登录时，除验证全局账号凭证外，还要求存在 active 平台成员身份。
- 平台受众 MFA 登录挑战与最终会话签发均再次校验平台成员身份。
- 租户-only 账号不再能建立平台会话。
- 租户受众登录保持不变，邀请接受仍可在无租户成员身份时完成。

## 落地内容

- `database/repeatable/R__010_auth_functions.sql`
  - `api_auth.finish_login` 增加平台成员校验，失败写 `auth.session.login` 安全事件。
- `database/repeatable/R__081_auth_mfa.sql`
  - `api_auth.begin_mfa_challenge` 与 `api_auth.finish_mfa_login` 增加平台成员校验。
- `server/tests/auth-platform-membership.test.js`（新增）
  - 租户-only 账号平台登录 403 `NOT_PLATFORM_MEMBER`。
  - 同一账号租户登录成功。
  - 平台 owner 平台登录成功。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过 |
| 迁移幂等 | 通过 |
| 租户-only 账号平台登录 | 403 `NOT_PLATFORM_MEMBER`，不建立会话 |
| 租户-only 账号租户登录 | 200 |
| 平台 owner 平台登录 | 200 |
| 后端契约测试 | 通过 |
| 平台端/租户端构建 | 通过 |

## 未验证 / 后续

- 未对已有平台会话做追溯撤销；本批只阻止新建不合规平台会话。
- 平台成员被停用后，既有平台会话依赖业务接口成员检查与后续统一会话撤销策略。
- 未执行 Flyway CLI 原生 validate/migrate。
