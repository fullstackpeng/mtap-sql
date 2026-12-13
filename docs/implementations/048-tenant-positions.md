# 048 租户岗位管理与成员岗位

- 日期：2026-12-13
- 实现批次：租户组织岗位闭环
- 关联实现记录：[046 租户部门管理与登录页夜间模式](046-tenant-department-management-login-theme.md)、[047 成员调部门与登录页体验](047-member-department-and-login.md)

## 实现范围

本批实现：

- `tenant.positions`、`tenant.member_positions` 表与 RLS。
- 岗位列表、创建、编辑、软删除。
- 成员岗位查询与原子替换。
- 主岗位唯一约束。
- 岗位管理权限、组织菜单、岗位管理页面。
- 成员授权页岗位展示与分配。

不包含：岗位权限自动授权、岗位数据范围、邀请默认岗位、岗位历史审计查询页面。

## 设计依据与契约冲突

- 表结构以文档 04 第 4.6 节为准。
- 岗位属于租户，不固定绑定部门，可跨部门使用；岗位不自动授予系统权限。
- 一个成员可有多个岗位，最多一个主岗位；数据库部分唯一索引兜底。
- 停用或删除岗位前必须解除全部成员岗位关联；本批返回 `POSITION_IN_USE`。
- 部门/岗位变更、成员岗位替换均锁 `tenant.organization_guards` 并记录 `tenant.rbac_events`。
- 岗位列表和成员岗位集合为小规模组织配置，暂不做分页。

## 落地内容

### 数据库

- `database/migrations/V041__tenant_positions.sql`
  - `tenant.positions`
  - `tenant.member_positions`
  - 联合外键、部分唯一索引、RLS、GRANT、更新时间触发器。
- `database/migrations/V042__tenant_position_permissions.sql`
  - `tenant:position:list/create/update/delete/assign`
  - owner/admin 授权
  - 「组织管理 → 岗位管理」菜单
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时 owner/admin 获得岗位权限。
- `database/repeatable/R__077_tenant_position_functions.sql`
  - `api_tenant.list_positions`
  - `api_tenant.create_position`
  - `api_tenant.update_position`
  - `api_tenant.delete_position`
  - `api_tenant.list_member_positions`
  - `api_tenant.set_member_positions`
- `database/README.md`：补充岗位函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
- `server/src/modules/tenant/schemas.js`
  - `GET/POST /api/tenant/tenants/:tid/positions`
  - `PATCH/DELETE /api/tenant/tenants/:tid/positions/:pid`
  - `GET/PUT /api/tenant/tenants/:tid/members/:mid/positions`
- `server/src/shared/errors.js`
  - `POSITION_NOT_FOUND`
  - `POSITION_IN_USE`
- `server/tests/tenant-rbac.test.js`
  - 创建岗位、分配主岗位、查询、清空、删除岗位。

### 前端

- `web-tenant/src/views/PositionList.vue`（新增）
  - 岗位列表、新建、编辑、删除。
- `web-tenant/src/api/rbac.js`
  - 岗位与成员岗位接口。
- `web-tenant/src/router/index.js`
  - `/positions` 路由。
- `web-tenant/src/views/MemberGrants.vue`
  - 成员岗位列。
  - 「岗位」分配对话框，支持多岗位与主岗位。
- 动态菜单自动显示「组织管理 → 岗位管理」。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V042、R__010–R__077 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；74 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 岗位页面 | 租户端「组织管理 → 岗位管理」 | 页面正常加载，无控制台错误 |
| 岗位 CRUD | 创建 → 分配成员 → 清空 → 删除 | 接口通过 |
| 主岗位 | 分配 `is_primary=true` | 成员岗位查询返回主岗位 |
| 菜单 | 登录租户端 | 显示「组织管理 → 部门管理 / 岗位管理」 |

验证完成后已重置数据库为干净种子状态。

## 未验证 / 后续

- 未在浏览器中完整点击岗位创建、成员岗位分配流程，仅页面加载与接口测试。
- 岗位停用/删除的占用保护已实现，但未构造占用中的 UI 场景验证。
- 岗位权限不自动授予；岗位与 RBAC 的映射仍需后续设计。
- 未实现岗位恢复页面与已删除岗位列表。
- 未执行 Flyway CLI 原生 validate/migrate。
