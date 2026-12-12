# 026 平台成员状态管理与邀请管理

- 日期：2026-12-12
- 实现批次：平台成员菜单写操作（独立批次）
- 关联实现记录：[025 平台成员与角色权限目录只读页](025-platform-rbac-read.md)

## 实现范围

点亮成员状态变更与邀请管理:

- 数据库 V017:建 `platform.invitations`、`platform.rbac_events` 表及索引/触发器/授权;补 `platform:member:get/invite/suspend/resume/remove` 权限种子并授予 platform_owner/security_admin(readonly get 给 auditor)。
- 数据库 R__047:
  - `api_platform.require_member_permission`:会话 + 平台成员 + 显式权限校验。
  - `api_platform.write_rbac_event`:安全审计写入。
  - `api_platform.change_member_status`:暂停/恢复/移除,近期认证检查、`rbac_guard` 串行化、版本校验、最后一个 owner 保护。
  - `invite_member` / `revoke_invitation` / `list_invitations`:邀请创建(重发先撤销旧邀请)、撤销与列表。
- 后端:`POST /members/:id/{suspend,resume,remove}`、`GET/POST /invitations`、`POST /invitations/:id/revoke`。
- 前端:成员列表增加状态操作按钮;邀请管理页支持邀请、列表、撤销,菜单启用。

## 设计依据与契约冲突

- 文档 03 第 3.3/3.5/3.8 节:成员状态/邀请契约、权限风险等级、rbac_events 审计;本批按此实现。
- 文档 03 第 3.6 节:`rbac_guard` 串行化、最后一次 owner 保护、近期完整认证;本批实现 guard 锁与 owner 保护。
- MFA 强制(文档 03 要求)尚未实现,本批用 15 分钟内 `authenticated_at` 替代近期认证;WebAuthn MFA 实现后需替换,记为未验证项。
- 邀请令牌原文应通过已验证邮箱送达,本批由后端生成摘要并存库,未实现发信(文档允许受控补偿)。
- 平台 owner 变更/受控恢复仍按文档不开放普通 HTTP 接口。
- 无 Versioned 依赖冲突。

## 落地内容

- `database/migrations/V017__platform_invitations_and_rbac_events.sql`（新增）
- `database/repeatable/R__047_platform_member_management.sql`（新增）
- `server/src/shared/errors.js`
- `server/src/modules/platform-rbac/{routes,member-repository}.js`
- `web-platform/src/api/rbac.js`
- `web-platform/src/views/{MemberList,InvitationList}.vue`、`router/index.js`、`layouts/AppLayout.vue`

数据库迁移版本：V017 + R__047，本地库已应用。

## 验证

- `npm run build`（web-platform）：通过，1732 modules，5.92s，无新增告警。
- `npm test`（server）：6 pass / 0 fail。
- 真实 HTTP 验证:
  - 暂停唯一 owner → 409 `LAST_OWNER_PROTECTED`,最后一个 owner 保护生效。
  - 邀请创建 → 200,列表显示 pending → 撤销 → 状态变 revoked。
- 无头浏览器 mock 验证（不登录、不创建会话，仅清理专属 user-data-dir 进程）:
  - `/members` 显示 1 行、按钮"暂停/移除";`/invitations` 显示 1 行、按钮"撤销"。
  - 期间发现前端 dev server 旧进程导致模块缓存问题,已重启,非代码缺陷。

## 未验证 / 后续

- 未安装 Flyway CLI,V017/R__047 已用 psql 应用到本地库,未做全新安装/历史升级验证。
- MFA/WebAuthn 未实现,近期认证用 authenticated_at 替代;发信流程未实现。
- 邀请接受(onboarding)接口未实现;目前只能创建/撤销,无法在页面接受并激活成员,另起批次。
- 角色授权管理(角色 CRUD、分配/撤销角色、替换角色权限)与 owner 管理未实现,权限种子未注册,另起批次。
- 租户端未改动。
