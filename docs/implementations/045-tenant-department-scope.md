# 045 租户部门读取与自定义部门数据范围

- 日期：2026-12-13
- 实现批次：成员数据范围配置补全（部门读取 + custom_departments）
- 关联实现记录：[044 分页审计修复与成员数据范围](044-pagination-audit-and-member-scope.md)

## 实现范围

本批实现：

- 租户部门只读接口 `api_tenant.list_departments`。
- `tenant:department:list` 权限与 owner/admin 授予。
- 角色权限配置支持 `custom_departments` 的部门选择与保存。
- `replace_role_permissions` 校验并写入 `tenant.role_permission_departments`。
- 角色列表返回每个权限的 `department_ids`，供编辑时回显。
- 租户端角色权限抽屉增加部门树选择。

不包含：部门创建/编辑/移动/删除、岗位表与岗位管理、其他业务资源的数据范围适配。

## 设计依据与契约冲突

- 文档 06：`custom_departments` 必须显式选择有效部门，且仅本级；本批写入前校验部门属于当前租户、未删除且启用。
- 文档 06：数据范围是权限级配置；本批把 `department_ids` 与 `role_permissions` 一起原子替换。
- 成员列表已按 `tenant.member_in_scope` 过滤；本批使 `custom_departments` 能真正选择并保存部门。
- 部门只读接口使用 `tenant:department:list`，不把部门查看权限伪装成部门管理权限。
- 租户端仍没有部门管理页面；本批只提供数据范围所需的部门树读取。

## 落地内容

### 数据库

- `database/migrations/V038__tenant_department_read_permission.sql`
  - 新增 `tenant:department:list`。
  - owner/admin 授予部门读取权限。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时 owner/admin 获得部门读取权限。
- `database/repeatable/R__072_tenant_rbac_management.sql`
  - `list_roles` 权限项返回 `department_ids`。
  - `replace_role_permissions` 校验 `custom_departments` 部门集合并写入关联表。
- `database/repeatable/R__074_tenant_department_functions.sql`
  - `api_tenant.list_departments`，返回部门平铺列表及成员数。
- `database/README.md`：补充函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
  - `listDepartments`。
- `server/src/modules/tenant/routes.js`
  - `GET /api/tenant/tenants/:tid/departments`。
- `server/src/modules/tenant/schemas.js`
  - 角色权限 Body 支持 `department_ids`。
- `server/tests/tenant-rbac.test.js`
  - 校验部门列表、`custom_departments` 保存和角色权限回显。

### 前端

- `web-tenant/src/api/rbac.js`
  - `listDepartments`。
- `web-tenant/src/views/RoleList.vue`
  - 加载部门树。
  - 权限抽屉新增“指定部门”列。
  - `custom_departments` 使用 `el-tree-select` 多选部门。
  - 保存权限时提交 `department_ids`。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V038、R__010–R__074 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；67 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；owner/admin 获得部门读取权限 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 部门读取 | `GET /api/tenant/tenants/:tid/departments` | 返回根部门与成员数 |
| 自定义部门范围 | 自定义角色配置 `custom_departments` + 根部门 | 保存成功 |
| 角色回显 | 再次查询角色列表 | `department_ids` 正确返回 |
| 空部门选择 | `custom_departments` 不传部门 | 返回 `INVALID_ARGUMENT` |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 未在浏览器中创建第二个成员并实际验证 custom_departments 的成员列表过滤结果；接口与存储已验证。
- 未实现部门管理接口/页面，当前只能读取根部门及已有部门。
- 岗位表与岗位数据范围尚未实现。
- 成员数据范围仍是首个资源适配器；其他业务资源需要逐个实现。
- 未执行 Flyway CLI 原生 validate/migrate。
