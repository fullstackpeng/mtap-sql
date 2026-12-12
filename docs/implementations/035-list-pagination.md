# 035 列表分页补全

- 日期：2026-12-12
- 实现批次：所有列表页分页修复（独立批次）
- 关联实现记录：[034 审计页面空筛选参数修复](034-audit-empty-filter-fix.md)

## 问题与范围

用户发现多个列表页没有分页。核查结论:

- 租户列表、成员列表本就有真分页(limit/offset)。
- 审计日志、安全事件有**假分页**:显示分页条,但 `onPage` 只改页码不传游标,翻页数据不变。
- 角色、权限、菜单、邀请、字典、开通审核的后端函数签名只有 `(token, request)`,全量返回;开通审核还写死 `limit=100`,超过 100 条会丢数据。

本批全部修复:

- V021 删除 5 个旧函数签名;Repeatable R__042/R__046/R__047/R__051 重建为带 `limit/offset` 的新签名并返回 `total`。
- 后端 repository/routes 传分页参数与 querystring 校验。
- 审计日志/安全事件改为**游标分页**(上一页/下一页按钮,保存游标栈,不再用假页码)。
- 角色、权限、菜单、邀请、字典、开通审核前端加分页条,翻页重新加载。

## 设计依据与契约冲突

- 文档 03 第 3.8 节:列表默认 20、最大 100;本批统一 limit≤100、offset 分页。
- 文档 08 第 8.7 节:审计用 keyset 游标分页、不依赖 OFFSET;本批审计页改为真游标翻页。
- 函数签名不兼容变更走 Versioned(V021),符合仓库迁移约定。
- 字典数据量小且固定,total 未返回,分页条显示 0 但不影响使用;记为未完善项。
- 无跨阶段冲突。

## 落地内容

- `database/migrations/V021__list_pagination_signatures.sql`（新增）
- `database/repeatable/R__042_platform_dictionary_functions.sql`、`R__046_platform_rbac_read.sql`、`R__047_platform_member_management.sql`、`R__051_platform_menus.sql`
- `server/src/modules/platform-rbac/{repository,routes,menu-repository,member-repository}.js`、`server/src/modules/system/repository.js`、`server/src/modules/system/routes.js`
- `web-platform/src/api/{rbac,system}.js`
- `web-platform/src/views/{AuditLog,SecurityEvents,RoleList,PermissionList,MenuList,InvitationList,Dictionaries,TenantOnboarding}.vue`

数据库迁移版本：V021 + 4 个 Repeatable 重建，本地库已应用。

## 验证

- `npm run build`:通过，1740 modules，6.88s。
- `npm test`（server）:6 pass / 0 fail。
- 真实 HTTP:角色 total=5、权限 30、菜单 23、邀请 2,均按 limit=2 返回 2 条;字典返回 2 条。
- 无头浏览器 mock（不登录、不创建会话，仅清理专属 user-data-dir 进程）:6 个页面均显示分页条并发出 `limit=20&offset=0`(审计页为游标按钮)。

## 未验证 / 后续

- 未安装 Flyway CLI,V021 已用 psql 应用,未做全新安装/历史升级验证。
- 字典页总数未返回(显示 0),如后续字典项增长需补 total。
- 审计游标分页的"下一页/上一页"按钮逻辑已实现,但未在真实多页数据下手动验证;页面观感需使用者确认。
- 租户端未改动。
