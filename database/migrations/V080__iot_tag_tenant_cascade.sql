-- V080：标签预设属于租户附属元数据，随租户删除级联清理。
-- 业务上禁止普通接口删除租户，此约束仅保障测试/运维清理路径不因标签表阻塞。

ALTER TABLE iot.tag_dimensions DROP CONSTRAINT tag_dimensions_tenant_id_fkey;
ALTER TABLE iot.tag_dimensions
    ADD CONSTRAINT fk_iot_tag_dimensions_tenant
    FOREIGN KEY (tenant_id) REFERENCES tenant.tenants (id) ON DELETE CASCADE;
