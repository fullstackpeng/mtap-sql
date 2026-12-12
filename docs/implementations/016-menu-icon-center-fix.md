# 016 折叠态菜单图标居中修正

- 日期：2026-12-12
- 实现批次：用实际渲染位置校正图标居中（独立批次）
- 关联实现记录：[015 折叠态图标左移微调](015-collapsed-icon-offset.md)

## 实现范围

用户反馈 015 批的全局左移后，标注的“运营概览”图标仍与其他图标不齐，要求“确保和其他图标一样居中”。本批改为按实际渲染位置精确校正：

- 撤销 015 批对全部折叠态图标施加的 `translateX(-3px)`。
- 只对被 Element Plus `el-menu-tooltip__trigger` 包裹的菜单项图标施加 `translateX(-4.5px)`。
- 品牌图标、子菜单图标、底部图标保持无位移。
- 不改 SVG 路径、尺寸、折叠宽度或交互。

## 设计依据与契约冲突

- 文档 09 规定侧边栏 240px、折叠 64px，本批未改变。
- 实测原因：Element Plus 为 `el-menu-item` 的图标套了一层 `el-menu-tooltip__trigger`，该层内图标中心相对父容器偏右 4.5px；`el-sub-menu__title` 没有这层包裹，因此只有一项不齐。
- 本批用 CSS 位移校正渲染结果，不修改 Element Plus 源码；无数据库、接口、权限契约变更。

## 落地内容

- `web-platform/src/layouts/AppLayout.vue`：移除折叠态全局 `translateX(-3px)`，新增 `.el-menu-tooltip__trigger .app-icon` 的 `translateX(-4.5px)`。
- 数据库迁移版本：无。
- 接口签名：无。

## 验证

- 用 Chrome Headless + CDP 实际渲染折叠态并测量 9 个图标的 `getBoundingClientRect()`：
  - 修正前：品牌/子菜单/底部图标偏移 -3px，被 tooltip 包裹的菜单项图标偏移 +1.5px（叠加 015 的 -3px 后），两者相差 4.5px。
  - 修正后：9 个图标中心全部为 x=31.5px，相对各自父容器偏移均为 0。
- `npm run build`（web-platform）：通过，1710 modules，6.39s；无新增告警。
- 测试代码示例（实测所用核心逻辑，未引入测试框架）：

```js
const el = document.querySelector('.side-menu .el-menu-tooltip__trigger .app-icon');
const r = el.getBoundingClientRect();
const p = el.parentElement.getBoundingClientRect();
(r.x + r.width / 2) - (p.x + p.width / 2); // 0
```

- 未验证：用户浏览器中的实际观感需刷新后确认；若仍有偏差，以实测偏移值继续微调。

## 后续

- 015 批的全局位移方案已被本批取代，但按记录规则不修改原文；后续如需同步租户端，另起 `017-*.md`。
