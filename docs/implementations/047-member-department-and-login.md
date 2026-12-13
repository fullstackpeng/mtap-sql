# 047 成员调部门与登录页体验

- 日期：2026-12-13
- 实现批次：成员部门调整 + 登录页测试账号预填与图标整理
- 关联实现记录：[046 租户部门管理与登录页夜间模式](046-tenant-department-management-login-theme.md)

## 实现范围

本批实现：

- 租户成员所属部门调整。
- 成员列表返回部门 ID/名称。
- 成员授权页增加部门展示与「调部门」操作。
- 平台端/租户端登录页默认填充开发测试账号。
- 清理登录页无功能图标，只保留实际可用的主题切换。
- 登录页主题切换与本地偏好联动。

不包含：岗位管理、成员状态管理、部门数据范围对部门列表本身的过滤、core 产品开户。

## 设计依据与契约冲突

- 文档 06：成员部门变更会影响数据范围，属于组织安全变更；本批要求 `tenant:member:update`，锁组织 guard 并记录 RBAC 事件。
- 目标部门必须属于当前租户、未删除且启用。
- 成员部门调整使用成员 `version` 乐观锁。
- 登录页只放置有实际作用的图标；原先 `search / db / menu` 仅装饰，未绑定行为，本批移除。品牌区 SVG 属于视觉插画，保留。
- 登录页测试账号预填仅用于本地开发，生产上线前必须移除或改为受控测试环境配置。

## 落地内容

### 数据库

- `database/migrations/V040__tenant_member_department.sql`
  - 新增 `tenant:member:update`，owner/admin 授予。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时 owner/admin 获得成员部门调整权限。
- `database/repeatable/R__072_tenant_rbac_management.sql`
  - `list_members` 返回 `department_id`、`department_name`。
- `database/repeatable/R__076_tenant_member_department.sql`
  - `api_tenant.update_member_department`。
- `database/README.md`：补充函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
- `server/src/modules/tenant/schemas.js`
  - `PATCH /api/tenant/tenants/:tid/members/:mid/department`
- `server/tests/tenant-rbac.test.js`
  - 成员调部门并调回，验证部门版本与操作成功。

### 前端

- `web-tenant/src/api/rbac.js`
  - `updateMemberDepartment`。
- `web-tenant/src/views/MemberGrants.vue`
  - 成员列表增加部门列。
  - 增加「调部门」操作和部门树选择对话框。
- `web-platform/src/views/Login.vue`
- `web-tenant/src/views/Login.vue`
  - 默认填充 `devadmin / DevOnly@123456`。
  - 移除搜索、数据库、菜单等未实现装饰图标。
  - 保留主题切换按钮，并与本地偏好同步。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V040、R__010–R__076 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；71 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 成员列表 | 租户端成员授权页 | 显示部门名称 |
| 成员调部门 | 成员移入临时部门再移回根部门 | 接口通过 |
| 登录页预填（平台） | 打开登录页 | 用户名/密码已填充 |
| 登录页预填（租户） | 打开登录页 | 用户名/密码已填充 |
| 登录页图标 | 检查表单右上角 | 只保留主题切换按钮 |
| 登录页夜间模式 | 点击主题按钮 | 页面背景变暗，偏好保存 |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 未在浏览器中实际验证成员调部门后的数据范围过滤变化，仅验证接口和版本流转。
- 岗位管理仍未实现。
- 登录页测试账号预填属于开发便利，生产前必须移除或改为环境开关。
- 未执行 Flyway CLI 原生 validate/migrate。
