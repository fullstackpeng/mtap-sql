# 079 IoT 计算点位设备外键级联修复

- 日期：2026-12-18
- 实现批次：计算点位/数据点补齐设备联合外键并清理孤立测试数据
- 关联设计文档：[01 数据库基础](../01-database-foundation-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)
- 关联实现记录：[078 IoT 数据加工与数据告警](078-iot-processing-alerts.md)

## 实现范围

- 修复 `iot.data_points` 仅有协议端点外键、缺少设备外键的问题：
  - 原始点位通过 endpoint 外键随端点删除；
  - 虚拟计算点位 `endpoint_id` 为空，此前删除设备后会被遗留为孤立数据。
- 新增迁移清理已存在的孤立数据点，并添加 `(tenant_id, device_id)` 到 `iot.devices` 的联合外键，`ON DELETE CASCADE`。
- 删除设备时，原始点位、计算点位、最新值、历史时序、告警规则等按既有外键链路级联清理；告警历史事件保留规则快照。

不包含：已有历史告警事件清理、其他表外键调整。

## 落地内容

### 数据库

- `database/migrations/V083__iot_data_points_device_fk.sql`
  - 删除设备已不存在的孤立 `iot.data_points`（包含测试残留虚拟点位）。
  - 新增约束 `fk_iot_data_points_device FOREIGN KEY (tenant_id, device_id) REFERENCES iot.devices (tenant_id, id) ON DELETE CASCADE`。

## 验证

| 检查 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 数据库迁移 | `npm run db:migrate` | 通过；应用 V083 |
| 孤立数据清理 | 查询 `iot.data_points` 虚拟点位 | 仅保留 `local-test-device` 下 `temp_fahrenheit`、`temp_avg_1m` 两条 |
| 运行中功能 | 查询计算点位与告警规则 | 加工结果与告警规则正常计算/评估 |

## 未验证 / 后续

- 设备删除级联行为已有集成测试清理路径覆盖；未单独新增针对虚拟点位级联删除的断言测试。
