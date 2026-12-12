# 032 菜单目录树状展示

- 日期：2026-12-12
- 实现批次：菜单目录展示修正（独立批次）
- 关联实现记录：[031 平台菜单目录与动态侧栏](031-platform-menu-directory.md)

## 实现范围

用户指出菜单目录应该是树状结构。原实现虽给 `el-table` 设了 `row-key` 和 `default-expand-all`,但数据是 `list_menus` 返回的扁平列表(仅含 `parent_id`),缺少 `tree-props` 与 `children`,所以全部平铺展示。本批:

- `MenuList.vue` 新增 `menuTree` computed:按 `parent_id` 把扁平列表组装成父子结构,按 `sort_order` + id 排序。
- 表格加 `:tree-props="{ children: 'children' }"`,父行展开/折叠并显示层级缩进。

## 设计依据与契约冲突

- 文档 03 第 3.7 节:菜单为自引用父子结构,目录展示应体现层级;本批只改前端展示,不改数据库结构与接口。
- 无数据库/后端变更,无跨阶段冲突。

## 落地内容

- `web-platform/src/views/MenuList.vue`：树组装逻辑与树状表格配置。

数据库迁移版本：无。

## 验证

- `npm run build`:通过，1735 modules，5.08s。
- 无头浏览器 mock（不登录、不创建会话，仅清理专属 user-data-dir 进程）:
  - 表格 2 行,父行"租户管理"为 `el-table__row--level-0`,子行"租户列表"为 `el-table__row--level-1`,层级缩进生效。

## 未验证 / 后续

- 页面观感需使用者手动确认。
- 租户端未改动。
