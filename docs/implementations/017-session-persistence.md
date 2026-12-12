# 017 平台端刷新页面保持登录与令牌过期处理

- 日期：2026-12-12
- 实现批次：登录态恢复、自动续期与过期提示（独立批次）
- 关联实现记录：[016 折叠态菜单图标居中修正](016-menu-icon-center-fix.md)

## 问题与根因

用户反馈“一刷新页面就会主动退出”。用 curl 与 Chrome DevTools Protocol 实测后确认有两个叠加原因：

1. **Origin 校验不匹配**：后端 `assertOrigin` 只接受 `config.origins.platform`（默认 `http://127.0.0.1:5173`），而 web-platform 因 5173 被其他项目占用实际运行在 5175。刷新页面的静默刷新返回 `403 ORIGIN_MISMATCH`，前端按刷新失败清空会话。
   - 实测：Origin `5175` → 403；Origin `5173` → 200。
2. **初始化顺序错误**：`main.js` 原先先 `app.use(router)` 再 `attachAuth(...)`。首次导航守卫会立即恢复会话并请求用户信息，但此时 `http.js` 的 token 读取器还是默认的 `() => null`，`/api/auth/me` 未带 Authorization 返回 401，守卫清空状态并跳回登录页。
   - 实测：浏览器内直接 `POST /api/auth/refresh` 返回 200，但刷新后仍停在 `/login`，无任何 `/api/auth/refresh` 请求由守卫发出（在 `/login` public 路由下不会恢复）；进首页后刷新仍未恢复，符合该顺序问题。

## 实现范围

- 本地开发配置：`server/.env` 设置 `PLATFORM_ORIGIN=http://127.0.0.1:5175`，与开发端口一致；生产仍使用部署时配置，不放宽 Origin 校验。
- `main.js`：把 `attachAuth` 与过期定时器移到 `app.use(router)` 之前；新增过期回调，提示“登录已过期，请重新登录”，清空 Store 并回到登录页。
- `stores/auth.js`：新增 `expiresAt` 状态，`applyTokens` 保存后端返回的 `expires_at`，`clear` 一并清理。
- `utils/http.js`：导出 `refreshSession()`（single-flight），刷新失败统一调用 `onExpired`；`attachAuth` 第三个参数由 logout 回调改为过期回调。
- 过期前 60 秒主动续期，续期成功后依据新的 `expires_at` 重新排程。

接口签名变更：
- `attachAuth(tokenGetter, refreshedHandler, expiredHandler)`
- 新增 `refreshSession(): Promise<AxiosResponse>`

## 设计依据与契约冲突

- 文档 02：Access Token 仅内存保存，Refresh Token 为 HttpOnly Cookie；刷新失败可重新登录；严格轮换，响应丢失需重新登录。本批未改存储位置与轮换语义。
- 文档 09：刷新页面先恢复会话再取用户信息；401 只触发一次刷新；跨标签页协调刷新。本批完成单标签页的恢复、一次刷新与主动续期；跨标签页 Web Locks/BroadcastChannel 仍未实现，见“未验证/后续”。
- Origin 校验保持严格，仅通过配置匹配实际开发端口，不在代码里放行任意 Origin。
- 无数据库迁移、无业务接口变更。

## 落地内容

- `server/.env`（本地开发配置，已 gitignore）
- `web-platform/src/main.js`
- `web-platform/src/stores/auth.js`
- `web-platform/src/utils/http.js`

数据库迁移版本：无。

## 验证

用 Chrome Headless + CDP 在真实页面执行：

- 登录 → 进入首页：`url=/`、`hasLayout=true`、`token=true`、`expiresAt` 有值。
- 刷新首页：`url=/`、`hasLayout=true`、`token=true`，会话保持，未被登出。
- 清掉 Refresh Cookie 后触发业务请求：`url=/login`、`token=false`，出现提示“登录已过期，请重新登录”。
- 把 `expiresAt` 调为当前时间 +70 秒：约 10 秒后 token 自动更换，`TOKEN_CHANGED=true`。
- 直接 HTTP 校验：Origin 5175 刷新 200、Origin 5173 刷新 403（配置生效）。

命令验证：
- `npm test`（server）：2 pass / 0 fail / 3 skipped（skip 为仓库既有状态）。
- `npm run build`（web-platform）：通过，1710 modules，5.50s；告警与改动前一致。

测试代码示例（实测核心逻辑，未引入测试框架）：

```js
// 首页刷新后应仍保持登录
await page.reload();
expect(location.href).toBe('http://127.0.0.1:5175/');
expect(document.querySelector('.app-aside')).not.toBeNull();
```

## 未验证 / 后续

- 未等待真实的 1 小时 Access Token 到期，自动续期通过改写 `expiresAt` 模拟验证。
- 文档 09 要求的跨标签页 Web Locks + BroadcastChannel 协调未实现；多标签页同时刷新仍可能因严格轮换导致一方重新登录，另起批次处理。
- 会话过期时业务页面的 catch 仍可能额外弹出原始错误码（如 `INVALID_REFRESH_TOKEN`），主提示“登录已过期，请重新登录”已出现；如需统一为单一提示，另起批次。
- web-tenant 未改动；其开发端口 5174 与默认 Origin 一致，但过期提示/主动续期逻辑尚未同步。
