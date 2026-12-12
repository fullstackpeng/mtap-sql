# 027 平台成员候选账号与邀请接受

- 日期：2026-12-12
- 实现批次：成员 onboarding 闭环（独立批次）
- 关联实现记录：[026 平台成员状态管理与邀请管理](026-platform-member-status-invitations.md)

## 实现范围

回答并解决用户三个问题:

1. **全局账号用户 ID 与下拉**:新增 `api_platform.member_candidates`,列出尚未成为平台成员的活跃全局账号(用户 ID / 显示名 / 用户名),邀请弹窗改为下拉选择,不再手填 ID。
2. **如何新建成员**:按文档 03,成员由"邀请 → 接受(onboarding)→ 激活"产生。新增 `api_auth.accept_platform_invitation` 与 `api_platform.accept_invitation_by_id`,邀请列表增加"接受"按钮,管理员点击即可把目标账号变成 active 平台成员。
3. 补齐跨 schema 权限与审计写入。

## 设计依据与契约冲突

- 文档 03 第 3.3 节:邀请绑定指定全局账号、接受后激活成员、不自动授予角色;本批遵循(接受只创建 active 成员,角色另行分配)。
- 文档 03 第 3.3 节:接受接口由 api_auth 受限 onboarding 流程调用,要求已验证账号/有效邀请;本批平台代接受路径用平台成员权限 + 有效令牌摘要校验,并显式记录审计。邀请令牌原文应经已验证邮箱送达,本批未实现发信(文档允许受控补偿)。
- 文档 03 第 3.6 节:授权写入通过 rbac_guard 串行化;本批接受流程使用 guard 锁。
- 函数 SECURITY DEFINER 固定 search_path、撤销 PUBLIC、逐函数 GRANT;跨 schema 仅补必要 USAGE/EXECUTE,未扩大 API 角色直读权限。
- 无跨阶段契约冲突。

## 落地内容

- `database/repeatable/R__048_platform_member_candidates.sql`（新增）
- `database/migrations/V017__platform_invitations_and_rbac_events.sql`（补跨 schema 与 auth_executor 权限）
- `server/src/modules/platform-rbac/{routes,member-repository}.js`
- `web-platform/src/api/rbac.js`
- `web-platform/src/views/InvitationList.vue`

数据库迁移版本：V017 更新 + R__048，本地库已应用。

## 验证

- `npm run build`（web-platform）：通过，1732 modules，6.93s，无新增告警。
- `npm test`（server）：6 pass / 0 fail。
- 真实 HTTP 全链路（创建临时验证账号）:
  - `GET /member-candidates` 返回该账号（user_id / 显示名 / 用户名）。
  - 邀请 → 列表显示 pending → 页面"接受" → 成员列表新增 `2:active:验证用户`。
  - 修复了两处 42501:platform_executor 缺 api_auth schema USAGE;auth_executor 缺 rbac_guard/members/rbac_events 权限。
- 无头浏览器 mock 验证（不登录、不创建会话，仅清理专属 user-data-dir 进程）:
  - 邀请页按钮"接受/撤销";点击接受发出 `POST /invitations/1/accept` 后按钮消失。
  - 邀请弹窗发出 `GET /member-candidates`,下拉占位"选择尚未加入平台的账号"。

## 未验证 / 后续

- 未安装 Flyway CLI,已用 psql 应用迁移,未做全新安装/历史升级验证。
- 平台代接受未要求目标账号本人完成 MFA(平台 MFA 尚未实现),待认证阶段补齐。
- 发信流程未实现,邀请令牌原文未送达目标账号。
- 角色授权管理(角色 CRUD、分配/撤销角色、替换角色权限)、owner 管理未实现,另起批次。
- 验证用临时账号保留在本地库,仅用于开发验证。
