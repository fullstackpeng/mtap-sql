# 051 P0 安全基线：CSRF、限流与安全响应头

- 日期：2026-12-13
- 实现批次：P0 安全基线（CSRF、接口限流、安全响应头）
- 关联设计文档：[02 统一认证](../02-auth-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

本批实现：

- Refresh/Logout 的 CSRF 双提交校验。
- 登录、刷新、登出接口限流。
- 全局接口基础限流。
- API 安全响应头。
- 前端自动读取 `csrf_token` Cookie 并附加到 refresh/logout 请求。
- 认证契约测试补充 CSRF 与安全头断言。

不包含：MFA/WebAuthn、数据库共享限流、生产级 WAF、验证码、登录失败锁定。

## 设计依据与契约冲突

- 文档 02：Refresh Token 必须校验 Origin 与 CSRF；本批采用双提交 Cookie：`csrf_token` 非 HttpOnly Cookie + `X-CSRF-Token` 请求头。
- 文档 10：认证关键限流由数据库共享状态保障，多实例本地限流仅作辅助。本批使用 `@fastify/rate-limit` 的进程内存限流；多实例共享限流仍待实现。
- 登录接口限制 20 次/分钟/IP，刷新与登出 60 次/分钟/IP，全局 600 次/分钟；后续可按生产流量调整。
- 安全响应头只作用于 API；前端静态资源由 Vite/反向代理负责。
- 未实现 MFA，因此 CSRF/限流是本轮 P0 安全基线，不宣称认证安全已完整达标。

## 落地内容

### 后端

- `server/src/modules/auth/service.js`
  - 登录、刷新设置 `csrf_token` Cookie。
  - 刷新、登出校验 Cookie 与 `X-CSRF-Token` 一致。
  - 登出清理 CSRF Cookie。
- `server/src/modules/auth/routes.js`
  - 登录、刷新、登出接口级限流。
- `server/src/plugins/security.js`（新增）
  - 全局限流。
  - `X-Content-Type-Options`、`X-Frame-Options`、`Referrer-Policy`、`Permissions-Policy`、COOP/CORP、CSP。
  - 生产环境 HSTS。
- `server/src/app.js`
  - 注册安全插件。
- `server/src/shared/errors.js`
  - 新增 `CSRF_INVALID`。
- `server/package.json`
  - 新增 `@fastify/rate-limit`。
- `server/tests/contract/auth.test.js`
  - 覆盖缺少 CSRF 返回 403、正常刷新、安全响应头。

### 前端

- `web-platform/src/utils/http.js`
- `web-tenant/src/utils/http.js`
  - 读取 `csrf_token` Cookie；
  - refresh/logout POST 自动附加 `X-CSRF-Token`。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；12/12，无跳过 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| CSRF 缺失 | 刷新请求不带 `X-CSRF-Token` | 返回 403 `CSRF_INVALID` |
| CSRF 正常 | 带 Cookie 与请求头刷新 | 返回 200，旋转 refresh/csrf |
| 安全响应头 | 登录响应头 | `nosniff`、`DENY` 等存在 |
| 前端刷新页面 | 平台端登录后直接刷新 `/platform/tenants` | 页面保持登录，无 403/401 |
| 浏览器 Cookie | 登录后 | `csrf_token` 可被前端读取，refresh Cookie 仍 HttpOnly |

## 未验证 / 后续

- 未验证真实 20 次/分钟登录限流触发（测试数量低于阈值）。
- 多实例共享限流、登录失败锁定、验证码尚未实现。
- MFA/WebAuthn 仍未实现，近期认证仍使用 15 分钟 `authenticated_at`。
- 生产 CSP 需结合前端静态资源与反向代理再评估。
- 未执行 Flyway CLI 原生 validate/migrate。
