# 003 后端

- 日期：2026-12-10
- 实现批次：后端（五步实施顺序的第 3 批）
- 关联设计文档：[10 后端架构](../10-backend-architecture-design-final.md)、[02 统一认证](../02-auth-design-final.md)、[09 前端设计](../09-frontend-design-final.md)

## 实现范围

实现最小可运行后端，不实现产品、订阅、系统公共能力与审计查询：

- Fastify 应用工厂 `buildApp` 与独立启动入口 `main.js`。
- `auth / platform / tenant` 三个 `pg.Pool`，分别连接 `mtap-sql` 上对应运行时角色。
- 请求上下文（服务端生成 request_id）、统一错误映射、Pino 日志脱敏。
- 认证模块：登录、me、刷新、登出；Argon2id 密码校验；32 字节 token 仅存摘要；HttpOnly Cookie。
- 平台模块 `GET /api/platform/me`；租户模块 `GET /api/tenant/tenants`、`GET /api/tenant/tenants/:tid/membership`。
- 健康检查：存活与就绪分离。
- `node:test` + `app.inject` 契约测试示例。

## 设计依据与契约冲突

- 采用文档 10 的模块结构 `routes.js / schemas.js / service.js / repository.js`；routes 不拼 SQL，repository 只调固定 API 函数。
- 统一响应 `{code, data, request_id}`；错误映射 400/401/403/404/409/422/429/500/503；错误响应不暴露 SQL 文本、堆栈或敏感字段。
- 三连接池分别使用 `auth_api / platform_api / tenant_api`，应用不直读业务表、不以超管或 owner 连接。
- Access token 只在内存，refresh token 在 `Secure/HttpOnly/SameSite=Strict` Cookie；平台/租户 Cookie 名称独立。
- 文档要求刷新/登出同时做 Origin 与 CSRF 校验。本批实现 Origin 校验；CSRF token 双提交机制留待后续批次，属于未验证项，不将其伪装为已完成。
- 本批函数签名来自 `database/README.md`；文档 10 中的调用示例为示意，以本仓库实际签名为准。

## 落地内容

- `server/package.json`
- `server/src/config/index.js`、`src/plugins/{db,request-context,errors}.js`
- `server/src/shared/{tokens,password,errors,schemas}.js`
- `server/src/modules/health/routes.js`
- `server/src/modules/auth/{schemas,repository,service,routes}.js`
- `server/src/modules/platform/{schemas,repository,routes}.js`
- `server/src/modules/tenant/{schemas,repository,routes}.js`
- `server/src/app.js`、`server/src/main.js`
- `server/tests/contract/health.test.js`、`server/tests/contract/auth.test.js`

关键决策：

- `buildApp({ config, pools, logger })` 支持依赖注入，便于 `app.inject` 测试。
- 业务失败以数据库返回的 `{ok:false,error}` 结构化结果提交后映射为 HTTP 错误；Node 侧不抛异常来回滚安全事件。
- Cookie `secure` 在本地开发为 false，生产必须为 true；通过 `NODE_ENV` 控制。
- 刷新请求使用独立 axios 客户端（前端实现），不进入自动重试。

## 验证

已在 005「运行验证」批次实际执行，结果见 [005 运行验证](005-run-verification.md)：

- `npm test`：4/4 通过；health 存活、依赖不可用 503、登录→me→refresh→logout 全链路、错误密码 401 均通过。
- 错误响应只包含 `{code,data,request_id}`，未泄露 SQL、堆栈或 token。
- 验证中修复：V007 补充 `user_agent` 列、5xx 业务码保留、refresh 空 Body Schema 移除、Fastify LogController 弃用告警消除、Fastify 5 的 `logger` 改为配置对象而非 Pino 实例（启动时发现的缺陷）。
- 未验证：CSRF 双提交、MFA、生产 Origin/Cookie Secure 配置。

## 后续

- 004：两端 Web 使用本批接口完成登录与主框架。
- 005：安装依赖、迁移、种子、运行测试与构建。
