# 013 平台端侧边栏折叠体验优化

- 日期：2026-12-12
- 实现批次：平台端侧边栏折叠图标与动画调整（独立批次）
- 关联实现记录：[006 登录页与工作台视觉](006-login-dashboard-visual.md)

## 实现范围

优化 web-platform 侧边栏折叠后的可用性，不改变布局宽度与菜单数据结构：

- 折叠态图标由 18px 放大到 24px；菜单项高度 44px → 48px，项间距 4px → 6px，扩大点击区域。
- 折叠态品牌图标与底部“系统设置”图标同步放大并居中；折叠时显示原生 `title` 提示。
- 顶栏伸缩按钮改用“收起/展开”两种图标，补充 `title` 与 `aria-label`，按钮内边距 6px → 8px。
- 启用 Element Plus 折叠过渡，侧栏宽度过渡由 0.2s linear 调整为 0.25s ease，图标尺寸同步过渡。
- 修复折叠态的横向滚动条：侧栏与菜单禁止横向溢出，折叠菜单宽度改为 100%（Element Plus 默认固定 64px 会在带 1px 边框的 64px 内容区溢出）。

本批只改 web-platform，web-tenant 不在此批范围。

## 设计依据与契约冲突

- 文档 09 规定侧边栏“240px，折叠 64px”；本批保留两个宽度不变，只在 64px 内重新排布图标，未违反布局约定。
- 文档 09 的间距 token 为 4/8/12/16/24/32px，本批使用 4/6/8px 中的 4/8px，6px 仅用于折叠态菜单项间距，与既有 4px 体系接近。
- `AppIcon` 是自定义 SVG（class `app-icon`），不是 Element Plus 的 `.el-icon`；折叠态必须用 `:deep()` 显式居中并覆盖菜单项 `padding` 才能让图标真正居中。
- 无数据库、接口或权限契约变更，不存在跨阶段契约冲突。

## 落地内容

- `web-platform/src/components/AppIcon.vue`：新增 `menuFold`、`menuUnfold` 两个图标路径。
- `web-platform/src/layouts/AppLayout.vue`：折叠态 class 绑定、图标与按钮模板调整、折叠态样式与过渡。
- 数据库迁移版本：无（纯前端变更）。
- 接口签名：无新增或修改。

## 验证

- `npm run build`（web-platform）：通过，1710 modules，6.01s。
- 构建告警与改动前一致：`Home.vue` 同时被静态/动态导入、主 chunk 超过 500 kB；均属既有问题，本批未引入新问题。
- 测试代码示例（供参考，未引入测试框架或脚本）：

```js
// 浏览器控制台手工验证思路
document.querySelector('.collapse-toggle').click();
getComputedStyle(document.querySelector('.app-aside')).width; // 过渡后应为 64px
getComputedStyle(document.querySelector('.side-menu .app-icon')).width; // 应为 24px
document.querySelector('.app-aside').scrollWidth <= document.querySelector('.app-aside').clientWidth; // 无横向溢出
```

- 未验证：页面实际观感与点击流畅度由使用者刷新后反馈；用户提到的截图未随消息送达，本批按文字描述“收起后图标太小”实现，若效果不符再另起批次调整。

## 后续

- 如需把同样的折叠交互同步到 web-tenant，另起 `014-*.md`，不覆盖本批记录。
