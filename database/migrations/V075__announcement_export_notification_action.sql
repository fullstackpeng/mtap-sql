-- V075：允许公告导出完成通知使用独立动作类型。

ALTER TABLE system.platform_notifications
    DROP CONSTRAINT ck_platform_notifications_action;
ALTER TABLE system.platform_notifications
    ADD CONSTRAINT ck_platform_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription', 'announcement.export'
        )
    );

ALTER TABLE system.tenant_notifications
    DROP CONSTRAINT ck_tenant_notifications_action;
ALTER TABLE system.tenant_notifications
    ADD CONSTRAINT ck_tenant_notifications_action CHECK (
        action_type IS NULL OR action_type IN (
            'platform.outbox', 'platform.tenant', 'tenant.invitation',
            'tenant.member', 'tenant.subscription', 'announcement.export'
        )
    );
