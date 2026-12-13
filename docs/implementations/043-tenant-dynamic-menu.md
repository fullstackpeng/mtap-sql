# 043 租户端动态菜单与当前权限

- 日期：2026-12-13
- 实现批次：租户端动态菜单（第六阶段前端接入）
- 关联实现记录：[041 租户 RBAC 管理](041-tenant-rbac-management.md)、[042 两端布局滚动与租户端界面能力对齐](042-layout-scroll-and-tenant-parity.md)

## 实现范围

本批实现：

- 租户端工作台菜单与权限种子。
- `api_tenant.list_my_permissions`、`api_tenant.list_my_menus`。
- 按成员有效权限过滤的租户菜单树。
- 租户端登录后加载权限和菜单，侧边栏改为动态渲染。
- 路由 `meta.permission` 守卫，无菜单权限进入 403。
- 移除租户端静态菜单中的未实现占位项。

不包含：租户数据范围资源适配器、组织/成员/部门管理菜单、审计菜单、移动端抽屉侧栏。

## 设计依据与契约冲突

- 文档 06 第 6.6 节要求 `GET /me/permissions`、`GET /me/menus`；本批按现有路由前缀实现为 `/api/tenant/tenants/:tid/me/permissions`、`/me/menus`。
- 文档 09 要求菜单由后端返回、前端使用静态白名单组件；本批菜单树来自数据库，前端仍通过静态路由映射组件，不执行远程代码。
- 只有数据库中存在且成员有权限的菜单才会显示；租户端原静态占位菜单（组织管理、租户设置、审计日志）不再展示。未实现的页面不放菜单入口。
- 菜单树目前实现两级结构（group + page）；递归 CTE 深度限制 10，但嵌套渲染组件当前只展开两层。后续多级菜单需扩展 MenuTree 渲染。
- 菜单不是权限证明；所有租户 API 仍由 `tenant.require_permission` 服务端校验。

## 落地内容

### 数据库

- `database/migrations/V035__tenant_overview_menu.sql`
  - 新增 `tenant:overview:view` 权限。
  - 所有内置角色授予工作台权限。
  - 新增「工作台概览」菜单。
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化时为所有内置角色授予工作台权限。
- `database/repeatable/R__073_tenant_menu_functions.sql`
  - `tenant.menu_tree_for_member`
  - `api_tenant.list_my_permissions`
  - `api_tenant.list_my_menus`
- `database/README.md`：补充函数签名。

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
  - `GET /api/tenant/tenants/:tid/me/permissions`
  - `GET /api/tenant/tenants/:tid/me/menus`
- `server/tests/tenant-rbac.test.js`
  - 验证 owner 权限码、菜单树包含工作台、订阅和租户权限页面。

### 前端

- `web-tenant/src/api/tenant.js`
  - `getMyPermissions`
  - `getMyMenus`
- `web-tenant/src/stores/auth.js`
  - 保存 `permissions`、`menuTree`、`menu` 组件键集合；
  - 选择租户后加载权限与菜单。
- `web-tenant/src/components/MenuTree.vue`（新增）
  - 递归渲染 group/page。
- `web-tenant/src/layouts/AppLayout.vue`
  - 侧边栏改为 `auth.menuTree` 动态渲染。
- `web-tenant/src/router/index.js`
  - 页面路由增加 `meta.permission`；
  - 无菜单权限进入 403。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V035、R__010–R__073 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；63 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；所有内置角色获得工作台权限 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；11/11，无跳过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 动态菜单 | 登录租户端 | 侧边栏显示“工作台概览 / 我的订阅 / 租户权限” |
| 菜单子项 | 展开“我的订阅” | 显示“当前订阅 / 权益与用量” |
| 路由守卫 | 点击“当前订阅” | 进入 `/subscription`，无控制台错误 |
| 权限接口 | `GET /me/permissions` | owner 返回工作台、订阅、RBAC 管理权限 |
| 菜单接口 | `GET /me/menus` | owner 返回工作台、订阅、租户权限树 |
| 折叠态 | 收起/展开侧栏 | 动态菜单图标与文字正常切换 |

验证完成后已重置数据库为干净种子状态；`dev-tenant` 的内置角色均拥有工作台权限，动态菜单可正常生成。

## 未验证 / 后续

- 菜单树仅支持两级渲染；更深层级需要扩展 `MenuTree.vue`。
- 未实现组织、成员、部门、岗位和审计菜单；这些页面尚不存在。
- 数据范围 `self/department/...` 仍未接入业务资源适配器。
- 无权限成员的菜单隐藏仅通过单元/接口数据验证，未创建第二成员做完整浏览器验证。
- 未执行 Flyway CLI 原生 validate/migrate。
