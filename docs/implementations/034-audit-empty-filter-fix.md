# 034 审计页面空筛选参数修复

- 日期：2026-12-12
- 实现批次：审计查询参数修正（独立批次）
- 关联实现记录：[033 审计日志与安全事件](033-audit-log-security-events.md)

## 问题与根因

用户打开审计日志/安全事件页面提示 `VALIDATION_FAILED`。后端日志显示两个 GET 接口返回 400。原因:页面 `filters` 初始值为 `{ event_type: '', outcome: '' }`,请求时把空字符串一并发出;后端 JSON Schema 规定 `event_type` 为 `minLength: 1`、`outcome` 为枚举(不含空串),因此校验失败。

## 实现范围

- `AuditLog.vue` / `SecurityEvents.vue`:构造请求参数时只在筛选值非空时才加入 `event_type`、`outcome`,时间范围同理。
- 不改后端契约(空串本就不是合法筛选值),保持服务端校验严格。

## 设计依据与契约冲突

- 文档 08 第 8.7 节:仅允许固定筛选字段,时间窗口与参数受控;本批保持后端严格校验,前端只发合法参数。
- 无数据库/后端变更,无跨阶段冲突。

## 落地内容

- `web-platform/src/views/AuditLog.vue`、`web-platform/src/views/SecurityEvents.vue`

数据库迁移版本：无。

## 验证

- `npm run build`:通过，1740 modules，5.59s。
- 真实 HTTP 对照:
  - `?limit=50&event_type=&outcome=` → 400 `VALIDATION_FAILED`(确认根因)
  - `?limit=50` → 200 OK
  - `?limit=50&outcome=success` → 200 OK
  - 安全事件两种查询同结果。
- 前端修复后不再发送空串参数,页面加载应正常(页面观感需使用者手动确认)。

## 未验证 / 后续

- 无头浏览器未重跑;修复逻辑已通过真实 HTTP 对照验证。
- 租户端未改动。
