# 028 受控创建全局账号

- 日期：2026-12-12
- 实现批次：平台端创建全局账号（独立批次）
- 关联实现记录：[027 平台成员候选账号与邀请接受](027-platform-member-onboarding.md)

## 实现范围

解决"目标账号列表从哪来":邀请弹窗提供"新建全局账号"入口,由平台管理员受控创建 `auth.users` + 用户名标识 + Argon2id 密码哈希,创建后立刻成为邀请候选账号。

- 数据库 `R__049`:`api_platform.create_global_account`,校验平台成员权限 `platform:member:invite`、用户名格式与唯一性,写审计事件。
- 后端:`POST /api/platform/accounts`,密码在 Node 侧用 `@node-rs/argon2` 哈希后才传入数据库,日志/数据库不接触明文。
- 前端:邀请弹窗新增"新建全局账号"子表单(显示名/用户名/初始密码),创建后自动回填为邀请目标并刷新候选列表。

## 设计依据与契约冲突

- 文档 02:无公开自助注册、受控开户;密码 Argon2id PHC 格式;本批由平台管理员受控入口实现,符合"受控"约束。
- 文档 03:平台执行角色不直写 auth 凭证表;本批函数归 `auth_executor`,仅授予 platform_api 该函数 EXECUTE 与必要跨 schema USAGE,未扩大直表权限。
- 文档 02 要求平台账号开户注册至少两个 WebAuthn 凭证、验证邮箱;本批未实现邮箱验证与 MFA 注册,记为未验证项(受控开发环境简化)。
- 无跨阶段契约冲突。

## 落地内容

- `database/repeatable/R__049_global_account_admin.sql`（新增）
- `database/migrations/V017__platform_invitations_and_rbac_events.sql`（补跨 schema USAGE 与 EXECUTE）
- `server/src/modules/platform-rbac/admin-repository.js`、`routes.js`
- `web-platform/src/api/rbac.js`、`web-platform/src/views/InvitationList.vue`

数据库迁移版本：V017 更新 + R__049，本地库已应用。

## 验证

- `npm run build`:通过，1732 modules，5.39s。
- `npm test`（server）:6 pass / 0 fail。
- 真实 HTTP:创建账号返回 200 与 user_id;候选列表立刻包含新账号。修复了 42501(auth_executor 缺 api_platform USAGE 与权限校验函数 EXECUTE)。
- 无头浏览器 mock:邀请弹窗的"新建全局账号"按钮与候选下拉渲染正常。

## 未验证 / 后续

- 未安装 Flyway CLI,已用 psql 应用迁移。
- 邮箱验证、WebAuthn 凭证注册、发信未实现,创建出的账号仅密码可登录。
- 验证用账号保留在本地库,仅开发验证。
- 租户端未改动。
