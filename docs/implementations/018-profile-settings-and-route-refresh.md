# 018 刷新保持当前页、头像菜单与系统设置

- 日期：2026-12-12
- 实现批次：平台端路由恢复与账户/设置功能（独立批次）
- 关联实现记录：[017 平台端刷新页面保持登录与令牌过期处理](017-session-persistence.md)

## 实现范围

三项用户需求：

1. **刷新后跳 404**：原先动态菜单路由在 `router.beforeEach` 里才通过 `addRoute` 注册，刷新深层 URL 时首次匹配发生在守卫之前，`/platform/tenants` 未命中而被重定向到 404。改为在 `createRouter` 时静态注册 viewMap 白名单路由，守卫中按 `meta.permission` 拦截无菜单权限的访问。
2. **头像下拉**：头像不再点击直接退出，改为 Element Plus `el-dropdown`，提供“个人资料 / 系统设置 / 退出登录”。
3. **系统设置**：底部“系统设置”由占位改为可跳转的设置页；顶栏设置图标也指向同一页。新增设置页与个人资料页。

## 设计依据与契约冲突

- 文档 09：动态菜单由后端返回 route/component key，前端用静态白名单映射组件，菜单不是权限证明；刷新先恢复会话再取权限菜单并重新匹配。静态注册白名单 + 守卫校验权限符合该契约；实际授权仍由服务端 RBAC 执行。
- 文档 09：偏好可持久化但不得包含敏感业务数据。本批仅把 `sidebarCollapsed`、`pageSize` 存入 localStorage，不保存令牌/账号信息。
- 文档 09 列出“个人中心、会话”属于平台端页面范围；本批提供只读个人资料与会话信息。资料修改与全局系统参数接口尚未实现，页面明确标注“接口尚未开放”，不做假保存。
- 无数据库迁移、无接口签名变更。

## 落地内容

- `web-platform/src/router/index.js`：静态注册 viewMap 白名单路由；新增 `/profile`、`/settings` 静态路由；守卫增加 `meta.permission` 校验。
- `web-platform/src/layouts/AppLayout.vue`：头像下拉菜单与 `onUserCommand`；底部系统设置与顶栏设置入口指向 `/settings`；`collapsed` 改为偏好驱动的 computed。
- `web-platform/src/utils/preferences.js`（新增）：本地界面偏好读写与恢复默认。
- `web-platform/src/views/Profile.vue`（新增）：只读个人资料、会话状态、刷新资料。
- `web-platform/src/views/Settings.vue`（新增）：界面偏好开关、列表页大小、会话信息、恢复默认。
- `web-platform/src/views/TenantList.vue`：页大小接入偏好，并在切换时持久化。

数据库迁移版本：无。

## 验证

Chrome Headless + CDP 实测：

- 登录 → 进入 `/platform/tenants` → 刷新：`BEFORE/AFTER_REFRESH` 均为 `http://127.0.0.1:5175/platform/tenants`，标题“租户列表”，布局存在，无 404。
- 头像下拉项：`["个人资料","系统设置","退出登录"]`；点击个人资料进入 `/profile`，标题“个人资料”。
- 底部系统设置入口点击后进入 `/settings`，标题“系统设置”，设置项 `["默认收起侧边栏","列表每页条数"]`。
- 切换“默认收起侧边栏”后 localStorage 保存 `{"sidebarCollapsed":true,"pageSize":20}`；刷新后 `/settings` 仍在且侧栏保持收起。
- `npm run build`（web-platform）：通过，1715 modules，6.25s；告警与改动前一致。

测试代码示例（实测核心逻辑，未引入测试框架）：

```js
await router.push({ name: 'platform.tenants' });
await page.reload();
expect(location.pathname).toBe('/platform/tenants'); // 不再落到 /404
```

## 未验证 / 后续

- 个人资料只读，未实现修改接口；全局系统参数未接后端，设置页已明确提示。
- 退出登录下拉项沿用既有 `onLogout`，浏览器交互需使用者手动确认。
- web-tenant 未改动；如需同样功能另起 `019-*.md`。
