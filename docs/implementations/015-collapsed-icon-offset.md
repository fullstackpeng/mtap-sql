# 015 折叠态图标左移微调

- 日期：2026-12-12
- 实现批次：按用户标注意见调整折叠态图标位置（独立批次）
- 关联实现记录：[014 平台端菜单图标对称性修正](014-symmetric-menu-icons.md)

## 实现范围

用户标注收起态“运营概览”图标后反馈“很别扭，往左一点”。本批只做位置微调：

- 折叠态下侧栏内所有图标（品牌、菜单项、底部系统设置）统一 `transform: translateX(-3px)`，避免只移动一个导致整列不齐。
- `app-icon` 的过渡增加 `transform 0.25s ease`，展开/收起时位移平滑。
- 不修改 SVG 路径、图标尺寸、菜单项高度、侧栏宽度（240px / 64px 保持不变）。

## 设计依据与契约冲突

- 文档 09 规定侧边栏 240px、折叠 64px；本批未改变宽度。
- Element Plus 折叠态把标题 `<span>` 收为 0 宽高，但菜单项内部留白使图标视觉中心偏右；按用户反馈以 3px 位移校正，属于视觉微调，不涉及布局契约。
- 无数据库、接口、权限变更；无跨阶段契约冲突。

## 落地内容

- `web-platform/src/layouts/AppLayout.vue`：折叠态图标 `translateX(-3px)` 与 transform 过渡。
- 数据库迁移版本：无。
- 接口签名：无。

## 验证

- `npm run build`（web-platform）：通过，1710 modules，4.38s；无新增告警。
- 测试代码示例（供参考，不引入测试框架）：

```js
// 折叠后核对图标位移
document.querySelector('.collapse-toggle').click();
getComputedStyle(document.querySelector('.side-menu .app-icon')).transform; // matrix(1, 0, 0, 1, -3, 0)
```

- 未验证：位移量是否合适需使用者刷新后确认；`-3px` 在 `AppLayout.vue` 折叠态样式中可直接调整。

## 后续

- 如需继续微调位移量或同步租户端，另起 `016-*.md`。
