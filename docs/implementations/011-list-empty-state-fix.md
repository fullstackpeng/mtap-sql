# 011 列表空态重复文案修正

- 日期：2026-12-10
- 实现批次：列表页视觉修正（独立批次）
- 关联实现记录：[010 租户列表页标题、首屏加载与分页修正](010-tenant-list-pagination-fix.md)

## 实现范围

修复用户反馈：无数据时同时出现 Element Plus 默认的英文 `No Data` 和自定义的 `暂无数据`。

- 使用 `el-table` 的 `#empty` 插槽统一渲染空态，删除表格外额外叠加的空态元素。
- 在两端应用入口注册 Element Plus 中文语言包，避免组件默认英文文案。

## 设计依据与契约冲突

- 文档 09 要求 Element Plus 使用统一主题变量和中文语言包；此前只引入了样式，未注册中文 locale。
- 空态应只有一处来源；由表格自身插槽渲染，可保证 `loading`、筛选、分页状态切换时空态与表格区域一致。
- 本批只改展示层，不改变列表数据加载与分页逻辑。

## 落地内容

- `web-platform/src/components/DataTablePage.vue`
- `web-platform/src/main.js`
- `web-tenant/src/main.js`

关键决策：空态文案统一为“暂无数据”；Element Plus 语言包通过 `app.use(ElementPlus, { locale: zhCn })` 全局注册。

## 验证

- `npm run build -w web-platform`：通过。
- `npm run build -w web-tenant`：通过。
- 未验证：浏览器实际效果，由使用者刷新后反馈。

## 后续

- 后续列表页复用 `DataTablePage.vue` 即可获得一致的空态与中文组件文案。
- 如继续调整样式，另起 `012-*.md`。
