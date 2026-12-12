# 014 平台端菜单图标对称性修正

- 日期：2026-12-12
- 实现批次：根据截图修正 SVG 图标路径（独立批次）
- 关联实现记录：[013 平台端侧边栏折叠体验优化](013-platform-sidebar-collapse-ux.md)

## 实现范围

用户提供截图指出“有些图标布局中歪的”。核对后确认不是 CSS 对齐问题，而是 `AppIcon.vue` 中部分 SVG 路径本身画得不对称：

- `overview`（运营概览）：原路径是 8×8、8×5、8×11、8×8 的错位网格，视觉上像歪掉的方块群；改为四个等大 7×7 方块、2px 间距的对称网格。
- `dashboard`（订阅管理/原“仪表盘”图标）：原路径由四块宽高不同的矩形拼成；改为外框加一横一竖的对称九宫格。
- `menuFold` / `menuUnfold`：上一批的路径把箭头叠在中间横线上，三条横线视觉上长短不齐；改为独立的左/右箭头折线。

本批只改图标路径定义，不改组件调用方、布局尺寸、折叠交互或租户端代码。

## 设计依据与契约冲突

- 文档 09 规定侧边栏 240px、折叠 64px，本批未改变宽度与间距。
- `AppIcon` 统一使用 `viewBox="0 0 24 24"`、`stroke-width="1.6"`；新路径均落在 4–20 的坐标范围内，保持与既有图标一致的视觉重量与居中位置。
- 无数据库、接口、权限契约变更；不存在跨阶段契约冲突。

## 落地内容

- `web-platform/src/components/AppIcon.vue`：替换 `overview`、`dashboard`、`menuFold`、`menuUnfold` 四条路径。
- 数据库迁移版本：无。
- 接口签名：无。

## 验证

- `npm run build`（web-platform）：通过，1710 modules，4.81s。
- 构建告警与上一批一致，未引入新告警。
- 测试代码示例（供参考，不引入测试框架）：

```js
// 浏览器控制台核对图标路径已更新
const paths = [...document.querySelectorAll('.side-menu .app-icon path')].map((p) => p.getAttribute('d'));
paths.some((d) => d === 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z'); // overview 对称网格
```

- 未验证：截图中的实际观感需使用者刷新后确认；若仍有不协调的图标，另起批次处理。

## 后续

- 若需同步修正 web-tenant 的同类图标，另起 `015-*.md`。
