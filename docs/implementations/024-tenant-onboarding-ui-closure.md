# 024 开户闭环的页面化操作

- 日期：2026-12-12
- 实现批次：开户流程完整闭环与页面操作（独立批次）
- 关联实现记录：[023 开通审核与激活前置校验](023-tenant-onboarding-review.md)

## 问题与范围

023 批完成后,新建租户只插入主体,未调用初始化函数,导致开通审核页虽有数据但三项校验全 false、无法激活;且初始邀请接受只能靠 SQL 模拟。本批把整个开户闭环做成页面可操作:

1. 新建租户表单新增"初始所有者"下拉(候选账号来自 `api_platform.list_owner_candidates`),提交时带上 `owner_user_id` 并生成邀请令牌摘要。
2. `create_tenant` 增加初始所有者与邀请令牌摘要参数,在**同一事务**内调用 `tenant.initialize_tenant` 完成 guard、根部门、初始邀请初始化。函数签名变更走 Versioned V016。
3. 新增 `api_platform.accept_initial_invitation`,供"开通审核"页点击"接受邀请"按钮调用,完成成员激活、设置所有者、标记邀请已接受。
4. 补 RLS 策略使平台治理函数在读/写成员、部门、邀请时具备必要权限(FORCE RLS 默认拒绝)。

## 设计依据与契约冲突

- 文档 04 第 4.7/4.9 节:开户事务在同一事务内完成,初始邀请由平台开户签发;本批严格按此实现。
- 文档 04 第 4.10 节:函数 SECURITY DEFINER 固定 search_path、撤销 PUBLIC EXECUTE;本批遵循。
- 邀请令牌原文本应通过已验证邮箱送达,本批仅生成摘要供闭环验证,未实现发信(文档允许受控补偿),记为未验证项。
- 平台管理员在页面点击"接受邀请"属于受控 onboarding 操作;文档对初始邀请未强制"目标本人接受"(该约束针对所有权交接),本批用平台权限 + 近期会话校验实现。
- 函数签名不兼容变更通过 V016 处理,符合仓库迁移约定。无其他跨阶段冲突。

## 落地内容

- `database/migrations/V016__create_tenant_signature.sql`（新增）
- `database/migrations/V014__tenant_invitations.sql`（补平台 UPDATE 策略）
- `database/migrations/V015__tenant_bootstrap_write_policies.sql`（补成员写策略）
- `database/repeatable/R__041_platform_tenant_management.sql`（create_tenant 新签名 + 初始化）
- `database/repeatable/R__045_tenant_onboarding.sql`（新增:候选所有者、接受邀请）
- `server/src/modules/platform/{repository,routes,schemas}.js`
- `server/src/shared/errors.js`、`server/tests/platform-management.test.js`
- `web-platform/src/api/platform.js`
- `web-platform/src/views/TenantList.vue`、`web-platform/src/views/TenantOnboarding.vue`

数据库迁移版本：V014/V015 更新 + V016 + R__041/R__045，本地库已应用。

## 验证

- 后端 `npm test`（DEV_PASSWORD 设置）：6 pass / 0 fail（测试已更新为新签名）。
- 前端 `npm run build`：通过，1723 modules，5.67s，无新增告警。
- **真实 HTTP 全链路**:
  - `GET /owner-candidates` 返回 devadmin。
  - 新建租户（带 owner_user_id）→ 校验 `ready=false`，其中 `root_department=true`（初始化生效）。
  - `POST /accept-invitation` → 校验 `ready=true`，三项全 true，所有者显示名称。
  - `POST /activate` → 状态 active。
- **无头浏览器 mock 验证**（不登录、不创建会话，仅清理专属 user-data-dir 进程）:
  - 新建表单标签含"初始所有者",下拉可显示候选账号。
  - 开通审核页点击"接受邀请"→ 发出 `POST /accept-invitation` → 按钮消失 → 三项校验全绿。

## 未验证 / 后续

- 未安装 Flyway CLI，迁移已用 psql 应用到本地库，未做全新安装/历史升级验证。
- 初始邀请令牌原文未通过邮件送达，仅生成摘要；受控发信/补偿待后续。
- 平台 MFA 强制尚未实现；接受邀请仅校验平台会话，未做 MFA 检查。
- 本批"平台管理员代接受初始邀请"是受控 onboarding 决策，文档对初始邀请未强制本人接受；若后续要求本人接受，需新增租户端 onboarding 页与 `api_auth` 接口。
- 租户端未改动；如需另起 `025-*.md`。
