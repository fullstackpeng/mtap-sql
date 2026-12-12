# 021 租户列表管理与生命周期功能

- 日期：2026-12-12
- 实现批次：平台端租户管理前后端完整能力（独立批次）
- 关联实现记录：[018 刷新保持当前页、头像菜单与系统设置](018-profile-settings-and-route-refresh.md)

## 实现范围

补齐租户列表页缺失功能，分前后端两部分：

### 数据库（Versioned + Repeatable）

- `V011`：新增 `platform:tenant:get/create/update/activate/suspend/resume/close` 权限种子；`platform_owner` 全部授予、`operations_admin` 授予除关闭外权限；授予 `platform_executor` 对 `api_platform` 的 USAGE 与 `tenant.tenants` 的 INSERT/UPDATE，并增加平台写入 RLS 策略。
- `R__041`：新增 `api_platform.require_tenant_permission`（统一身份/成员/权限校验）、`get_tenant`、`create_tenant`、`update_tenant`、`change_tenant_status`。操作写审计事件到 `audit.security_events`。关闭要求最近 15 分钟内完整认证；状态流转在锁内检查状态与版本。

### 后端

- 新增 `GET /api/platform/tenants/:id`、`POST /api/platform/tenants`、`PATCH /api/platform/tenants/:id`、`POST /api/platform/tenants/:id/{activate|suspend|resume|close}`。
- 固定参数化 SQL 调用函数；JSON Schema 校验请求与响应；新增 404/409/422 错误码映射。

### 前端

- 新建/编辑弹窗、详情抽屉(经详情接口加载、复制 ID/编码)、激活/暂停/恢复/关闭操作(确认弹窗,关闭需原因)、批量暂停/恢复。
- 权限按钮使用新版权限码；关键词 300ms 防抖、状态切换即查询、重置清空筛选与选中、空状态区分与重试。
- 列表页大小沿用系统设置偏好。

## 设计依据与契约冲突

- 文档 04 第 4.10 节定义平台租户管理权限与 API/函数契约，第 4.11 节定义版本/状态/错误映射；本批按该契约实现。
- 内置权限种子走 Versioned(V011),函数实现走 Repeatable(R__041),符合仓库迁移约定；未改动已发布版本脚本。
- 文档 09 要求按钮按权限展示，实际授权由服务端执行；本批 v-permission 只控制展示，数据库函数再次校验权限。
- 文档 02 要求高风险操作近期认证，关闭按 15 分钟 `authenticated_at` 检查；平台强制 WebAuthn 尚未实现，本批未新增 MFA 流程，记为未验证项。
- 无跨阶段契约冲突。

## 落地内容

- `database/migrations/V011__tenant_management_permissions.sql`（新增）
- `database/repeatable/R__041_platform_tenant_management.sql`（新增）
- `server/src/modules/platform/{schemas,repository,routes}.js`
- `server/src/shared/errors.js`
- `server/tests/platform-management.test.js`（新增）
- `web-platform/src/api/platform.js`
- `web-platform/src/components/DataTablePage.vue`
- `web-platform/src/views/TenantList.vue`

数据库迁移版本：V011（Versioned）+ R__041（Repeatable），本地库已应用。

## 验证

- 后端 `npm test`（DEV_PASSWORD 设置）：6 pass / 0 fail，含新建→详情→版本冲突(409)→状态冲突(409)→关闭全流程。
- 前端 `npm run build`：通过，1718 modules，5.94s，无新增告警。
- 无头浏览器 UI 验证采用 **CDP Fetch 请求拦截 + 模拟响应**，全程不真实登录、不创建会话：
  - 进入 `/platform/tenants` 标题正确；工具栏显示“新建租户/批量操作”；行操作显示“详情/编辑/暂停/关闭”。
  - 新建弹窗打开、提交后提示“租户已创建”并发出 `POST /api/platform/tenants`。
  - 详情抽屉加载并显示 11 个字段。
  - 暂停按钮弹出确认框，确认后提示“暂停成功”并发出 `POST /api/platform/tenants/1/suspend`。

测试代码示例（mock 拦截核心逻辑，未引入测试框架）：

```js
await send('Fetch.enable', { patterns: [{ urlPattern: '*://127.0.0.1:5175/api/*' }] });
// requestPaused 时 Fetch.fulfillRequest 返回 JSON（body 需 base64）
```

## 未验证 / 后续

- 未安装 Flyway CLI，未做全新安装/历史升级；V011 与 R__041 已用 psql 应用到本地库。
- 未等待真实 MFA/WebAuthn 流程；关闭仅检查 `authenticated_at`，平台强制 WebAuthn 仍需后续阶段实现。
- 批量操作为逐项顺序调用，单项失败会汇总提示；无事务性批量接口，后续可按需增加。
- 无头浏览器仅按启动进程的 `--user-data-dir` 精确清理，不再按进程路径杀掉用户浏览器；页面观感仍需使用者手动确认。
- 租户端未改动；如需同类功能另起 `022-*.md`。
