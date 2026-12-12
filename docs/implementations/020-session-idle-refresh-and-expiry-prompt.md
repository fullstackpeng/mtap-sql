# 020 会话空闲续期与过期提示

- 日期：2026-12-12
- 实现批次：会话期限修复与过期提示（独立批次）
- 关联实现记录：[017 平台端刷新页面保持登录与令牌过期处理](017-session-persistence.md)

## 问题与根因

用户反馈“刷新页面直接退出，且没有提示”。核对后确认两点：

1. 平台端会话按文档 02 / R__010 的定义：Access Token 10 分钟、空闲期限 30 分钟、绝对期限 12 小时、Refresh Cookie 12 小时。但 `api_auth.refresh_session` 在刷新时只更新 `last_seen_at` 和 `access_token_hash`，**没有续期 `idle_expires_at`**，导致即使持续刷新，登录后固定 30 分钟仍会被判 `SESSION_INVALID`。
2. 路由守卫 `silentRefresh()` 失败时直接 `return { name: 'login' }`，没有任何提示；`fetchMe()` 失败也只是静默清理。因此用户看到的是“无提示直接退出”。

## 实现范围

- 数据库（Repeatable）：`api_auth.refresh_session` 刷新成功时，按受众续期 `idle_expires_at`（平台 30 分钟 / 租户 7 天），并用 `least(...)` 保证不超过会话绝对期限 `expires_at`。
- 前端：新增非敏感会话标记 `platform.session-active`，仅表示“本浏览器曾建立会话”，不存储令牌；`applyTokens` 时置位，`clear` 时清除。
- 路由守卫：`silentRefresh` 或 `fetchMe` 失败且存在会话标记时，弹出 `登录已过期，请重新登录` 提示后再跳登录页；首次访问（无标记）不提示。

## 设计依据与契约冲突

- 文档 02 定义“空闲期限 30 分钟”，语义应为无活动超时；刷新属于会话活动，续期空闲时间符合该契约，未改变 10/30 分钟、12 小时等参数。
- 函数签名未变，属于兼容实现，放在 Repeatable 脚本 `R__010_auth_functions.sql`，未改动已发布 Versioned 迁移。
- 文档 09 要求 Access Token 仅内存、禁止 localStorage 存令牌；本批新增的 localStorage 标记只是布尔状态，不是令牌或敏感业务数据。
- 无接口签名变更；不存在跨阶段契约冲突。

## 落地内容

- `database/repeatable/R__010_auth_functions.sql`：`refresh_session` 续期 `idle_expires_at`。
- `web-platform/src/utils/session-flag.js`（新增）：会话标记读写。
- `web-platform/src/stores/auth.js`：`applyTokens` / `clear` 维护标记。
- `web-platform/src/router/index.js`：过期提示与清理。

数据库迁移版本：无 Versioned 变更；Repeatable `R__010` 已更新，本地库已用 psql 重新应用。

## 验证

- 直接用真实 HTTP 验证数据库续期：登录 → 将该会话 `idle_expires_at` 改为 1 分钟后 → 调用 `/api/auth/refresh`：
  - 刷新前空闲时间 `09:57:40`，刷新后 `10:26:40`（重置为 30 分钟后），刷新返回 200。
- Chrome Headless + CDP 验证过期提示：登录（标记写入 `1`）→ 清除浏览器 Cookie → 刷新页面：`url=/login`、标记被清除、提示 `["登录已过期，请重新登录"]`。
- 新登录 → 刷新页面仍保持登录（与 017 一致，未回归）。
- `npm run build`（web-platform）：通过，1718 modules，5.64s；告警与改动前一致。
- `npm test`（server）：2 pass / 0 fail / 3 skipped（skip 为仓库既有状态）。

测试代码示例（实测核心逻辑，未引入测试框架）：

```js
// 刷新后空闲截止时间应被续期到 30 分钟后
expect(new Date(idleAfter) - new Date(idleBefore)).toBeGreaterThan(29 * 60 * 1000);
// 过期后刷新应跳登录并提示
expect(messages).toContain('登录已过期，请重新登录');
```

## 未验证 / 后续

- 未安装 Flyway CLI，未做 Flyway 全新安装与历史版本升级验证；本地 Repeatable 函数已用 psql 重新应用并实测。
- 未等待真实 30 分钟空闲到期，改为直接改写数据库时间模拟；到期自动提示逻辑已覆盖。
- 租户端未同步过期提示与会话标记；如需另起 `021-*.md`。
- 严格轮换下，多标签页并发刷新仍可能有一方被踢下线（文档 09 已列为明确取舍），跨标签页 Web Locks 协调仍未实现。
