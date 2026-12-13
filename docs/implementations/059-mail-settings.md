# 059 邮件服务与数据库邮件配置

- 日期：2026-12-13
- 实现批次：邮件服务第一阶段（QQ SMTP、数据库配置、平台前端配置、邀请邮件）
- 关联设计文档：[07 系统公共能力 V1.1](../07-system-common-design-final-v1.1.md)、[02 统一认证](../02-auth-design-final.md)
- 关联实现记录：[058 租户邀请受控开户](058-tenant-invitation-onboarding.md)

## 实现范围

- 新增数据库 `system.mail_settings`，保存 SMTP 配置。
- 平台端新增「邮件设置」页面，可配置并测试 SMTP。
- SMTP 授权码使用 AES-256-GCM 加密后保存，HTTP 接口不回显。
- 邀请创建后发送租户邀请邮件。
- 待激活账号邀请邮件使用开户链接。
- 待激活账号可登记未验证邮箱，开户完成后标记邮箱已验证。
- 暂不实现 Outbox Worker、邮件重试、退信处理和邮件模板管理。

## 安全设计

- SMTP 授权码只保存在数据库密文中。
- 加密密钥 `MAIL_SETTINGS_KEY` 只保存在部署环境，不写入数据库、不提交 Git。
- 前端只能写入新授权码或清除授权码，不能读取原值。
- 邮件发送在数据库事务提交后执行，不在业务事务内进行网络 I/O。
- 邮件失败不回滚邀请；接口返回 `email_sent=false` 与脱敏原因，保留复制链接兜底。
- 邮件内容不包含密码；邀请令牌只在链接中出现。
- 未接入 Outbox 前，邀请邮件为同步发送，失败不自动重试。

## 数据库

- `database/migrations/V057__mail_settings_and_invitation_email.sql`
  - `system.mail_settings`
  - `platform:mail:read/update/test`
  - 平台菜单「邮件设置」
  - 删除旧邀请与待激活账号函数签名。
- `database/migrations/V058__mail_schema_usage.sql`
  - `platform_api` 访问 `system` schema。
- `database/repeatable/R__082_tenant_invitation_functions.sql`
  - 邀请支持 `p_target_email`，返回 `target_email`、`tenant_name`。
- `database/repeatable/R__088_auth_account_onboarding.sql`
  - `auth.create_pending_account` 支持未验证邮箱。
  - 开户完成标记邮箱已验证。
- `database/repeatable/R__089_mail_settings.sql`
  - `api_platform.get_mail_settings`
  - `api_platform.update_mail_settings`
  - `api_platform.record_mail_test`
  - `system.get_mail_settings`

## 后端

- 新增 `server/src/modules/mail/`
  - `crypto.js`：AES-256-GCM 加解密授权码。
  - `repository.js`：邮件配置与测试记录。
  - `templates.js`：邀请邮件和测试邮件模板。
  - `service.js`：SMTP 发送、测试发送、邀请邮件。
  - `routes.js`：
    - `GET /api/platform/mail-settings`
    - `PUT /api/platform/mail-settings`
    - `POST /api/platform/mail-settings/test`
- `server/src/modules/tenant/routes.js`
  - 邀请创建后发送邮件，返回 `email_sent`、`email_reason`。
- `server/src/config/index.js`
  - 加载根目录 `.env`，新增 `MAIL_SETTINGS_KEY`、`MAIL_SEND_DISABLED`。
- `server/package.json`
  - 新增 `nodemailer`。

## 前端

- `web-platform/src/views/MailSettings.vue`
  - SMTP 主机、端口、SSL、账号、授权码、发件人、回复地址、租户端地址。
  - 授权码写-only。
  - 测试邮件发送与最近测试结果。
- `web-platform/src/api/mail.js`
- `web-platform/src/router/index.js`
  - `/mail-settings`。
- `web-tenant/src/views/MemberGrants.vue`
  - 邀请对话框增加邮箱字段。
  - 邀请结果展示邮件发送状态。
  - 待激活账号链接指向开户页面。

## QQ 邮箱配置步骤

1. 登录 QQ 邮箱。
2. 打开「设置 → 账户」。
3. 开启 SMTP 服务。
4. 生成授权码。
5. 在平台端「邮件设置」填写：
   - SMTP 主机：`smtp.qq.com`
   - 端口：`465`
   - SSL：开启
   - SMTP 账号：QQ 邮箱地址
   - SMTP 授权码：上一步生成的授权码
   - 发件人地址：与 SMTP 账号一致
   - 租户端地址：开发环境 `http://127.0.0.1:5174`，生产环境 HTTPS 域名
6. 保存后先给自己发送测试邮件。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过；V001–V058、R__010–R__089 |
| 迁移幂等 | 通过；100 条记录全部 SKIP |
| 后端契约测试 | 20/20 通过 |
| 邮件设置读取 | 不返回授权码或密文 |
| 邮件设置保存 | 授权码加密写入数据库 |
| 邮件测试接口 | 邮件关闭时返回 `MAIL_DISABLED`，不访问网络 |
| 邀请邮件路径 | 邮件关闭时邀请成功，`email_sent=false` |
| 待激活账号邮箱 | 开户前未验证，开户完成后标记已验证 |
| 平台端构建 | 通过 |
| 租户端构建 | 通过 |
| 浏览器邮件设置页 | 表单、菜单、保存/测试入口正常，无控制台错误 |
| 健康检查与两端入口 | 200 |

## 未验证 / 后续

- 尚未使用真实 QQ 授权码发送真实邮件；需运营在页面配置授权码后测试。
- 未实现 Outbox Worker、自动重试、退信处理和发送量统计。
- 未实现邀请邮件重发和邮件频率限制。
- 未实现邮件模板管理与多语言。
- 同步发送可能增加邀请接口耗时；后续应迁移到 Outbox。
- `MAIL_SETTINGS_KEY` 必须稳定保存；丢失或更换后，已保存的授权码无法解密。
- 未执行 Flyway CLI 原生 validate/migrate。
