# 057 租户审计与统一审计查询

- 日期：2026-12-13
- 实现批次：P0 第 6 步，租户操作审计与统一审计查询补全
- 关联设计文档：[08 日志与审计](../08-logging-audit-design-final.md)
- 关联实现记录：[053 普通成员邀请](053-tenant-invitations.md)、[056 所有者交接](056-owner-handover.md)

## 实现范围

- 新增 `tenant:audit:list` 权限，授予 owner、admin、auditor。
- 新增租户端统一审计查询：
  - `tenant.organization_events`
  - `tenant.rbac_events`
  - `billing.subscription_events`
- 新增租户端「审计事件」页面与菜单。
- 平台统一审计查询扩展租户组织事件、租户 RBAC 事件和订阅事件来源。
- 平台统一审计可通过 `platform:audit:list` 查看新增来源。

不包含：审计导出、归档、保留策略、保全流程、跨租户访问理由字段。

## 设计依据与契约选择

- 文档 08：统一查询使用固定 `UNION ALL` 投影，返回 `source_code/source_id/created_at/event_type/outcome/actor/target/request_id`；缺失字段返回 null。
- 租户端仅查询本租户事件；平台跨租户审计使用 `platform:audit:list`。
- 现有事件表保留，不做改名或复制写入。
- 组织事件和 RBAC 事件没有独立 outcome 字段，统一投影为 `success`。
- 默认查询最近 7 天，最长 31 天，limit 最大 200，使用 `(created_at, source_code, source_id)` 游标。
- 租户审计权限是基础管理能力，不依赖产品权益；普通成员默认不授予。

## 落地内容

### 数据库

- `database/migrations/V055__tenant_audit_query.sql`
  - `tenant:audit:list`
  - owner/admin/auditor 授权
  - 租户菜单 `tenant.audit.events`
  - `tenant.rbac_events` 平台只读策略与授权
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - 新租户初始化审计权限。
- `database/repeatable/R__087_tenant_audit_query.sql`
  - `api_tenant.list_audit_events`
- `database/repeatable/R__052_audit_query.sql`
  - 平台统一审计增加租户组织和 RBAC 事件、订阅事件来源。

### 后端

- `server/src/modules/tenant/repository.js`
  - `listAuditEvents`
- `server/src/modules/tenant/routes.js`
  - `GET /api/tenant/tenants/:tid/audit-events`
- `server/src/modules/tenant/schemas.js`
  - 审计查询参数校验。

### 前端

- `web-tenant/src/api/tenant.js`
  - `listAuditEvents`
- `web-tenant/src/views/AuditEvents.vue`（新增）
  - 时间范围、结果、事件编码筛选
  - 游标“加载更多”
  - 事件详情抽屉
- `web-tenant/src/router/index.js`
  - `/audit` 路由。

### 测试

- `server/tests/tenant-audit.test.js`（新增）
  - 租户审计包含 RBAC 事件。
  - 平台统一审计包含租户 RBAC 事件。
  - 普通成员查询审计返回 `PERMISSION_DENIED`。
  - 审计员角色可以查询。

## 验证

| 检查 | 结果 |
| --- | --- |
| 空库全新迁移 | 通过 |
| 迁移幂等 | 通过 |
| 租户审计测试 | 通过 |
| 平台统一审计来源 | 通过 |
| 前端构建 | 通过 |
| 浏览器审计页 | 菜单、列表、筛选、详情正常，无控制台错误 |
| 健康检查与两端入口 | 200 |

## 未验证 / 后续

- 审计导出、归档、保留策略和保全流程未实现。
- 平台跨租户审计尚未要求填写访问理由。
- 租户审计暂未提供事件编码目录下拉，仅支持手工输入。
- 未执行 Flyway CLI 原生 validate/migrate。
