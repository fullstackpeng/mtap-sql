# 007 登录页全宽布局修正

- 日期：2026-12-10
- 实现批次：视觉修正（独立批次）
- 关联实现记录：[006 登录页与工作台视觉优化](006-login-dashboard-visual.md)

## 实现范围

修正 `web-platform` 与 `web-tenant` 登录页的布局容器：

- 移除 `AuthLayout.vue` 中对登录页的 flex 居中约束，使左右分栏占满视口宽度。
- 不改动 006 中已完成的登录表单、插画、工作台和图标组件。

## 设计依据与契约冲突

- 用户反馈两端登录页实际呈现为中间窄条、两侧大面积留白，与参考截图的全宽分栏不一致。
- 根因：`AuthLayout.vue` 使用 `display:flex; align-items:center; justify-content:center`，使子级 `.login-page` 按内容宽度收缩；`min-height:100vh` 只约束高度，未约束宽度。
- 仍遵循文档 09 的独立两端构建与 Options API 约束；本批仅改布局容器。

## 落地内容

- `web-platform/src/layouts/AuthLayout.vue`
- `web-tenant/src/layouts/AuthLayout.vue`

关键决策：`.auth-shell` 只保留最小高度，不再做水平居中；全宽由 `Login.vue` 的 `display:grid` 自行承担。

## 验证

- `npm run build -w web-platform`：通过。
- `npm run build -w web-tenant`：通过。
- 开发服务仍在运行，Vite 热更新已生效；浏览器实际效果由使用者刷新页面验证并反馈。

## 后续

- 若仍有宽度或响应式问题，另起 `008-*.md`，不修改本记录。
