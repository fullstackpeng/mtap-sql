# 022 租户编码生成、所有者名称与字典配置

- 日期：2026-12-12
- 实现批次：租户表单与数据字典增强（独立批次）
- 关联实现记录：[021 租户列表管理与生命周期功能](021-tenant-management-features.md)

## 实现范围

按用户三项需求实现：

1. **租户编码生成按钮**：新建租户弹窗的编码输入框增加"生成"按钮，调用 `GET /api/platform/tenants/suggest-code`，按固定格式 `tn-yymmdd-8位随机十六进制` 生成候选码。数据库函数循环检查 `tenant.tenants.code` 唯一性（最多 12 次），最终唯一性由 `uq_tenants_code` 保证。
2. **所有者名称**：新增 `api_platform.tenant_owner_name`，从 `tenant.members` 关联 `auth.users` 取 `display_name`；列表与详情函数返回 `owner_name`，前端优先展示名称、回退 ID。为此增加平台只读 RLS 策略 V013。
3. **时区/语言字典配置**：按文档 07 第 7.4 节建 `system.dictionaries` / `system.dictionary_items`，种子字典 `system.timezone`、`system.locale` 及初始项；新增字典 CRUD 函数与接口；新增"数据字典"页面支持增删改查(停用代替删除)；租户表单的时区/语言改为下拉选择，选项来自字典接口。

## 设计依据与契约冲突

- 文档 07：字典目录由迁移维护、稳定编码不重用、全局项编码不得以 custom_ 开头、停用而非删除、读取按 sort_order,id 排序；本批全部遵循。
- 文档 04：平台治理只能经受控函数访问租户数据；所有者名称通过 SECURITY DEFINER 函数 + 显式 RLS 策略返回，不给 API 角色直读权限。
- 文档 04：高风险操作需近期认证；本批未涉及高风险状态变更。
- 编码格式 `^[a-z0-9][a-z0-9-]{2,63}$` 与 V005 约束一致，未修改表结构。
- 无跨阶段契约冲突。

## 落地内容

- `database/migrations/V012__system_dictionaries.sql`（新增）
- `database/migrations/V013__platform_member_read_policy.sql`（新增）
- `database/repeatable/R__040_platform_tenant_functions.sql`（列表加 owner_name）
- `database/repeatable/R__041_platform_tenant_management.sql`（详情等加 owner_name）
- `database/repeatable/R__042_platform_dictionary_functions.sql`（新增）
- `database/repeatable/R__043_platform_tenant_extras.sql`（新增）
- `server/src/modules/system/{repository,routes}.js`（新增）
- `server/src/modules/platform/{repository,routes}.js`、`server/src/app.js`、`server/src/shared/errors.js`
- `server/tests/contract/platform.test.js`（修正租户总数硬编码断言）
- `web-platform/src/api/{platform,system}.js`
- `web-platform/src/views/Dictionaries.vue`（新增）
- `web-platform/src/views/TenantList.vue`、`src/router/index.js`、`src/layouts/AppLayout.vue`

数据库迁移版本：V012 / V013 + R__040/R__041/R__042/R__043，本地库已应用。

## 验证

- 后端 `npm test`（DEV_PASSWORD 设置）：6 pass / 0 fail。
- 前端 `npm run build`：通过，1721 modules，4.91s，无新增告警。
- 无头浏览器用 CDP Fetch mock 验证（不登录、不创建会话，仅清理专属 user-data-dir 进程）：
  - 详情抽屉显示 `所有者成员本地开发管理员`，而非 ID。
  - 新建弹窗点击"生成"后编码填入 `tn-251212-abc12345`，并发出 `GET /api/platform/tenants/suggest-code`。
  - `/dictionaries` 页面显示 2 个字典、4 个字典项。

测试代码示例（mock 拦截核心逻辑）：

```js
await send('Fetch.enable', { patterns: [{ urlPattern: '*://127.0.0.1:5175/api/*' }] });
// requestPaused 中按 URL 返回 mock JSON；body 需 Buffer.from(json).toString('base64')
```

## 未验证 / 后续

- 未安装 Flyway CLI，未做全新安装/历史升级；V012/V013 与 Repeatable 函数已用 psql 应用到本地库。
- 字典项"停用"未检查是否被租户引用（V012 已约定停用不删除，历史标签仍可显示）；引用计数留待后续。
- 时区/语言下拉的选项来自字典接口；若字典项被停用，表单中已选的旧值仍显示在下拉里（因 `el-select` 保留当前值），新增选择只返回启用项。
- 字典管理页的增删改查交互已渲染验证，真实保存需使用者手动确认。
- 租户端未同步字典页面；如需另起 `023-*.md`。
