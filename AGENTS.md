# **数据库基础规范**

## **1.1 Schema 划分**

按照**业务职责划分 Schema，而不是按照租户划分 Schema**。

### **Schema 定义**

| Schema         | 中文名称 | 主要职责            |
| -------------- | ---- | --------------- |
| `auth`         | 身份认证 | 全局账号、认证凭证、登录会话  |
| `platform`     | 平台管理 | 平台成员、角色、权限、菜单   |
| `tenant`       | 租户管理 | 租户、成员、部门、岗位、角色  |
| `product`      | 产品管理 | 产品、功能模块、套餐、资源配额 |
| `billing`      | 订阅计费 | 订阅、订单、支付、账单     |
| `system`       | 系统管理 | 参数配置、字典、公告、文件   |
| `audit`        | 日志审计 | 登录日志、操作日志、安全事件  |
| `common`       | 公共工具 | 通用函数、公共类型、辅助方法  |
| `api_auth`     | 认证接口 | 登录、注销、会话管理函数    |
| `api_platform` | 平台接口 | 平台端对外业务函数       |
| `api_tenant`   | 租户接口 | 租户端对外业务函数       |

### **核心设计约定**

- **业务 Schema**：存放数据表、内部业务函数、视图、触发器。
- **API Schema**：只存放对外暴露的 Function、Procedure，不存放业务表。
- **common Schema**：存放无具体业务归属的公共能力。
- **public Schema**：保留，但不存放自定义业务对象，并限制普通角色的创建权限。
- **行业业务 Schema**：后续按需扩展，例如 `device`、`inventory`、`crm`，不提前创建。

### **为什么单独划分 API Schema？**

例如：

```
-- 内部业务数据
tenant.members

-- 内部业务函数
tenant.validate_member(...)

-- 对外业务接口
api_tenant.create_member(...)
```

Node.js 只能调用经过授权的 API 函数，不能直接访问内部业务表和内部函数。

这样可以将 PostgreSQL 内部结构与外部接口解耦，也方便后续通过原生 `GRANT`、`REVOKE` 建立安全边界。




## **1.2 数据库角色与权限设计**

### **数据库角色划分**

采用两类角色：可登录角色（LOGIN）和不可登录角色（NOLOGIN），将连接身份与对象所有权分离。

| 角色名称                | LOGIN | 职责               |
| ------------------- | ----- | ---------------- |
| `db_owner`          | 否     | 数据库及核心业务对象所有者    |
| `db_migrator`       | 是     | 数据库初始化、结构变更、版本迁移 |
| `auth_executor`     | 否     | 认证业务函数执行身份       |
| `platform_executor` | 否     | 平台业务函数执行身份       |
| `tenant_executor`   | 否     | 租户业务函数执行身份       |
| `auth_api`          | 是     | Node.js 认证连接账号   |
| `platform_api`      | 是     | Node.js 平台连接账号   |
| `tenant_api`        | 是     | Node.js 租户连接账号   |
| `db_readonly`       | 否     | 可选的受控只读查询角色      |

共规划 **9 个数据库角色**，不为每个租户或业务用户单独创建 PostgreSQL Role。


### **业务执行角色权限**

`executor` 角色作为业务函数所有者，持有业务函数执行所需的最小权限。

| Schema     | auth_executor | platform_executor | tenant_executor |
| ---------- | ------------- | ----------------- | --------------- |
| `auth`     | 认证相关读写        | 按需授权              | 按需授权            |
| `platform` | 必要查询          | 授权读写              | 禁止              |
| `tenant`   | 必要查询          | 租户管理相关读写          | 租户范围内读写         |
| `product`  | 禁止            | 授权读写              | 授权查询            |
| `billing`  | 禁止            | 授权读写              | 按需授权            |
| `system`   | 必要查询          | 按需授权              | 按需授权            |
| `audit`    | 写入            | 写入及授权查询           | 写入及授权查询         |
| `common`   | 执行            | 执行                | 执行              |

以上是职责规划，后续根据具体业务表逐项授权，而不是直接授予整个 Schema 的全部权限。

### **安全规范**

以下规则建议作为强制性数据库开发规范。

| 编号  | 安全规范                                   |
| --- | -------------------------------------- |
| R01 | Node.js 禁止使用超级用户连接数据库                  |
| R02 | API 登录角色禁止直接访问业务表                      |
| R03 | API 角色禁止继承 executor 角色                 |
| R04 | 业务执行角色禁止登录                             |
| R05 | 运行时角色禁止创建数据库、角色及业务对象                   |
| R06 | 业务执行角色不得拥有业务表所有权                       |
| R07 | 运行时角色及 executor 禁止拥有 BYPASSRLS         |
| R08 | 撤销 PUBLIC 默认函数执行权限，并配置默认权限             |
| R09 | SECURITY DEFINER 函数必须设置安全的 search_path |
| R10 | SQL 对象引用必须使用完整 Schema 名称               |
| R11 | 数据库迁移账号不得用于应用运行时                       |
| R12 | 所有权限变更必须纳入 SQL Migration               |

特别注意：**平台管理员也不能默认绕过 RLS。** 平台端跨租户查询应通过明确授权的业务函数和 RLS 策略实现，并记录审计日志。


## **1.3 数据库命名规范**

### **通用命名原则**

| 规范                  | 示例                          |
| ------------------- | --------------------------- |
| 全部使用小写字母            | `tenant`                    |
| 使用下划线分隔（snake_case） | `user_roles`                |
| 使用英文完整单词            | `department`                |
| 避免无意义缩写             | `permission`，而非 `perm`      |
| 避免 SQL 保留关键字        | `users`，而非 `user`           |
| 不使用双引号定义标识符         | `user_name`，而非 `"UserName"` |
| 对象引用包含 Schema       | `auth.users`                |
| 标识符不超过 63 字节        | 避免 PostgreSQL 默认截断          |

### **数据库对象命名**

建议表名统一使用**复数名词**，字段名使用单数名词，函数名使用动词开头。

| 对象类型   | 命名格式             | 示例                             |
| ------ | ---------------- | ------------------------------ |
| Schema | 业务模块             | `tenant`                       |
| 数据表    | 复数名词             | `tenant.members`               |
| 关联表    | 对象关联关系           | `tenant.member_roles`          |
| 普通视图   | `v_` + 名称        | `tenant.v_member_details`      |
| 物化视图   | `mv_` + 名称       | `tenant.mv_member_statistics`  |
| 函数     | 动词 + 对象          | `api_tenant.create_member`     |
| 存储过程   | 动词 + 对象          | `tenant.initialize_tenant`     |
| 触发器    | `trg_` + 表名 + 动作 | `trg_members_set_updated_at`   |
| 触发器函数  | `tf_` + 动作       | `common.tf_set_updated_at`     |
| 自定义类型  | `t_` + 名称        | `common.t_data_scope`          |
| RLS 策略 | `rls_` + 表名 + 用途 | `rls_members_tenant_isolation` |

不建议给普通表添加 `t_`、`tbl_` 前缀，也不建议给所有函数添加 `fn_` 前缀，因为 Schema 和对象类型已经能够表达其职责。

### **字段命名规范**

| 字段用途  | 推荐命名            |
| ----- | --------------- |
| 主键    | `id`            |
| 租户 ID | `tenant_id`     |
| 用户 ID | `user_id`       |
| 部门 ID | `department_id` |
| 父级 ID | `parent_id`     |
| 名称    | `name`          |
| 编码    | `code`          |
| 描述    | `description`   |
| 状态    | `status`        |
| 排序    | `sort_order`    |
| 创建时间  | `created_at`    |
| 更新时间  | `updated_at`    |
| 删除时间  | `deleted_at`    |
| 创建人   | `created_by`    |
| 更新人   | `updated_by`    |
| 删除人   | `deleted_by`    |
| 扩展数据  | `metadata`      |
| 版本号   | `version`       |

### **特殊字段命名**

| 类型   | 命名规则                    | 示例                |
| ---- | ----------------------- | ----------------- |
| 布尔值  | `is_` / `has_` / `can_` | `is_enabled`      |
| 时间戳  | `_at`                   | `expired_at`      |
| 日期   | `_date`                 | `start_date`      |
| 数量   | `_count`                | `member_count`    |
| 金额   | `_amount`               | `total_amount`    |
| 比率   | `_rate`                 | `discount_rate`   |
| 文件大小 | `_bytes`                | `file_size_bytes` |
| 持续时间 | 明确单位                    | `timeout_ms`      |

字段类型、是否允许 NULL、默认值等问题留到后续章节确定。

### **索引与约束命名**

统一显式命名，避免完全依赖 PostgreSQL 自动生成名称。

| 类型   | 命名格式             | 示例                             |
| ---- | ---------------- | ------------------------------ |
| 主键   | `pk_<表名>`        | `pk_members`                   |
| 外键   | `fk_<表名>_<字段>`   | `fk_members_user_id`           |
| 唯一约束 | `uq_<表名>_<字段>`   | `uq_members_tenant_id_user_id` |
| 普通索引 | `idx_<表名>_<字段>`  | `idx_members_tenant_id`        |
| 唯一索引 | `uidx_<表名>_<字段>` | `uidx_members_email`           |
| 检查约束 | `ck_<表名>_<规则>`   | `ck_members_status`            |
| 排斥约束 | `ex_<表名>_<规则>`   | `ex_bookings_time_range`       |

联合索引按照实际索引字段顺序命名，名称过长时允许使用能够表达业务含义的简化名称。

### **SQL / PL/pgSQL 代码命名**

这一部分对我们的架构尤其重要。

| 对象   | 前缀     | 示例              |
| ---- | ------ | --------------- |
| 输入参数 | `p_`   | `p_tenant_id`   |
| 输出参数 | `o_`   | `o_result`      |
| 局部变量 | `v_`   | `v_member_id`   |
| 常量   | `c_`   | `c_max_members` |
| 记录变量 | `r_`   | `r_member`      |
| 表别名  | 简短且有意义 | `m`、`ur`        |

示例：

```
CREATE OR REPLACE FUNCTION tenant.get_member_count(
    p_tenant_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_member_count BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO v_member_count
    FROM tenant.members AS m
    WHERE m.tenant_id = p_tenant_id;

    RETURN v_member_count;
END;
$$;
```

这样能够明确区分：

- `p_tenant_id`：外部输入参数。
- `v_member_count`：函数内部变量。
- `m.tenant_id`：数据表字段。

避免 PL/pgSQL 中参数、变量与字段同名导致的引用歧义。

以上仅为命名示例，不代表最终字段类型或可直接对外开放的业务函数。

### **业务函数动词规范**

统一业务函数的动词语义，避免不同模块出现多种表达相同操作的命名。

| 动词           | 用途      | 示例                  |
| ------------ | ------- | ------------------- |
| `create`     | 创建记录    | `create_member`     |
| `update`     | 修改记录    | `update_member`     |
| `delete`     | 删除记录    | `delete_member`     |
| `get`        | 获取单条记录  | `get_member`        |
| `list`       | 获取记录列表  | `list_members`      |
| `search`     | 搜索记录    | `search_members`    |
| `count`      | 统计数量    | `count_members`     |
| `exists`     | 判断是否存在  | `exists_member`     |
| `enable`     | 启用      | `enable_member`     |
| `disable`    | 停用      | `disable_member`    |
| `assign`     | 分配资源或角色 | `assign_role`       |
| `revoke`     | 撤销授权    | `revoke_role`       |
| `validate`   | 验证业务规则  | `validate_member`   |
| `has`        | 判断是否拥有  | `has_permission`    |
| `initialize` | 初始化     | `initialize_tenant` |
| `restore`    | 恢复已删除记录 | `restore_member`    |

例如，统一使用 `create_member`，不混用 `add_member`、`insert_member`、`member_create`。

### **权限编码命名**

建议统一采用：

```
端:模块:操作
```

例如：

```
platform:tenant:list
platform:tenant:create
platform:tenant:disable
platform:plan:update

tenant:member:list
tenant:member:create
tenant:member:delete
tenant:role:assign
tenant:device:control
```

权限编码是稳定的业务标识，不与菜单名称、HTTP 路径或数据库主键直接绑定。



## **1.4 主键与 ID 生成策略**

本节主要确定主键类型、ID 生成方式、外键关联以及多租户数据完整性约束。

考虑到我们的架构以 PostgreSQL 为核心，采用共享数据库、共享表的多租户模式，我更倾向于 **BIGINT + IDENTITY，由数据库统一生成 ID**。

### **主键方案对比**

| 对比项             | BIGINT IDENTITY | UUID v4 | UUID v7   | 雪花 ID |
| --------------- | --------------- | ------- | --------- | ----- |
| 存储空间            | 8 字节            | 16 字节   | 16 字节     | 8 字节  |
| 有序性             | 递增分配            | 无序      | 时间有序      | 时间有序  |
| B-Tree 索引友好度    | 高               | 较低      | 高         | 高     |
| 数据库原生生成         | 支持              | 支持      | PG 18+ 支持 | 需自行实现 |
| 分布式生成           | 不适合直接使用         | 支持      | 支持        | 支持    |
| 可读性             | 高               | 低       | 低         | 一般    |
| 实现复杂度           | 低               | 低       | 低         | 较高    |
| JavaScript 精度问题 | 有               | 无       | 无         | 有     |
| ID 可预测性         | 高               | 低       | 部分可预测     | 部分可预测 |

当前没有分布式数据库、多节点独立生成 ID 等明确需求，因此没有必要提前引入雪花 ID。

### **主键生成规范**

统一采用 PostgreSQL 原生 `IDENTITY`，不再使用传统的 `SERIAL` 或 `BIGSERIAL`。

```
id BIGINT GENERATED ALWAYS AS IDENTITY
```

完整示例：

```
CREATE TABLE tenant.tenants (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    name TEXT NOT NULL,

    CONSTRAINT pk_tenants PRIMARY KEY (id)
);
```

选择 `GENERATED ALWAYS` 而不是 `GENERATED BY DEFAULT`，主要是为了避免业务代码随意指定主键。

需要注意，IDENTITY 保证的是序列分配，不保证 ID 连续，也不保证事务提交顺序与 ID 顺序一致。

### **多租户主键设计**

对于租户业务表，存在两种常见设计。

**方案 A：独立主键**

推荐

```
PRIMARY KEY (id)
UNIQUE (tenant_id, id)
```

ID 在当前表内全局唯一，外键关联简单，同时支持跨租户约束。

**方案 B：联合主键**

按需使用

```
PRIMARY KEY (
    tenant_id, id
)
```

租户维度更加明确，但所有主键引用都需要携带 tenant_id。

我建议普通实体表采用方案 A，纯关联表根据业务需要采用联合主键。

例如：

```
-- 普通实体表
PRIMARY KEY (id)

-- 成员与角色关联表
PRIMARY KEY (tenant_id, member_id, role_id)
```

关联表如果不存在独立生命周期，就不需要额外创建一个无意义的 `id`。

### **强制防止跨租户数据关联**

这是多租户数据库设计中非常重要的一点。

假设租户 A 的员工错误地关联了租户 B 的部门，普通外键只能验证部门是否存在，无法验证部门是否属于同一个租户。

通过联合外键，在数据库约束层直接阻止跨租户关联。

正确的设计方式：

```
-- 部门表
CREATE TABLE tenant.departments (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id BIGINT NOT NULL,
    name TEXT NOT NULL,

    CONSTRAINT pk_departments
        PRIMARY KEY (id),

    CONSTRAINT uq_departments_tenant_id_id
        UNIQUE (tenant_id, id)
);

-- 成员表
CREATE TABLE tenant.members (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    tenant_id BIGINT NOT NULL,
    department_id BIGINT,

    CONSTRAINT pk_members
        PRIMARY KEY (id),

    CONSTRAINT fk_members_department
        FOREIGN KEY (tenant_id, department_id)
        REFERENCES tenant.departments (tenant_id, id)
);
```

即使 PL/pgSQL 业务函数存在逻辑漏洞，数据库也能阻止这种非法关联。

**RLS 负责访问隔离，联合外键负责数据完整性，两者不能互相替代。**

以上仅为约束设计示例，并非最终业务表结构。

### **业务编码与主键分离**

主键 `id` 只负责数据库内部关联，不承载任何业务含义。

| 字段          | 示例        | 用途    |
| ----------- | --------- | ----- |
| `id`        | `10001`   | 数据库主键 |
| `tenant_id` | `100`     | 租户归属  |
| `code`      | `TECH001` | 业务编码  |
| `name`      | 技术研发部     | 展示名称  |

例如租户内部的部门编码唯一：

```
UNIQUE (tenant_id, code)
```

不同租户可以使用相同的部门编码，但同一个租户内部不能重复。

### **解决 JavaScript 的 BIGINT 精度问题**

由于前后端均采用 JavaScript，需要特别注意：

```
Number.MAX_SAFE_INTEGER
// 9007199254740991
```

PostgreSQL 的 BIGINT 最大值为：

```
9223372036854775807
```

因此建议统一规定：

| 层级         | ID 类型  |
| ---------- | ------ |
| PostgreSQL | BIGINT |
| PL/pgSQL   | BIGINT |
| Node.js    | String |
| JSON API   | String |
| Vue 3      | String |

API 返回示例：

```
{
    "id": "10001",
    "tenant_id": "100",
    "name": "技术研发部"
}
```

`node-postgres` 默认会将直接查询的 BIGINT 字段解析为字符串。

但是，我们大量使用 PostgreSQL 函数返回 JSONB，因此需要特别注意 JSONB 中的 BIGINT 可能被 JavaScript 解析为 Number，导致精度丢失。

数据库构造 JSON 时必须显式转换：

```
SELECT jsonb_build_object(
    'id', m.id::TEXT,
    'tenant_id', m.tenant_id::TEXT,
    'name', m.name
)
FROM tenant.members AS m;
```

这是我们这套数据库驱动架构需要重点遵守的接口规范。

