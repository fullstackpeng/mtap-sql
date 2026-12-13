import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app, username, audience) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: { username, password: process.env.DEV_PASSWORD, audience },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('平台公告与租户公告：发布、受众过滤、阅读与撤回', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const platformIds = [];
    const tenantIds = [];

    try {
        const platformToken = await login(app, 'devadmin', 'platform');
        const tenantToken = await login(app, 'devadmin', 'tenant');
        const creator = await client.query(
            `SELECT u.id FROM auth.users AS u
             JOIN auth.identities AS i ON i.user_id = u.id
             WHERE i.normalized_value = 'devadmin' LIMIT 1`,
        );
        const creatorId = creator.rows[0].id;
        const call = (method, url, token, payload) =>
            app.inject({ method, url, headers: { authorization: `Bearer ${token}` }, payload });

        const platformDraft = await call('POST', '/api/platform/announcements', platformToken, {
            title: '平台公告测试',
            body: '这是平台公告正文',
            audience: 'platform',
        });
        assert.equal(platformDraft.statusCode, 200, platformDraft.body);
        const platformId = platformDraft.json().data.announcement_id;
        platformIds.push(platformId);

        const updatedDraft = await call(
            'PATCH',
            `/api/platform/announcements/${platformId}`,
            platformToken,
            {
                title: '平台公告测试（已编辑）',
                body: '这是平台公告正文',
                audience: 'platform',
                tenant_ids: [],
                version: 1,
            },
        );
        assert.equal(updatedDraft.statusCode, 200, updatedDraft.body);
        assert.equal(updatedDraft.json().data.version, 2);

        const platformPublished = await call(
            'POST',
            `/api/platform/announcements/${platformId}/publish`,
            platformToken,
            { version: 2 },
        );
        assert.equal(platformPublished.statusCode, 200, platformPublished.body);

        const feed = await call('GET', '/api/platform/announcement-feed', platformToken);
        assert.equal(feed.statusCode, 200, feed.body);
        assert.ok(feed.json().data.items.some((item) => item.id === platformId));
        assert.equal(
            feed.json().data.items.find((item) => item.id === platformId).title,
            '平台公告测试（已编辑）',
        );
        assert.equal(
            feed.json().data.items.find((item) => item.id === platformId).read_at,
            null,
        );

        const read = await call(
            'POST',
            `/api/platform/announcement-feed/${platformId}/read`,
            platformToken,
        );
        assert.equal(read.statusCode, 200, read.body);

        const feedAfter = await call('GET', '/api/platform/announcement-feed', platformToken);
        assert.ok(
            feedAfter.json().data.items.find((item) => item.id === platformId).read_at,
        );

        const tenantDraft = await call('POST', '/api/platform/announcements', platformToken, {
            title: '全部租户公告',
            body: '这是发往全部租户的公告',
            audience: 'all_tenants',
        });
        assert.equal(tenantDraft.statusCode, 200, tenantDraft.body);
        const tenantAnnouncementId = tenantDraft.json().data.announcement_id;
        platformIds.push(tenantAnnouncementId);
        const tenantPublished = await call(
            'POST',
            `/api/platform/announcements/${tenantAnnouncementId}/publish`,
            platformToken,
            { version: 1 },
        );
        assert.equal(tenantPublished.statusCode, 200, tenantPublished.body);

        const tenants = await call('GET', '/api/tenant/tenants', tenantToken);
        const tenant = tenants.json().data.tenants.find((item) => item.code === 'dev-tenant');
        assert.ok(tenant);
        const tenantId = tenant.id;

        const visible = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcements`,
            tenantToken,
        );
        assert.equal(visible.statusCode, 200, visible.body);
        assert.ok(
            visible
                .json()
                .data.platform_items.some((item) => item.id === tenantAnnouncementId),
        );

        const markTenantRead = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcements/platform/${tenantAnnouncementId}/read`,
            tenantToken,
        );
        assert.equal(markTenantRead.statusCode, 200, markTenantRead.body);
        assert.equal(markTenantRead.json().data.ok, true, markTenantRead.body);
        const receipt = await client.query(
            `SELECT context_type, tenant_id, user_id FROM system.announcement_receipts
             WHERE announcement_id = $1`,
            [tenantAnnouncementId],
        );
        assert.equal(receipt.rowCount, 1, JSON.stringify(receipt.rows));

        const stats = await call(
            'GET',
            `/api/platform/announcements/${tenantAnnouncementId}/stats`,
            platformToken,
        );
        assert.equal(stats.statusCode, 200, stats.body);
        assert.equal(stats.json().data.audience, 'all_tenants');
        assert.equal(stats.json().data.tenant_read_count, '1');
        assert.ok(
            stats
                .json()
                .data.tenant_stats.some(
                    (item) => item.tenant_id === String(tenantId) && item.read_count === 1,
                ),
        );

        const tenantAnnouncementDraft = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcement-admin`,
            tenantToken,
            { title: '租户自主公告', body: '这是租户公告正文' },
        );
        assert.equal(tenantAnnouncementDraft.statusCode, 200, tenantAnnouncementDraft.body);
        const tenantAnnouncement = tenantAnnouncementDraft.json().data.announcement_id;
        tenantIds.push(tenantAnnouncement);

        const publishTenant = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncement}/publish`,
            tenantToken,
            { version: 1 },
        );
        assert.equal(publishTenant.statusCode, 200, publishTenant.body);

        const readDetails = await call(
            'GET',
            `/api/platform/announcements/${tenantAnnouncementId}/read-details`,
            platformToken,
        );
        assert.equal(readDetails.statusCode, 200, readDetails.body);
        assert.ok(
            readDetails
                .json()
                .data.rows.some(
                    (row) =>
                        row.context_type === 'tenant' &&
                        row.tenant_id === String(tenantId) &&
                        row.username === 'devadmin',
                ),
        );

        const visibleAfter = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcements`,
            tenantToken,
        );
        assert.ok(
            visibleAfter
                .json()
                .data.tenant_items.some((item) => item.id === tenantAnnouncement),
        );

        const markTenantAnnouncementRead = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcements/tenant/${tenantAnnouncement}/read`,
            tenantToken,
        );
        assert.equal(markTenantAnnouncementRead.statusCode, 200, markTenantAnnouncementRead.body);
        assert.equal(markTenantAnnouncementRead.json().data.ok, true);

        await client.query('BEGIN');
        try {
            await client.query(
                `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
                 VALUES ($1, 'email', 'devadmin-announcement@example.com',
                         'devadmin-announcement@example.com', clock_timestamp())
                 ON CONFLICT (user_id, kind)
                 DO UPDATE SET verified_at = clock_timestamp()`,
                [creatorId],
            );
            const queued = await client.query(
                `SELECT system.enqueue_announcement_email_jobs(NULL, $1::bigint, $2::bigint) AS result`,
                [tenantAnnouncement, tenantId],
            );
            assert.equal(queued.rows[0].result.ok, true, JSON.stringify(queued.rows[0].result));
            assert.ok(Number(queued.rows[0].result.queued) >= 1);
        } finally {
            await client.query('ROLLBACK');
        }

        const tenantReadDetails = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncement}/read-details`,
            tenantToken,
        );
        assert.equal(tenantReadDetails.statusCode, 200, tenantReadDetails.body);
        assert.equal(tenantReadDetails.json().data.total, '1');
        assert.ok(tenantReadDetails.json().data.rows[0].username === 'devadmin');

        const managed = await call(
            'GET',
            `/api/platform/announcements?status=published&limit=50&offset=0`,
            platformToken,
        );
        assert.equal(managed.statusCode, 200, managed.body);
        assert.ok(managed.json().data.items.some((item) => item.id === platformId));

        const withdraw = await call(
            'POST',
            `/api/platform/announcements/${platformId}/withdraw`,
            platformToken,
            { version: 3 },
        );
        assert.equal(withdraw.statusCode, 200, withdraw.body);

        const feedHidden = await call('GET', '/api/platform/announcement-feed', platformToken);
        assert.ok(
            !feedHidden.json().data.items.some((item) => item.id === platformId),
        );

        const invalidTarget = await call('POST', '/api/platform/announcements', platformToken, {
            title: '无效目标租户',
            body: '目标不存在',
            audience: 'selected_tenants',
            tenant_ids: ['999999999'],
        });
        assert.equal(invalidTarget.statusCode, 422, invalidTarget.body);

        const scheduledDraft = await call('POST', '/api/platform/announcements', platformToken, {
            title: '定时公告',
            body: '未来生效',
            audience: 'platform',
            publish_at: new Date(Date.now() + 3600_000).toISOString(),
        });
        assert.equal(scheduledDraft.statusCode, 200, scheduledDraft.body);
        const scheduledId = scheduledDraft.json().data.announcement_id;
        platformIds.push(scheduledId);
        const scheduledPublish = await call(
            'POST',
            `/api/platform/announcements/${scheduledId}/publish`,
            platformToken,
            { version: 1 },
        );
        assert.equal(scheduledPublish.statusCode, 200, scheduledPublish.body);
        const feedScheduled = await call('GET', '/api/platform/announcement-feed', platformToken);
        assert.ok(
            !feedScheduled.json().data.items.some((item) => item.id === scheduledId),
        );

        const expiredDraft = await call('POST', '/api/platform/announcements', platformToken, {
            title: '已过期公告',
            body: '过期内容',
            audience: 'platform',
            publish_at: new Date(Date.now() - 7200_000).toISOString(),
            expires_at: new Date(Date.now() - 3600_000).toISOString(),
        });
        assert.equal(expiredDraft.statusCode, 200, expiredDraft.body);
        const expiredId = expiredDraft.json().data.announcement_id;
        platformIds.push(expiredId);
        const expiredPublish = await call(
            'POST',
            `/api/platform/announcements/${expiredId}/publish`,
            platformToken,
            { version: 1 },
        );
        assert.equal(expiredPublish.statusCode, 422, expiredPublish.body);

        const oldPlatform = await client.query(
            `INSERT INTO system.announcements
                (title, body, audience, status, publish_at, created_by, created_at, updated_at)
             VALUES ('历史平台公告', '历史数据', 'platform', 'withdrawn',
                     clock_timestamp() - interval '500 days', $1,
                     clock_timestamp() - interval '500 days',
                     clock_timestamp() - interval '400 days')
             RETURNING id`,
            [creatorId],
        );
        const oldPlatformId = oldPlatform.rows[0].id;
        const oldTenant = await client.query(
            `INSERT INTO system.tenant_announcements
                (tenant_id, title, body, status, publish_at, created_by, created_at, updated_at)
             VALUES ($1, '历史租户公告', '历史数据', 'withdrawn',
                     clock_timestamp() - interval '500 days', $2,
                     clock_timestamp() - interval '500 days',
                     clock_timestamp() - interval '400 days')
             RETURNING id`,
            [tenantId, creatorId],
        );
        const oldTenantId = oldTenant.rows[0].id;
        const cleanup = await call('POST', '/api/platform/announcements/cleanup', platformToken);
        assert.equal(cleanup.statusCode, 200, cleanup.body);
        assert.ok(Number(cleanup.json().data.platform_deleted) >= 1);
        assert.ok(Number(cleanup.json().data.tenant_deleted) >= 1);
        const deletedPlatform = await client.query(
            'SELECT 1 FROM system.announcements WHERE id = $1',
            [oldPlatformId],
        );
        assert.equal(deletedPlatform.rowCount, 0);
        const deletedTenant = await client.query(
            'SELECT 1 FROM system.tenant_announcements WHERE id = $1',
            [oldTenantId],
        );
        assert.equal(deletedTenant.rowCount, 0);
    } finally {
        if (platformIds.length) {
            await client.query(
                `DELETE FROM system.announcement_receipts
                 WHERE announcement_id = ANY($1::bigint[])`,
                [platformIds],
            );
            await client.query(
                `DELETE FROM system.announcement_targets
                 WHERE announcement_id = ANY($1::bigint[])`,
                [platformIds],
            );
            await client.query(
                `DELETE FROM system.announcements WHERE id = ANY($1::bigint[])`,
                [platformIds],
            );
        }
        if (tenantIds.length) {
            await client.query(
                `DELETE FROM system.tenant_announcement_receipts
                 WHERE announcement_id = ANY($1::bigint[])`,
                [tenantIds],
            );
            await client.query(
                `DELETE FROM system.tenant_announcements WHERE id = ANY($1::bigint[])`,
                [tenantIds],
            );
        }
        await client.end();
        await app.close();
    }
});
