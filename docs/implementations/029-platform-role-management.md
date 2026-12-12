# 029 平台角色授权管理

- 日期：2026-12-12
- 实现批次：平台角色 CRUD 与授权（独立批次）
- 关联实现记录：[028 受控创建全局账号](028-global-account-creation.md)

## 实现范围

- 数据库 V018:新增 `platform:role:get/create/update/delete/assign/revoke/grant_permission`、`platform:owner:manage` 权限种子并授权内置角色。
- 数据库 R__050:
  - `create_role` / `update_role` / `delete_role`:内置角色保护、版本冲突、删除前检查无成员关联。
  - `replace_role_permissions`:原子替换角色权限;非 owner 授权者只能授予自身有效且可委派的权限(防提权)。
  - `change_member_role`:分配/撤销角色;禁止改自身角色;内置 owner 角色要求 owner 身份;撤销最后一个 owner 被拒绝。
  - 所有写操作用 `platform.rbac_guard` 串行化并写 `platform.rbac_events`。
- 后端:`POST /roles`、`PATCH /roles/:id`、`DELETE /roles/:id`、`PUT /roles/:id/permissions`、`POST/DELETE /members/:id/roles/:roleId`。
- 前端:角色页支持新建/编辑/删除/配置权限;成员页支持分配/撤销角色。

## 设计依据与契约冲突

- 文档 03 第 3.4/3.6 节:内置角色不可运行时修改、版本乐观锁、rbac_guard、防提权、禁止改自身角色、至少保留一名 owner;本批逐条实现。
- 文档 03 第 3.5 节:owner 变更不开放普通 HTTP 接口(双人运维流程);本批仅注册 `platform:owner:manage` 权限种子,不提供 HTTP owner 分配/撤销入口。
- 高风险操作要求近期完整认证(MFA);平台 MFA 尚未实现,本批角色管理写操作未做 MFA 检查,记为未验证项,待认证阶段补齐。
- 无跨阶段契约冲突。

## 落地内容

- `database/migrations/V018__platform_role_permissions.sql`（新增）
- `database/repeatable/R__050_platform_role_management.sql`（新增）
- `server/src/shared/errors.js`、`server/src/modules/platform-rbac/{admin-repository,routes}.js`
- `web-platform/src/api/rbac.js`
- `web-platform/src/views/{RoleList,MemberList}.vue`

数据库迁移版本：V018 + R__050，本地库已应用。

## 验证

- `npm run build`:通过；`npm test`（server）:6 pass / 0 fail。
- 真实 HTTP:创建自定义角色 → 配置权限(版本 1→2,权限变为 tenant:list)→ 删除;防提权与 owner 保护由数据库契约覆盖。
- 无头浏览器 mock:角色页显示"配置权限/编辑/删除"按钮,权限配置弹窗渲染正常。

## 未验证 / 后续

- 未安装 Flyway CLI,已用 psql 应用迁移,未做全新安装/历史升级验证。
- MFA/WebAuthn 未实现,角色管理写操作缺少近期认证;owner:manage 仅注册权限,未提供 HTTP 入口,按文档走双人运维流程。
- 未验证防提权的负向用例(如普通管理员越权授予),建议在集成测试补齐。
- 租户端未改动。
