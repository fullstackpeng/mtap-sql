# 041 租户 RBAC 管理

- 日期：2026-12-13
- 实现批次：第六阶段第二纵向切片（租户角色、权限、成员授权与事件）
- 关联设计文档：[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)、[09 前端设计](../09-frontend-design-final.md)

## 实现范围

本批实现：

- 租户权限目录、角色 CRUD、角色权限替换、成员列表、成员角色替换、RBAC 事件查询。
- 自定义角色与数据范围字段；内置角色保护；所有者保护。
- 基础防提权：非 owner 只能授予自己持有且可委派的权限。
- 租户端「角色管理」「成员授权」「授权事件」页面。
- 角色/成员授权写入组织 guard 并记录 `tenant.rbac_events`。

不包含：部门/岗位管理、完整数据范围资源适配器、所有者交接、邀请默认角色、租户动态菜单接入。

## 设计依据与契约冲突

- 接口、角色保护、权限目录和事件记录以文档 06 第 6.3/6.4/6.6 节为准。
- 内置角色 `tenant_owner / tenant_admin / tenant_member / tenant_auditor` 不可通过普通 API 修改、删除或替换权限；其权限由迁移与初始化函数维护。
- owner 成员不能在成员授权页调整角色；owner 角色由 `sync_owner_role` 与后续所有权交接流程维护。
- 自定义角色可配置 `data_scope`，但当前资源适配器尚未实现；本批只校验范围值与权限 `scope_kind` 的匹配，不把数据范围伪装为已生效的业务过滤。
- `tenant.permissions.feature_id` 仍允许 NULL；core 产品功能目录上线后再绑定。
- 非 owner 修改角色权限时，只能授予自身持有且 `is_delegable = true` 的权限；无法证明包含关系时拒绝。
- 租户前端仍使用静态菜单，数据库 `tenant.menus` 已预留 RBAC 页面入口。

## 落地内容

### 数据库

- `database/migrations/V034__tenant_rbac_management.sql`
  - 成员列表、权限目录、角色 CRUD、角色授权、成员授权权限种子。
  - owner/admin 获得管理权限；auditor 获得只读权限。
  - 组织 guard 的租户执行角色访问权限。
  - 租户端 RBAC 菜单。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - `tenant.require_permission` 返回 `session_id`。
  - `tenant.initialize_roles` 纳入 RBAC 管理权限。
  - 新增 `tenant.write_rbac_event`。
- `database/repeatable/R__072_tenant_rbac_management.sql`
  - `api_tenant.list_permissions`
  - `api_tenant.list_roles`
  - `api_tenant.create_role`
  - `api_tenant.update_role`
  - `api_tenant.delete_role`
  - `api_tenant.restore_role`
  - `api_tenant.replace_role_permissions`
  - `api_tenant.list_members`
  - `api_tenant.list_member_roles`
  - `api_tenant.replace_member_roles`
  - `api_tenant.list_rbac_events`
- `database/README.md`：补充函数签名。

### 后端

- `server/src/modules/tenant/repository.js`、`routes.js`、`schemas.js`：
  - `GET /api/tenant/tenants/:tid/permissions`
  - `GET/POST /api/tenant/tenants/:tid/roles`
  - `PATCH/DELETE /api/tenant/tenants/:tid/roles/:rid`
  - `POST /api/tenant/tenants/:tid/roles/:rid/restore`
  - `PUT /api/tenant/tenants/:tid/roles/:rid/permissions`
  - `GET /api/tenant/tenants/:tid/members`
  - `GET/PUT /api/tenant/tenants/:tid/members/:mid/roles`
  - `GET /api/tenant/tenants/:tid/rbac-events`
- `server/src/shared/errors.js`：新增 `OWNER_PROTECTED`。
- `server/tests/tenant-rbac.test.js`：权限目录、角色创建/授权/更新/删除/恢复、内置角色保护、owner 保护、RBAC 事件。

### 前端

- `web-tenant/src/api/rbac.js`
- `web-tenant/src/views/RoleList.vue`
- `web-tenant/src/views/MemberGrants.vue`
- `web-tenant/src/views/RbacEvents.vue`
- `web-tenant/src/router/index.js`：注册 `/roles`、`/grants`、`/rbac-events`
- `web-tenant/src/layouts/AppLayout.vue`：启用角色管理、成员授权并新增授权事件入口。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V034、R__010–R__072 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；61 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；owner/admin 管理权限、auditor 只读权限均正确回填 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；11/11，无跳过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 角色页面 | 登录租户端 → 角色管理 | 四种内置角色正常展示，自定义角色可新建 |
| 成员授权 | 登录租户端 → 成员授权 | 成员与角色展示正常，所有者不可调整 |
| 授权事件 | 登录租户端 → 授权事件 | 角色创建、授权、编辑、删除、恢复事件可查询 |
| 内置角色保护 | 删除 `tenant_owner` | 返回 `BUILTIN_ROLE_PROTECTED` |
| owner 保护 | 调整所有者成员角色 | 返回 `OWNER_PROTECTED` |
| 自定义角色流程 | 创建 → 配置权限 → 编辑 → 删除 → 恢复 → 删除 | 全部通过，事件记录完整 |

验证完成后已重置数据库为干净种子状态；`dev-tenant` 保留四种内置角色、owner 绑定和管理权限种子。

## 未验证 / 后续

- 数据范围尚未接入业务资源适配器；`self/department/department_tree/custom_departments/all` 目前只保存范围值。
- 未实现部门、岗位、成员管理页面；成员授权页只读取现有成员。
- 未实现所有者交接、邀请默认角色、成员移除时自动解除角色。
- 租户端仍使用静态菜单，未接入动态菜单接口与路由注入。
- `tenant.permissions.feature_id` 未绑定 core 产品功能。
- 未执行 Flyway CLI 原生 validate/migrate。
