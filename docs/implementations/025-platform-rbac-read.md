# 025 平台成员与角色权限目录只读页

- 日期：2026-12-12
- 实现批次：平台成员菜单只读功能（独立批次）
- 关联实现记录：[024 开户闭环的页面化操作](024-tenant-onboarding-ui-closure.md)

## 实现范围

点亮"平台成员"菜单下的成员列表与"角色权限"下的角色管理、权限目录(只读):

- 数据库 `R__046`:
  - `auth.minimal_identity(p_user_id)`:账号展示名/用户名的受控最小投影，不返回凭证。
  - `api_platform.list_members`:分页 + 状态筛选，校验 `platform:member:list`，返回身份投影与有效角色。
  - `api_platform.list_roles`:校验 `platform:role:list`，返回角色及其有效权限。
  - `api_platform.list_permissions`:校验 `platform:permission:list`，返回权限目录。
- 后端:`/api/platform/members`、`/api/platform/roles`、`/api/platform/permissions`,JSON Schema 校验。
- 前端:`MemberList.vue`、`RoleList.vue`、`PermissionList.vue`,菜单由灰置改为可点。

未实现(留后续):邀请管理、角色授权管理、owner 管理、MFA 强制。

## 设计依据与契约冲突

- 文档 03 第 3.3 节:成员列表通过 auth 内部最小投影取展示名,不直接读凭证;本批用 `auth.minimal_identity` 实现。
- 文档 03 第 3.8 节:每个函数验证会话与对应权限,列表默认 20、最大 100,稳定排序;本批遵循(list_members 支持 limit≤100、offset、status 白名单,按 id 排序)。
- 文档 03 第 3.5 节权限目录:仅 Migration 维护,本批页面只读,不提供运行时新增/修改权限。
- 文档 03 第 3.9 节:函数 SECURITY DEFINER、固定 search_path、撤销 PUBLIC、逐函数 GRANT;本批遵循。
- MFA 强制(文档 03 要求高风险操作近期完整认证)尚未实现,本批只做只读接口,不涉及高风险写操作,无冲突。
- 无 Versioned 迁移变更,无跨阶段契约冲突。

## 落地内容

- `database/repeatable/R__046_platform_rbac_read.sql`（新增）
- `server/src/modules/platform-rbac/{repository,routes}.js`（新增）
- `server/src/app.js`
- `web-platform/src/api/rbac.js`（新增）
- `web-platform/src/views/{MemberList,RoleList,PermissionList}.vue`（新增）
- `web-platform/src/router/index.js`、`web-platform/src/layouts/AppLayout.vue`

数据库迁移版本：无 Versioned；新增 Repeatable R__046，本地库已应用。

## 验证

- `npm run build`（web-platform）：通过，1730 modules，6.19s，无新增告警。
- `npm test`（server）：6 pass / 0 fail。
- 真实 HTTP 验证:
  - `/api/platform/members?limit=5` → 200，1 个成员，含 `identity.display_name=本地开发管理员`、`username=devadmin`、`roles=[platform_owner]`。
  - `/api/platform/roles` → 200，4 个角色，含权限数组。
  - `/api/platform/permissions` → 200，15 个权限。
- 无头浏览器 mock 验证（不登录、不创建会话，仅清理专属 user-data-dir 进程）:
  - `/members`、`/roles`、`/permissions` 标题正确，各有 1 行数据渲染。

## 未验证 / 后续

- 未安装 Flyway CLI,R__046 已用 psql 应用到本地库,未做全新安装/历史升级验证。
- `list_members` 的关键字筛选在前端做(后端只支持 status 分页),数据量大时需要后端支持 keyword 参数与 SQL 过滤。
- 成员状态变更、邀请、角色授权写操作未实现,权限种子 `member:get/invite/suspend/...`、`role:create/update/...`、`owner:manage` 尚未注册,相关菜单仍灰置,另起批次。
- `platform.menus` / `platform.invitations` / `platform.rbac_events` 三张表仍未创建。
- 租户端未改动;如需另起 `026-*.md`。
