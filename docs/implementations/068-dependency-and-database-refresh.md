# 068 前端依赖升级与本地数据库重建

- 日期：2026-12-14
- 实现批次：前端依赖升级、本地开发数据库刷新
- 关联设计文档：[09 前端设计](../09-frontend-design-final.md)、[01 数据库基础](../01-database-foundation-final.md)、[036 本地全新安装](036-local-fresh-install-bootstrap.md)

## 实现范围

- 将 `web-platform`、`web-tenant` 的运行时与构建依赖升级到当前最新版本，包括三个主版本升级。
- 重新安装 workspace 依赖，补齐此前缺失的 `@simplewebauthn/*` 包。
- 检查本地数据库 `mtap-sql` 的迁移历史与实际对象，重建数据库后完整执行迁移与开发种子。

不包含：后端依赖升级、页面交互手工验收、Flyway CLI 原生执行、生产环境变更。

## 设计依据与契约选择

- 依赖版本按 npm registry 最新稳定版更新，保持仓库现有的精确版本锁定风格。
- 主版本升级依据：
  - `vue-router` 5 合并 unplugin-vue-router，官方说明未使用文件路由时无破坏性变更。
  - `pinia` 4 仅技术上破坏：ESM only，并要求显式安装 `@vue/devtools-api`。本批新增该依赖（8.2.1，与 peer 要求一致）。
  - `vite` 8 要求 Node.js `^20.19.0 || >=22.12.0`，本机 Node.js 24.19.0 满足；项目仅使用 `defineConfig` 与 Vue 插件，未使用被移除的 API。
  - `@simplewebauthn/browser` 14 提高最低 Node 到 22，`startRegistration`/`startAuthentication` 调用方式保持兼容；现有 `optionsJSON` 用法无需修改。
- 数据库更新采用“空库重建”而不是在漂移库上继续增量迁移：
  - `mtap_meta.dev_migrations` 只有 15 条记录（截至 `V010` / `R__040`），但库中已存在 `V014`、`V017`、`V019`、`V020` 等版本创建的对象，说明历史环境被手工或部分方式改写过。
  - 直接在漂移库继续执行会在 `V011` 因已存在的 RLS 策略失败，增量修复需要逐版本比对，成本与风险都高于重建。
  - 重建前已用 `pg_dump -Fc` 备份，备份文件位于 `C:\Users\FTI-HB71\AppData\Local\Temp\opencode\mtap-sql-before-update-20261214.dump`（不在仓库内，约 310 KB）。
  - 重建时显式使用 `ENCODING 'UTF8' TEMPLATE template0`。本机 PostgreSQL 模板库默认编码为 WIN1252，直接 `CREATE DATABASE` 会让迁移脚本中的中文注释报编码错误。

## 落地内容

### 前端依赖

| 依赖 | 旧版本 | 新版本 | 类型 |
| --- | --- | --- | --- |
| `vue` | 3.5.47 | 3.5.47 | 运行时 |
| `vue-router` | 4.6.5 | 5.7.1 | 运行时（主版本） |
| `pinia` | 3.0.4 | 4.1.0 | 运行时（主版本） |
| `@vue/devtools-api` | 未声明 | 8.2.1 | 运行时（pinia 4 peer） |
| `element-plus` | 2.14.9 | 2.14.9 | 运行时 |
| `axios` | 1.22.0 | 1.22.0 | 运行时 |
| `@simplewebauthn/browser` | ^13.2.2 | 14.2.0 | 运行时（主版本） |
| `vite` | 7.3.8 | 8.4.2 | 构建（主版本） |
| `@vitejs/plugin-vue` | 6.1.1 | 6.1.1 | 构建 |

- `web-platform/package.json`、`web-tenant/package.json`：版本与新增依赖。
- `package-lock.json`：workspace 统一锁文件；同时补齐了 `node_modules` 中缺失的 `@simplewebauthn/browser`、`@simplewebauthn/server`。
- 未修改前端业务代码；现有 router、pinia、WebAuthn 调用在新版本下保持兼容。

### 数据库

- 未新增或修改迁移脚本，数据库结构与 `V001`–`V069`、`R__010`–`R__100` 保持一致。
- 本地 `mtap-sql` 重建流程：
  1. `pg_dump` 备份漂移库。
  2. `DROP DATABASE` / `CREATE DATABASE ... ENCODING 'UTF8' TEMPLATE template0`。
  3. `npm run db:migrate`：bootstrap + 全部 Versioned + Repeatable，共 121 条迁移记录。
  4. `DEV_PASSWORD=... npm run db:seed:dev`：生成 `devadmin`、`devmember`、`dev-tenant`。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 依赖安装 | `npm install` | 通过；新增 84、移除 14、变更 3，238 包 |
| 版本核对 | `npm ls vue vue-router pinia element-plus axios @simplewebauthn/browser @vue/devtools-api vite @vitejs/plugin-vue --depth=1` | 两端均为上表新版本，无 peer 冲突 |
| 全新迁移 | `npm run db:migrate` | 通过；bootstrap、V001–V069、R__010–R__100 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；0 条 APPLY，121 条全部 SKIP |
| 数据库编码 | `show server_encoding` | UTF8 |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过；`devadmin` / `devmember` / `dev-tenant` |
| 后端测试（首轮） | `DEV_PASSWORD=... npm test` | 23/24；`mail-settings` 因未设置 `MAIL_SETTINGS_KEY` 返回 503 |
| 后端测试（补密钥） | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 24/24 通过 |
| 平台端构建 | `npm run build -w web-platform` | 通过；仅有既有的 >500 kB chunk 告警 |
| 租户端构建 | `npm run build -w web-tenant` | 通过；仅有既有的 >500 kB chunk 告警 |
| 健康检查 | `GET /health/live`、`GET /health/ready` | 200 / 200 |
| 平台端入口 | `vite preview` + `GET http://127.0.0.1:5175/` | 200 |
| 租户端入口 | `vite preview` + `GET http://127.0.0.1:5174/` | 200 |
| 开发服务器 | `npm run dev -w web-platform` / `-w web-tenant`，请求 `/`、`/src/main.js`、`/src/router/index.js` | 两端均 200，Vite 8 模块转换正常 |
| 平台登录与菜单 | 经 5175 代理登录并 `GET /api/platform/me` | 200；19 个菜单、59 项权限 |
| 租户登录 | 经 5174 代理登录 `devadmin`（audience=tenant） | 200 |

验证使用的 `MAIL_SETTINGS_KEY` 为运行时随机生成，仅用于测试进程，未写入任何文件或数据库。

后端契约测试会创建临时租户与账号。验证完成后已再次重建数据库并重新执行迁移与种子，当前 `mtap-sql` 为干净种子状态：121 条迁移记录、2 个账号（`devadmin` / `devmember`）、1 个租户（`dev-tenant`）、1 个租户成员。

## 未验证 / 后续

- **本地数据库已重建，原有开发数据不再保留**：19 个租户、3 个账号等旧数据仅存在于上述备份文件；需要时可从 dump 恢复到其他数据库后手工比对，不能直接覆盖当前 `mtap-sql`。
- 未在浏览器中手工验收页面交互（路由跳转、侧边栏、主题、WebAuthn 注册/登录）；生产构建与代理接口已验证。
- 未执行 Flyway CLI 原生 `validate/migrate`；本地仍使用 `database/scripts/migrate.mjs`。
- `npm audit` 仍报告两个后端依赖问题，未在本批处理：
  - `@simplewebauthn/server@13.2.2`（低危，注册验证信任链不足，修复需升到 14.x）。
  - `nodemailer@6.x`（高危，多项 SMTP/地址解析问题，修复需升到 10.6.7）。
  - 两者均属后端依赖升级，涉及独立回归（WebAuthn 验证、邮件发送），建议下一批单独处理。
- `CREATE DATABASE` 默认继承本机 WIN1252 模板编码的问题未写入脚本；其他机器重建时仍需显式指定 UTF8。
