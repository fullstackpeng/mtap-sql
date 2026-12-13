# 054 P0 租户 RBAC 防提权完整性

- 日期：2026-12-13
- 实现批次：P0 第 4 步，租户 RBAC 防提权与数据范围包含校验
- 关联设计文档：[06 租户 RBAC V1.1](../06-tenant-rbac-isolation-design-final-v1.1.md)、[04 租户与组织](../04-tenant-organization-design-final.md)
- 关联实现记录：[053 普通成员邀请](053-tenant-invitations.md)

## 实现范围

本批实现：

- 非所有者配置角色权限时，逐权限校验授权人是否拥有该权限。
- 校验数据范围包含关系，禁止授予高于自身的数据范围。
- 禁止授予不可转授权限。
- 成员角色分配时逐角色校验其权限集合是否在授权人可转授范围内。
- 部门类数据范围还校验目标成员是否落在授权人可见范围内。
- 禁止修改自身角色。
- 禁止向 pending/removed 成员分配角色。
- 非所有者重新启用或恢复角色时，校验角色权限集合是否在其可转授范围内。
- 所有者保留受控治理能力，但仍不能通过成员授权修改所有者角色。

不包含：角色审批流、租户级默认角色配置、权限目录动态注册、所有者交接。

## 设计依据与契约选择

- 文档 06：角色权限与成员授权必须校验操作者自身权限；数据范围不得超出操作者有效范围；不可转授权限只能由所有者配置。
- 数据范围顺序采用 `none < self < department < department_tree < all`；`custom_departments` 要求授权人拥有 `all`，或其自定义部门集合是目标集合的超集。
- `department_tree` 与 `custom_departments` 的混合范围无法可靠比较时采取更严格策略：不允许用自定义部门集合替代部门树授权。
- 部门类数据范围的角色分配给成员时，目标成员必须落在授权人的数据范围内，避免把不可见部门的权限转授出去。
- 所有者是租户治理最高权限来源，可配置任意权限；但所有者角色本身仍由所有权流程维护，不能通过普通成员授权修改。
- 非所有者不能修改自身角色，避免自助提权。

## 落地内容

### 数据库

- `database/repeatable/R__084_tenant_rbac_escalation_helpers.sql`（新增）
  - `tenant.scope_rank`
  - `tenant.actor_permission_scope`
  - `tenant.can_grant_data_scope`
  - `tenant.role_grantable_by_actor`
  - `tenant.role_assignable_to_member`
- `database/repeatable/R__072_tenant_rbac_management.sql`
  - `replace_role_permissions`
    - 非所有者逐权限校验可转授性与数据范围包含。
  - `update_role`
    - 非所有者重新启用角色时校验角色权限集合。
  - `restore_role`
    - 非所有者恢复启用角色时校验角色权限集合。
  - `replace_member_roles`
    - 禁止自身角色变更。
    - 拒绝 pending/removed 成员。
    - 非所有者逐角色校验可分配性与目标成员数据范围。
- `database/README.md`
  - 补充防提权辅助函数说明。

### 后端

本批为数据库授权规则强化，HTTP 接口与前端页面契约不变；已有错误码继续使用：

- `PERMISSION_ESCALATION`
- `SELF_ROLE_CHANGE`
- `OWNER_PROTECTED`
- `BUILTIN_ROLE_PROTECTED`
- `STATE_CONFLICT`

### 测试

- `server/tests/tenant-rbac-escalation.test.js`（新增）
  - 非所有者授予 `all` 数据范围失败。
  - 非所有者授予自身没有的权限失败。
  - 非所有者授予等于自身范围的数据范围成功。
  - 非所有者启用高权限停用角色失败。
  - 非所有者修改自身角色失败。
  - 非所有者把 `all` 范围角色分配给成员失败。
  - 非所有者把部门范围角色分配给其他部门成员失败。
  - 所有者可以分配高权限角色并授予 `all` 数据范围。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 空库全新迁移 | 删除并重建 `mtap-sql` 后 `npm run db:migrate` | 通过；V001–V053、R__010–R__084 全部 APPLY |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；91 条记录全部 SKIP |
| 开发种子 | `DEV_PASSWORD=... npm run db:seed:dev` | 通过 |
| 后端契约测试 | `DEV_PASSWORD=... npm test` | 通过；15/15，无跳过 |
| 数据范围提权 | 非所有者给角色授予 `member:list` 的 `all` 范围 | 403 `PERMISSION_ESCALATION` |
| 权限提权 | 非所有者授予自身没有的 `department:delete` | 403 `PERMISSION_ESCALATION` |
| 合法授权 | 非所有者授予与自身相同的 `department` 范围 | 200 |
| 角色启用提权 | 非所有者启用含高权限的停用角色 | 403 `PERMISSION_ESCALATION` |
| 自身角色 | 非所有者替换自己的角色 | 403 `SELF_ROLE_CHANGE` |
| 跨部门分配 | 非所有者把部门范围角色分配给其他部门成员 | 403 `PERMISSION_ESCALATION` |
| 所有者治理 | 所有者分配高权限角色、授予 `all` 范围 | 200 |
| 平台端构建 | `npm run build -w web-platform` | 通过 |
| 租户端构建 | `npm run build -w web-tenant` | 通过 |
| 浏览器角色页 | 租户端 `/roles` | 正常，无控制台错误 |
| 浏览器成员授权页 | 租户端 `/grants` | 正常，无控制台错误 |
| 健康检查 | `/health/live`、`/health/ready` | 200 |
| 前端入口 | `5173`、`5174` | 200 |

验证完成后数据库已恢复为干净种子状态。

## 未验证 / 后续

- 未实现角色变更审批或双人复核。
- 未实现租户级默认最小角色配置，邀请仍固定分配 `tenant_member`。
- 自定义部门与部门树混合范围采用保守拒绝策略，尚未实现完整集合包含算法。
- 前端仍展示全部权限目录，实际可授权范围由服务端校验；后续可按授权人范围过滤展示。
- 未执行 Flyway CLI 原生 validate/migrate。
