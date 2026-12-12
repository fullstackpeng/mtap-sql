# 019 主题切换与全屏

- 日期：2026-12-12
- 实现批次：平台端主题与全屏功能（独立批次）
- 关联实现记录：[018 刷新保持当前页、头像菜单与系统设置](018-profile-settings-and-route-refresh.md)

## 实现范围

把顶栏原先占位的“主题切换”和“全屏”按钮改为真实功能：

- **主题切换**：使用 Element Plus 暗色变量（`theme-chalk/dark/css-vars.css`）+ 自定义 `styles/dark.css`，通过 `html.dark` 类切换；月牙/太阳图标随主题变化；主题作为界面偏好保存到 localStorage，刷新后保留。
- **全屏**：调用 `document.documentElement.requestFullscreen()` / `document.exitFullscreen()`，监听 `fullscreenchange` 同步按钮图标（全屏/退出全屏）；不支持或被拒绝时提示“浏览器不支持或未允许全屏”。
- 系统设置页新增“深色主题”开关，与顶栏按钮双向同步；“恢复默认”同时把主题重置为浅色。
- `AppIcon` 新增 `sun`、`fullscreenExit` 两个路径。

## 设计依据与契约冲突

- 文档 09：偏好可持久化但不得包含敏感业务数据。本批主题属于界面偏好，保存在既有 `platform.preferences` 中，不涉及令牌或业务数据。
- 文档 09 约定主题主色 #409EFF；暗色模式通过 Element Plus 官方暗色变量实现，主色语义不变，自定义样式只覆盖布局背景与文字色，未引入新配色体系。
- 无数据库迁移、无接口变更；无跨阶段契约冲突。

## 落地内容

- `web-platform/src/main.js`：引入暗色 CSS，watch 主题偏好并切换 `html.dark`。
- `web-platform/src/styles/dark.css`（新增）：自定义暗色背景/文字覆盖。
- `web-platform/src/utils/preferences.js`：`theme` 偏好（light/dark）读写与恢复默认。
- `web-platform/src/components/AppIcon.vue`：新增 `sun`、`fullscreenExit`。
- `web-platform/src/layouts/AppLayout.vue`：主题/全屏按钮与处理函数、`theme` computed（Options API 模板无法直接访问模块级导入）、全屏状态监听。
- `web-platform/src/views/Settings.vue`：深色主题开关。

数据库迁移版本：无。

## 验证

Chrome Headless + CDP 实测：

- 初始 `html.dark=false`；点击主题按钮后 `dark=true`，图标路径变为太阳，`preferences` 写入 `{"sidebarCollapsed":false,"pageSize":20,"theme":"dark"}`。
- 刷新页面后 URL 仍为 `/`，`dark=true`，主题保持。
- 进入系统设置页，深色主题开关为选中状态（`[false, true]`）。
- 全屏按钮存在且标题为“全屏显示”；无头 Chrome 拒绝全屏时按预期提示“浏览器不支持或未允许全屏”，未抛异常。
- `npm run build`（web-platform）：通过，1717 modules，5.14s；告警与改动前一致。

测试代码示例（实测核心逻辑，未引入测试框架）：

```js
document.querySelectorAll('.header-right .icon-button')[1].click();
expect(document.documentElement.classList.contains('dark')).toBe(true);
expect(JSON.parse(localStorage.getItem('platform.preferences')).theme).toBe('dark');
```

## 未验证 / 后续

- 无头浏览器无法进入真实全屏，需在用户桌面浏览器手动确认全屏进入/退出；代码路径已覆盖两类操作与失败提示。
- 暗色模式只覆盖当前主要布局与卡片，个别后续新增页面可能需要补充暗色样式。
- web-tenant 未同步主题/全屏功能；如需另起 `020-*.md`。
