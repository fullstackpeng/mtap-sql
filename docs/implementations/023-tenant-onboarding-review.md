# 023 开通审核与激活前置校验

- 日期：2026-12-12
- 实现批次：租户管理菜单"开通审核"功能（独立批次）
- 关联实现记录：[022 租户编码生成、所有者名称与字典配置](022-code-owner-dictionaries.md)

## 实现范围

把菜单中灰置的"开通审核"做成可用功能,并按文档 04 落实激活前置条件:

- 数据库 V014:建 `tenant.invitations`(初始所有者邀请),含唯一索引与 RLS。
- 数据库 V015:补 db_owner 的 bootstrap 写策略(开户初始化在 FORCE RLS 下所需)、platform_executor 对部门/成员的只读策略。
- 数据库 R__044:`tenant.initialize_tenant`(创建 guard、根部门、初始邀请、事件)与 `api_platform.tenant_activation_check`(返回 ready 与三项检查)。
- R__041:激活/恢复前强制调用 `tenant_activation_check`,不满足则 `PRECONDITION_FAILED`。
- 后端:`GET /api/platform/tenants/:id/activation-check`。
- 前端:开通审核页展示 pending 租户、三项校验、激活按钮(ready 才可用),菜单项启用。

## 设计依据与契约冲突

- 文档 04 第 4.7/4.9 节:开户事务与激活前置条件(有效所有者、根部门、初始化记录);本批按此实现,邀请仅支持 `initial_owner`,由平台开户签发。
- 文档 04 第 4.10 节:业务函数 SECURITY DEFINER 归对应 executor,固定 search_path,撤销 PUBLIC EXECUTE。初始化函数因平台开户无租户上下文,归 db_owner 并依赖 bootstrap 策略,未授予 tenant_executor 直接调用。
- 文档 09:平台端租户治理含"开通";菜单与页面按此落地。
- 第五阶段订阅权益、第六阶段内置角色初始化检查尚未上线,`tenant_activation_check` 只校验当前已上线模块,后续阶段需扩展。
- 无跨阶段契约冲突。

## 落地内容

- `database/migrations/V014__tenant_invitations.sql`（新增）
- `database/migrations/V015__tenant_bootstrap_write_policies.sql`（新增）
- `database/repeatable/R__044_tenant_initialization.sql`（新增）
- `database/repeatable/R__041_platform_tenant_management.sql`（激活前置校验）
- `server/src/modules/platform/{repository,routes}.js`
- `web-platform/src/api/platform.js`
- `web-platform/src/views/TenantOnboarding.vue`（新增）
- `web-platform/src/router/index.js`、`web-platform/src/layouts/AppLayout.vue`

数据库迁移版本：V014 / V015 + R__041 / R__044，本地库已应用。

## 验证

- `npm run build`（web-platform）：通过，1723 modules，6.17s，无新增告警。
- `npm test`（server）：6 pass / 0 fail。
- 数据库实测（真实角色上下文）：
  - 新建未初始化 pending 租户 → `tenant_activation_check` 返回 `ready=false`，三项检查全 false。
  - `tenant.initialize_tenant` 成功创建 guard、根部门、初始邀请。
  - 模拟接受邀请并设置所有者后 → `ready=true`，三项检查全 true。
  - HTTP `GET .../activation-check` 返回 200；`POST .../activate` 返回 200 且状态变为 active。
- 无头浏览器 mock 验证（不登录、不创建会话，仅清理专属 user-data-dir 进程）：
  - `/tenants/onboarding` 标题"开通审核"，1 行待开通租户，3 个校验标签，激活按钮可用。

## 未验证 / 后续

- 未安装 Flyway CLI，未做全新安装/历史升级；迁移已用 psql 应用到本地库。
- 初始所有者邀请的"接受"流程（api_auth onboarding 接口）未实现，本批用直接 SQL 模拟接受；后续需补受控接受接口。
- 平台 MFA 强制、订阅权益、内置角色初始化检查尚未上线，激活校验未覆盖这些阶段。
- 实际邮件发送不在本批范围（文档 04 说明发信采用幂等状态与受控补偿）。
- 租户端未改动；如需另起 `024-*.md`。
