# 056 租户所有者交接

- 日期：2026-12-13
- 实现批次：P0 第 5 步，租户所有者交接
- 关联设计文档：[04 租户与组织](../04-tenant-organization-design-final.md)、[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)
- 关联实现记录：[054 RBAC 防提权](054-rbac-anti-escalation.md)

## 实现范围

- 新增 `tenant.ownership_transfers`。
- 当前所有者发起交接请求。
- 目标成员本人接受后切换所有者。
- 所有者角色同步：旧所有者撤销 `tenant_owner`，新所有者获得该角色。
- 发起与接受均要求最近 5 分钟内完成完整认证。
- 所有者可取消待处理交接。
- 交接事件写入 `tenant.organization_events`。
- 租户端设置页增加所有权交接卡片。

不包含：平台受控强制转移、双人审批、所有者失联恢复。

## 设计依据与契约选择

- 文档 04：所有者交接由当前有效所有者发起，目标必须是同租户 active 成员且全局账号有效；双方近期完整认证；目标本人接受。
- 交接有效期 24 小时；每租户同时最多一个 pending 交接。
- 新旧所有者不等于普通角色，所有者角色由 `tenant.sync_owner_role` 受控同步。
- 旧所有者保留其他普通角色；不自动退出成员身份。
- 交接只能通过 `tenant:ownership:transfer` 权限发起，该权限仅授予 `tenant_owner`，不下放 `tenant_admin`。
- 接受不需要普通权限，而是校验当前成员就是交接目标。

## 落地内容

### 数据库

- `database/migrations/V054__tenant_ownership_transfers.sql`
  - `tenant.ownership_transfers`
  - `tenant:ownership:transfer` 权限
  - 现有 owner 角色授权
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户 owner 角色初始化交接权限。
- `database/repeatable/R__086_tenant_ownership.sql`
  - `tenant.session_recently_authenticated`
  - `api_tenant.get_ownership`
  - `api_tenant.initiate_ownership_transfer`
  - `api_tenant.accept_ownership_transfer`
  - `api_tenant.cancel_ownership_transfer`

### 后端

- `server/src/modules/tenant/repository.js`
- `server/src/modules/tenant/routes.js`
- `server/src/modules/tenant/schemas.js`
- `server/src/shared/errors.js`
  - `TRANSFER_NOT_FOUND`、`TRANSFER_UNAVAILABLE`、`TRANSFER_EXPIRED`
- 接口：
  - `GET /api/tenant/tenants/:tid/ownership`
  - `POST /api/tenant/tenants/:tid/ownership/transfer`
  - `POST /api/tenant/tenants/:tid/ownership/accept`
  - `POST /api/tenant/tenants/:tid/ownership/cancel`

### 前端

- `web-tenant/src/api/tenant.js`
- `web-tenant/src/views/Settings.vue`
  - 当前所有者展示
  - 目标成员选择
  - 发起、接受、取消交接
  - 接受后刷新成员身份与权限

### 测试

- `server/tests/tenant-ownership.test.js`
  - 自己交接给自己返回 422。
  - 所有者发起交接。
  - 目标可见并可接受。
  - 非目标接受返回 `TRANSFER_UNAVAILABLE`。
  - 接受后租户 owner、owner 角色同步。
  - 旧所有者失去交接权限。
  - 新所有者发起并取消交接。
  - 组织事件写入。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过 |
| 迁移幂等 | 通过 |
| 所有者交接测试 | 通过 |
| 前端构建 | 通过 |
| 浏览器设置页 | 所有权卡片正常，无控制台错误 |
| 健康检查与两端入口 | 200 |

## 未验证 / 后续

- 平台受控强制转移和双人审批未实现。
- 交接过期只在实际访问时判定，未运行定时清理。
- 旧所有者的普通角色保留策略固定为保留，尚未提供可配置规则。
- 未执行 Flyway CLI 原生 validate/migrate。
