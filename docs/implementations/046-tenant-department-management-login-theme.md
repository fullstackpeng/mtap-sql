# 046 租户部门管理与登录页夜间模式

- 日期：2026-12-13
- 实现批次：部门管理闭环 + 两端登录页主题切换
- 关联实现记录：[045 租户部门读取与自定义部门数据范围](045-tenant-department-scope.md)、[042 两端布局滚动与租户端界面能力对齐](042-layout-scroll-and-tenant-parity.md)

## 实现范围

本批实现：

- 租户部门创建、编辑、移动、软删除、恢复。
- 部门管理权限、组织菜单和租户端部门管理页面。
- 部门删除前的子部门/成员占用保护。
- 部门移动的循环与深度校验。
- 平台端、租户端登录页夜间模式切换。
- 登录页暗色样式覆盖。

不包含：岗位表与岗位管理、部门数据范围对部门列表本身的反向过滤、成员调部门。

## 设计依据与契约冲突

- 文档 04/06：部门树单根、邻接表、最大深度 20；本批未改变数据模型。
- 文档 06：组织管理写入需要组织 guard；本批所有部门变更先锁 `tenant.organization_guards`。
- 部门删除前必须无子部门和成员；本批返回 `DEPARTMENT_IN_USE`，不做级联删除。
- 部门移动禁止移动到自身或自身子树，禁止形成环，并校验目标深度。
- 登录页主题继续使用本地界面偏好，不保存令牌或业务数据；平台和租户分别使用独立偏好存储键。

## 落地内容

### 数据库

- `database/migrations/V039__tenant_department_management.sql`
  - 部门创建、编辑、移动、删除、恢复权限。
  - owner/admin 授权。
  - 「组织管理 → 部门管理」菜单。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时 owner/admin 获得部门管理权限。
- `database/repeatable/R__075_tenant_department_management.sql`
  - `api_tenant.create_department`
  - `api_tenant.update_department`
  - `api_tenant.move_department`
  - `api_tenant.delete_department`
  - `api_tenant.restore_department`
  - 写入 `tenant.rbac_events`。
- `database/README.md`：补充部门函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
- `server/src/modules/tenant/schemas.js`
  - `GET/POST /api/tenant/tenants/:tid/departments`
  - `PATCH /api/tenant/tenants/:tid/departments/:did`
  - `POST /api/tenant/tenants/:tid/departments/:did/move`
  - `DELETE /api/tenant/tenants/:tid/departments/:did`
  - `POST /api/tenant/tenants/:tid/departments/:did/restore`
- `server/src/shared/errors.js`
  - `DEPARTMENT_NOT_FOUND`
  - `DEPARTMENT_IN_USE`
- `server/tests/tenant-rbac.test.js`
  - 部门创建、编辑、移动、删除、恢复。

### 前端

- `web-tenant/src/views/DepartmentList.vue`（新增）
  - 部门树表格。
  - 新建子部门、编辑、移动、删除。
  - 移动/新建使用部门树选择。
- `web-tenant/src/api/rbac.js`
  - 部门 CRUD 接口。
- `web-tenant/src/router/index.js`
  - `/departments` 路由。
- `web-platform/src/views/Login.vue`
- `web-tenant/src/views/Login.vue`
  - 登录页主题切换按钮。
- `web-platform/src/styles/dark.css`
- `web-tenant/src/styles/dark.css`
  - 登录页暗色覆盖。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V039、R__010–R__075 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；69 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 部门管理页 | 租户端「组织管理 → 部门管理」 | 根部门正常展示 |
| 部门 CRUD | 创建 → 编辑 → 移动 → 删除 → 恢复 → 删除 | 接口通过 |
| 登录页夜间模式（平台） | 点击登录页主题按钮 | `html.dark=true`，登录页背景变暗 |
| 登录页夜间模式（租户） | 点击登录页主题按钮 | `html.dark=true`，登录页背景变暗 |
| 菜单 | 登录租户端 | 显示「组织管理 → 部门管理」 |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 部门恢复后端已实现，前端未提供已删除部门列表/恢复入口。
- 岗位表与岗位管理尚未实现。
- 部门列表本身未按数据范围过滤；当前成员列表已按部门范围过滤。
- 成员调整部门、部门移动对成员范围的影响尚未在 UI 中联动验证。
- 未执行 Flyway CLI 原生 validate/migrate。
