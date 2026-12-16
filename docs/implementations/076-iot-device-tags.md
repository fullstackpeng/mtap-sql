# 076 IoT 设备标签预设与设备打标

- 日期：2026-12-16
- 实现批次：租户级标签分类/预设标签维护、设备标签关联、设备列表按标签筛选
- 关联设计文档：[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[072 IoT 边缘管理](072-iot-edge-management.md)、[074 IoT 产品化与订阅权益门槛](074-iot-product-subscription-gating.md)

## 实现范围

- 租户级标签预设库：标签分类（维度）与分类下的预设标签选项，均由租户自行维护。
- 分类支持“单选 / 多选”、排序、启用/停用；标签选项支持编码、名称、排序、启用/停用。
- 预置默认分类与选项（厂区、车间、设备类型、楼层），新租户初始化及现有租户均已生成，租户可修改或删除。
- 设备可关联多个预设标签；设备新建/编辑时按分类选择。
- 设备列表展示设备标签，并支持按单个标签筛选设备。
- 设备详情展示已设置标签。
- 设置设备标签不改变网关配置版本，不触发 Node-RED 流程下发。

不包含：

- 平台统一强制标签模板（当前为租户自主维护）。
- 按标签的数据范围授权/RLS（标签仅用于展示与筛选，不改变现有租户隔离）。
- 多条件组合筛选、标签颜色自定义、标签使用统计报表。
- 数据监控页按设备标签筛选（设备管理页已支持）。

## 设计依据与契约选择

- 采用 `标签分类 → 预设标签 → 设备关联` 三级模型，避免把厂区/车间/楼层等字段写死到设备表。
- 默认分类：厂区（单选）、车间（单选）、设备类型（可多选）、楼层（单选），每类预置常用选项。
- 标签属于租户业务元数据，表启用 FORCE RLS，权限复用 `tenant:iot:view` / `tenant:iot:manage`，并继续受 IoT 产品订阅权益门槛约束。
- 设备标签设置单独接口保存，不修改设备版本与配置版本；标签删除/分类删除按外键级联清理设备标签关联。
- 标签分类与选项删除为级联删除，前端操作前二次确认；已停用选项不能新关联到设备。
- 标签预设属于租户附属数据，随租户删除级联清理，避免测试/运维清理路径被标签表阻塞。

## 落地内容

### 数据库

- `database/migrations/V079__iot_device_tags.sql`
  - 新增 `iot.tag_dimensions`、`iot.tag_options`、`iot.device_tags` 表、索引、触发器、FORCE RLS 策略与 GRANT。
  - 新增菜单 `tenant.iot.tags`（标签预设，`/iot/tags`）。
  - 为现有租户预置默认标签分类与标签项。
- `database/migrations/V080__iot_tag_tenant_cascade.sql`
  - 将 `iot.tag_dimensions.tenant_id` 外键调整为 `ON DELETE CASCADE`。
- `database/repeatable/R__105_iot_functions.sql`
  - 新增 `iot.device_tags_json(BIGINT, BIGINT)`。
  - `api_tenant.list_iot_devices` 增加可选 `p_tag_id` 筛选参数并返回 `tags`（已 DROP 旧三参数签名）。
  - `api_tenant.get_iot_device` 返回 `tags`。
- `database/repeatable/R__106_iot_tags.sql`
  - `iot.seed_default_tags(BIGINT, BIGINT)` 默认标签初始化。
  - `api_tenant.list_iot_tags`
  - `api_tenant.create_iot_tag_dimension` / `update_iot_tag_dimension` / `delete_iot_tag_dimension`
  - `api_tenant.create_iot_tag_option` / `update_iot_tag_option` / `delete_iot_tag_option`
  - `api_tenant.set_iot_device_tags`
- `database/repeatable/R__070_tenant_rbac_functions.sql`
  - `tenant.initialize_roles` 调用 `iot.seed_default_tags`，新租户自动获得默认标签预设。

### 后端

- `server/src/shared/errors.js`：新增 `TAG_DIMENSION_NOT_FOUND`、`TAG_OPTION_NOT_FOUND`（404）。
- `server/src/modules/iot/schemas.js`：新增标签分类、预设标签、设备标签及设备列表标签筛选 Schema。
- `server/src/modules/iot/repository.js`：新增标签相关 SQL 调用封装；`listDevices` 支持 `tagId`。
- `server/src/modules/iot/routes.js` 新增接口：
  - `GET /api/tenant/tenants/:tid/iot/tags`
  - `POST /api/tenant/tenants/:tid/iot/tag-dimensions`
  - `PATCH /api/tenant/tenants/:tid/iot/tag-dimensions/:tdid`
  - `DELETE /api/tenant/tenants/:tid/iot/tag-dimensions/:tdid`
  - `POST /api/tenant/tenants/:tid/iot/tag-dimensions/:tdid/options`
  - `PATCH /api/tenant/tenants/:tid/iot/tag-options/:toid`
  - `DELETE /api/tenant/tenants/:tid/iot/tag-options/:toid`
  - `PUT /api/tenant/tenants/:tid/iot/devices/:did/tags`
  - `GET /api/tenant/tenants/:tid/iot/devices?tag_id=...` 支持标签筛选。
- `server/tests/iot.test.js`：新增默认标签校验、自定义分类/选项 CRUD、设备打标、按标签筛选、停用选项拒绝、订阅暂停时标签接口 403 等测试。

### 前端

- `web-tenant/src/api/iot.js`：新增标签预设与设备标签 API 封装；`listDevices` 支持查询参数。
- `web-tenant/src/views/IotTags.vue`：新增“标签预设”页面（分类卡片、预设标签表格、增删改、单选/多选配置、启用/停用）。
- `web-tenant/src/views/IotDevices.vue`：
  - 设备列表展示标签列，支持按标签筛选。
  - 新建设备/编辑设备弹窗按分类动态选择标签（单选分类为下拉单选，多选分类为多选）。
  - 设备详情抽屉展示已设标签。
  - 保存设备后同步保存设备标签。
- `web-tenant/src/router/index.js`：注册 `/iot/tags` 路由（权限 `tenant.iot.tags`）。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V079、V080、R__070、R__105、R__106 |
| 迁移幂等 | 再次 `npm run db:migrate` | 通过；全部 SKIP |
| IoT 集成测试 | `DEV_PASSWORD=... node --test server/tests/iot.test.js` | 1/1 通过 |
| 全量后端测试 | `DEV_PASSWORD=... MAIL_SETTINGS_KEY=... npm test` | 26/26 通过 |
| 租户端生产构建 | `npm run build -w web-tenant` | 通过 |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 运行态菜单 | 调用 `/api/tenant/tenants/:tid/me/menus` | 返回 `tenant.iot.tags` 菜单 |
| 运行态默认标签 | 调用 `GET /api/tenant/tenants/:tid/iot/tags` | 返回厂区(2)、车间(3)、设备类型(5)、楼层(4) |

## 未验证 / 后续

- **浏览器手工验收**：标签预设页面增删改、设备打标下拉、设备列表标签筛选与详情展示需手工确认。
- **组合筛选**：当前设备列表仅支持单个标签筛选；如需“厂区+车间+楼层”组合筛选可后续增加。
- **标签颜色与展示样式**：当前使用统一默认标签样式，未配置颜色字段。
- **数据监控按标签筛选**：数据监控页尚未接入标签筛选。
- 未执行 Flyway CLI 原生 validate/migrate。
