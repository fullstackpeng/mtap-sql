# 031 平台菜单目录与动态侧栏

- 日期：2026-12-12
- 实现批次：菜单目录与菜单树驱动侧栏（独立批次）
- 关联实现记录：[030 角色权限配置弹窗中文展示](030-role-permission-labels.md)

## 实现范围

按文档 03 第 3.7 节点亮"菜单目录",并把硬编码侧栏改为数据库菜单树驱动:

- 数据库 V019:建 `platform.menus`(分组/页面、图标白名单、权限关联、部分唯一索引),内置 6 个分组 + 16 个页面种子(未实现模块的页面 `is_enabled=false`)。
- 数据库 R__051:`api_platform.menu_tree_for_member` 按成员有效权限过滤、隐藏/停用祖先后代剔除、空分组裁剪、深度上限 5;`api_platform.list_menus` 供目录页读取全部菜单。
- R__020:`get_me` 增加 `menu`(组件键数组,前端守卫用)与 `menu_tree` 字段。
- 后端:`GET /api/platform/menus`。
- 前端:Store 接收菜单树;新增递归 `MenuTree.vue`;AppLayout 侧栏改为遍历菜单树;新增只读"菜单目录"页;路由增加 `/menus`。

## 设计依据与契约冲突

- 文档 03:菜单由 Migration 管理、禁止运行时任意组件路径/外链/脚本;本批只做数据库种子 + 只读目录,不提供运行时编辑,符合契约。
- 文档 03:component_key 映射前端静态白名单、不动态执行字符串;本批 `MenuTree` 只按 `route_path` 渲染,图标走 `AppIcon` 白名单。
- 文档 03:隐藏/停用祖先后代不返回、空分组裁剪;在 `menu_tree_for_member` 中实现。
- 菜单页权限仍由服务端函数校验,前端只负责展示;无跨阶段冲突。

## 落地内容

- `database/migrations/V019__platform_menus.sql`（新增）
- `database/repeatable/R__051_platform_menus.sql`（新增）
- `database/repeatable/R__020_platform_functions.sql`（get_me 增加菜单字段）
- `server/src/modules/platform-rbac/{routes,menu-repository}.js`
- `web-platform/src/stores/auth.js`、`src/components/MenuTree.vue`（新增）、`src/layouts/AppLayout.vue`、`src/router/index.js`、`src/api/rbac.js`、`src/views/MenuList.vue`（新增）

数据库迁移版本：V019 + R__051 + R__020 更新，本地库已应用。

## 验证

- `npm run build`:通过，1735 modules，5.49s。
- `npm test`（server）:6 pass / 0 fail。
- 真实 HTTP:`get_me` 返回 `menu` 组件键数组与菜单树,结构为"运营概览 / 租户管理[租户列表,开通审核] / 平台成员[成员列表,邀请管理] / 角色权限[角色管理,权限目录,菜单目录] / 审计与系统[数据字典]",空分组(product/subscription)已裁剪。
- 无头浏览器 mock（不登录、不创建会话，仅清理专属 user-data-dir 进程）:侧栏按菜单树渲染,标题正确;菜单目录页显示 2 行。
- 修复了种子 SQL 同批插入取不到 parent_id 的问题(改为先插分组再插页面)。

## 未验证 / 后续

- 未安装 Flyway CLI,V019/R__051 已用 psql 应用到本地库,未做全新安装/历史升级验证。
- 未验证低权限角色(如 operations_admin、auditor)的菜单树裁剪结果;owner 全量已验证。
- 未实现运行时菜单编辑(按文档禁止);如需调整菜单只能改迁移种子。
- 租户端未改动。
