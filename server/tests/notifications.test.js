import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

test('平台与租户站内通知：本人读取、已读、归档', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const suffix = `${Date.now()}-${Math.random().toString(16).slice(2)}`;
    let platformNotificationId = null;
    let tenantNotificationId = null;

    try {
        const platformMember = await client.query(
            `SELECT m.id FROM platform.members AS m
             JOIN auth.identities AS i ON i.user_id = m.user_id
             WHERE i.kind = 'username' AND i.normalized_value = 'devadmin'
               AND m.status = 'active'`,
        );
        assert.ok(platformMember.rows[0]);
        const platformMemberId = platformMember.rows[0].id;

        const platformCreated = await client.query(
            `SELECT system.create_platform_notification(
                $1, $2, 'outbox', '测试通知', '平台通知正文', 'platform.outbox',
                '{"event_id":"test"}'::jsonb, NULL
             ) AS result`,
            [platformMemberId, `test.platform.${suffix}`],
        );
        platformNotificationId = platformCreated.rows[0].result.notification_id;

        const platformLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devadmin',
                password: process.env.DEV_PASSWORD,
                audience: 'platform',
            },
        });
        assert.equal(platformLogin.statusCode, 200, platformLogin.body);
        const platformToken = platformLogin.json().data.access_token;
        const platformCall = (method, url, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${platformToken}` },
                payload,
            });

        const unread = await platformCall('GET', '/api/platform/notifications/unread-count');
        assert.equal(unread.statusCode, 200, unread.body);
        assert.ok(Number(unread.json().data.unread) >= 1);

        const list = await platformCall(
            'GET',
            '/api/platform/notifications?unread_only=true&limit=50&offset=0',
        );
        assert.equal(list.statusCode, 200, list.body);
        const platformItem = list
            .json()
            .data.items.find((item) => item.id === platformNotificationId);
        assert.ok(platformItem);

        const read = await platformCall(
            'POST',
            `/api/platform/notifications/${platformNotificationId}/read`,
        );
        assert.equal(read.statusCode, 200, read.body);

        const archived = await platformCall(
            'POST',
            `/api/platform/notifications/${platformNotificationId}/archive`,
        );
        assert.equal(archived.statusCode, 200, archived.body);

        const tenantMember = await client.query(
            `SELECT m.id FROM tenant.members AS m
             JOIN auth.identities AS i ON i.user_id = m.user_id
             JOIN tenant.tenants AS t ON t.id = m.tenant_id
             WHERE i.normalized_value = 'devadmin' AND t.code = 'dev-tenant'
               AND m.status = 'active'`,
        );
        assert.ok(tenantMember.rows[0]);
        const tenantMemberId = tenantMember.rows[0].id;
        const tenant = await client.query(
            `SELECT id FROM tenant.tenants WHERE code = 'dev-tenant'`,
        );
        const tenantId = tenant.rows[0].id;

        const tenantCreated = await client.query(
            `SELECT system.create_tenant_notification(
                $1, $2, $3, 'member', '租户通知', '租户通知正文', 'tenant.member',
                '{}'::jsonb, NULL
             ) AS result`,
            [tenantId, tenantMemberId, `test.tenant.${suffix}`],
        );
        tenantNotificationId = tenantCreated.rows[0].result.notification_id;

        const tenantLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devadmin',
                password: process.env.DEV_PASSWORD,
                audience: 'tenant',
            },
        });
        assert.equal(tenantLogin.statusCode, 200, tenantLogin.body);
        const tenantToken = tenantLogin.json().data.access_token;
        const tenantCall = (method, url, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${tenantToken}` },
                payload,
            });

        const tenantUnread = await tenantCall(
            'GET',
            `/api/tenant/tenants/${tenantId}/notifications/unread-count`,
        );
        assert.equal(tenantUnread.statusCode, 200, tenantUnread.body);
        assert.ok(Number(tenantUnread.json().data.unread) >= 1);

        const tenantList = await tenantCall(
            'GET',
            `/api/tenant/tenants/${tenantId}/notifications?limit=50&offset=0`,
        );
        assert.equal(tenantList.statusCode, 200, tenantList.body);
        assert.ok(
            tenantList
                .json()
                .data.items.some((item) => item.id === tenantNotificationId),
        );

        const tenantRead = await tenantCall(
            'POST',
            `/api/tenant/tenants/${tenantId}/notifications/${tenantNotificationId}/read`,
        );
        assert.equal(tenantRead.statusCode, 200, tenantRead.body);

        const tenantArchived = await tenantCall(
            'POST',
            `/api/tenant/tenants/${tenantId}/notifications/${tenantNotificationId}/archive`,
        );
        assert.equal(tenantArchived.statusCode, 200, tenantArchived.body);
    } finally {
        if (platformNotificationId) {
            await client.query('DELETE FROM system.platform_notifications WHERE id = $1', [
                platformNotificationId,
            ]);
        }
        if (tenantNotificationId) {
            await client.query('DELETE FROM system.tenant_notifications WHERE id = $1', [
                tenantNotificationId,
            ]);
        }
        await client.end();
        await app.close();
    }
});
