import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';
import { processAnnouncementExportJob } from '../src/modules/exports/worker.js';
import { cleanupExportJobs } from '../src/modules/exports/cleanup.js';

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

function multipartBody(filename, content, contentType) {
    const boundary = `----mtap-${Date.now()}-${Math.random().toString(16).slice(2)}`;
    const payload = Buffer.concat([
        Buffer.from(
            `--${boundary}\r\n` +
                `Content-Disposition: form-data; name="file"; filename="${filename}"\r\n` +
                `Content-Type: ${contentType}\r\n\r\n`,
        ),
        Buffer.from(content),
        Buffer.from(`\r\n--${boundary}--\r\n`),
    ]);
    return {
        payload,
        headers: { 'content-type': `multipart/form-data; boundary=${boundary}` },
    };
}

test('文件存储与公告附件：本地目录、多 S3 配置、下载授权与统计', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const root = await mkdtemp(path.join(os.tmpdir(), 'mtap-files-test-'));
    const storageIds = [];
    const platformAnnouncementIds = [];
    const tenantAnnouncementIds = [];
    const exportJobIds = [];
    const exportFileIds = [];
    let previousDefault = null;
    let mockServer = null;

    try {
        const previous = await client.query(
            'SELECT id FROM system.file_storages WHERE is_default ORDER BY id LIMIT 1',
        );
        previousDefault = previous.rows[0]?.id ?? null;

        const platformToken = await login(app, 'devadmin', 'platform');
        const tenantToken = await login(app, 'devadmin', 'tenant');
        const call = (method, url, token, payload, headers = {}) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}`, ...headers },
                payload,
            });

        const created = await call('POST', '/api/platform/file-storages', platformToken, {
            name: `测试本地存储-${Date.now()}`,
            provider: 'local',
            is_default: true,
            is_enabled: true,
            root_path: root,
        });
        assert.equal(created.statusCode, 200, created.body);
        const storageId = created.json().data.storage_id;
        storageIds.push(storageId);

        const tested = await call(
            'POST',
            `/api/platform/file-storages/${storageId}/test`,
            platformToken,
            {},
        );
        assert.equal(tested.statusCode, 200, tested.body);
        assert.equal(tested.json().data.ok, true);

        const uploadMeta = multipartBody('note.txt', 'hello attachment', 'text/plain');
        const uploaded = await call(
            'POST',
            '/api/platform/files',
            platformToken,
            uploadMeta.payload,
            uploadMeta.headers,
        );
        assert.equal(uploaded.statusCode, 200, uploaded.body);
        const platformFileId = uploaded.json().data.file_id;
        assert.ok(platformFileId);

        const draft = await call('POST', '/api/platform/announcements', platformToken, {
            title: '附件公告',
            body: '带附件的平台公告\n\n**加粗** <script>alert(1)</script>',
            audience: 'all_tenants',
            tenant_ids: [],
        });
        assert.equal(draft.statusCode, 200, draft.body);
        const platformAnnouncementId = draft.json().data.announcement_id;
        platformAnnouncementIds.push(platformAnnouncementId);

        const bound = await call(
            'PUT',
            `/api/platform/announcements/${platformAnnouncementId}/attachments`,
            platformToken,
            { file_ids: [platformFileId] },
        );
        assert.equal(bound.statusCode, 200, bound.body);
        assert.equal(bound.json().data.attachments.length, 1);
        assert.equal(bound.json().data.attachments[0].file_id, platformFileId);

        const published = await call(
            'POST',
            `/api/platform/announcements/${platformAnnouncementId}/publish`,
            platformToken,
            { version: 1 },
        );
        assert.equal(published.statusCode, 200, published.body);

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
        const platformItem = visible
            .json()
            .data.platform_items.find((item) => item.id === platformAnnouncementId);
        assert.ok(platformItem);
        assert.equal(platformItem.attachments.length, 1);
        assert.equal(platformItem.attachments[0].name, 'note.txt');
        assert.ok(!platformItem.body.includes('<script>'));
        assert.ok(platformItem.body.includes('**加粗**'));

        const download = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/files/platform/${platformFileId}/download`,
            tenantToken,
        );
        assert.equal(download.statusCode, 200, download.body);
        assert.equal(download.rawPayload.toString('utf8'), 'hello attachment');

        const read = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcements/platform/${platformAnnouncementId}/read`,
            tenantToken,
            {},
        );
        assert.equal(read.statusCode, 200, read.body);

        const stats = await call(
            'GET',
            `/api/platform/announcements/${platformAnnouncementId}/stats`,
            platformToken,
        );
        assert.equal(stats.statusCode, 200, stats.body);
        assert.equal(stats.json().data.tenant_read_count, '1');
        assert.equal(stats.json().data.recent_reads.length, 1);
        assert.equal(stats.json().data.attachments.length, 1);
        assert.ok(stats.json().data.body.includes('附件'));

        const emailStats = await call(
            'GET',
            `/api/platform/announcements/${platformAnnouncementId}/email-stats`,
            platformToken,
        );
        assert.equal(emailStats.statusCode, 200, emailStats.body);
        assert.equal(emailStats.json().data.stats.total, 0);

        const exportCreated = await call(
            'POST',
            `/api/platform/announcements/${platformAnnouncementId}/exports`,
            platformToken,
            {},
        );
        assert.equal(exportCreated.statusCode, 200, exportCreated.body);
        const platformJobId = exportCreated.json().data.job_id;
        exportJobIds.push(platformJobId);
        await processAnnouncementExportJob(pools, config, Number(platformJobId));

        const platformJob = await call(
            'GET',
            `/api/platform/announcement-exports/${platformJobId}`,
            platformToken,
        );
        assert.equal(platformJob.statusCode, 200, platformJob.body);
        assert.equal(platformJob.json().data.status, 'ready');
        exportFileIds.push(platformJob.json().data.file_id);
        const platformExportFile = await call(
            'GET',
            `/api/platform/files/${platformJob.json().data.file_id}/download`,
            platformToken,
        );
        assert.equal(platformExportFile.statusCode, 200, platformExportFile.body);
        const platformCsv = platformExportFile.rawPayload.toString('utf8');
        assert.ok(platformCsv.includes('上下文'));
        assert.ok(platformCsv.includes('dev-tenant'));

        const platformNotifications = await call(
            'GET',
            '/api/platform/notifications?limit=50',
            platformToken,
        );
        assert.equal(platformNotifications.statusCode, 200, platformNotifications.body);
        const exportNotification = platformNotifications
            .json()
            .data.items.find((item) => item.action_type === 'announcement.export');
        assert.ok(exportNotification);
        assert.equal(
            String(exportNotification.action_data.file_id),
            String(platformJob.json().data.file_id),
        );

        await client.query(
            "UPDATE system.export_jobs SET created_at = clock_timestamp() - interval '30 days' WHERE id = $1",
            [platformJobId],
        );
        const cleaned = await cleanupExportJobs(pools, config);
        assert.ok(cleaned >= 1);
        const cleanedJob = await call(
            'GET',
            `/api/platform/announcement-exports/${platformJobId}`,
            platformToken,
        );
        assert.equal(cleanedJob.statusCode, 404);
        const cleanedFile = await call(
            'GET',
            `/api/platform/files/${platformJob.json().data.file_id}/download`,
            platformToken,
        );
        assert.equal(cleanedFile.statusCode, 404);

        const tenantUploadMeta = multipartBody('tenant.txt', 'tenant attachment', 'text/plain');
        const tenantUploaded = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/files`,
            tenantToken,
            tenantUploadMeta.payload,
            tenantUploadMeta.headers,
        );
        assert.equal(tenantUploaded.statusCode, 200, tenantUploaded.body);
        const tenantFileId = tenantUploaded.json().data.file_id;

        const tenantDraft = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcement-admin`,
            tenantToken,
            { title: '租户附件公告', body: '租户正文' },
        );
        assert.equal(tenantDraft.statusCode, 200, tenantDraft.body);
        const tenantAnnouncementId = tenantDraft.json().data.announcement_id;
        tenantAnnouncementIds.push(tenantAnnouncementId);

        const tenantBound = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncementId}/attachments`,
            tenantToken,
            { file_ids: [tenantFileId] },
        );
        assert.equal(tenantBound.statusCode, 200, tenantBound.body);
        const tenantPublished = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncementId}/publish`,
            tenantToken,
            { version: 1 },
        );
        assert.equal(tenantPublished.statusCode, 200, tenantPublished.body);

        const tenantStats = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncementId}/stats`,
            tenantToken,
        );
        assert.equal(tenantStats.statusCode, 200, tenantStats.body);
        assert.equal(tenantStats.json().data.read_count, '0');
        assert.ok(Number(tenantStats.json().data.member_count) >= 1);
        assert.equal(tenantStats.json().data.attachments.length, 1);

        const tenantSelfDownload = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/files/tenant/${tenantFileId}/download`,
            tenantToken,
        );
        assert.equal(tenantSelfDownload.statusCode, 200, tenantSelfDownload.body);
        assert.equal(tenantSelfDownload.rawPayload.toString('utf8'), 'tenant attachment');

        const tenantEmailStats = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncementId}/email-stats`,
            tenantToken,
        );
        assert.equal(tenantEmailStats.statusCode, 200, tenantEmailStats.body);
        assert.equal(tenantEmailStats.json().data.stats.total, 0);

        const tenantExportCreated = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/announcement-admin/${tenantAnnouncementId}/exports`,
            tenantToken,
            {},
        );
        assert.equal(tenantExportCreated.statusCode, 200, tenantExportCreated.body);
        const tenantJobId = tenantExportCreated.json().data.job_id;
        exportJobIds.push(tenantJobId);
        await processAnnouncementExportJob(pools, config, Number(tenantJobId));

        const tenantJob = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcement-exports/${tenantJobId}`,
            tenantToken,
        );
        assert.equal(tenantJob.statusCode, 200, tenantJob.body);
        assert.equal(tenantJob.json().data.status, 'ready');
        exportFileIds.push(tenantJob.json().data.file_id);
        const tenantExportFile = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/files/tenant/${tenantJob.json().data.file_id}/download`,
            tenantToken,
        );
        assert.equal(tenantExportFile.statusCode, 200, tenantExportFile.body);
        assert.ok(tenantExportFile.rawPayload.toString('utf8').includes('成员 ID'));

        const tenantNotifications = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/notifications?limit=50`,
            tenantToken,
        );
        assert.equal(tenantNotifications.statusCode, 200, tenantNotifications.body);
        const tenantExportNotification = tenantNotifications
            .json()
            .data.items.find((item) => item.action_type === 'announcement.export');
        assert.ok(tenantExportNotification);
        assert.equal(
            String(tenantExportNotification.action_data.file_id),
            String(tenantJob.json().data.file_id),
        );

        await client.query(
            "UPDATE system.export_jobs SET created_at = clock_timestamp() - interval '30 days' WHERE id = $1",
            [tenantJobId],
        );
        await cleanupExportJobs(pools, config);
        const cleanedTenantJob = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/announcement-exports/${tenantJobId}`,
            tenantToken,
        );
        assert.equal(cleanedTenantJob.statusCode, 404);

        if (config.files.settingsKey) {
            let seenAuth = null;
            mockServer = http.createServer((request, response) => {
                seenAuth = request.headers.authorization ?? null;
                if (request.method === 'PUT') {
                    const chunks = [];
                    request.on('data', (chunk) => chunks.push(chunk));
                    request.on('end', () => {
                        response.writeHead(200, { etag: '"mock"' });
                        response.end();
                    });
                    return;
                }
                if (request.method === 'GET') {
                    response.writeHead(200, { 'content-type': 'text/plain' });
                    response.end('s3-object');
                    return;
                }
                response.writeHead(200);
                response.end();
            });
            await new Promise((resolve) => mockServer.listen(0, '127.0.0.1', resolve));
            const port = mockServer.address().port;

            const s3Create = await call('POST', '/api/platform/file-storages', platformToken, {
                name: `测试 S3-${Date.now()}`,
                provider: 's3',
                is_default: false,
                is_enabled: true,
                endpoint: `http://127.0.0.1:${port}`,
                region: 'us-east-1',
                bucket: 'mtap-test',
                prefix: 'attachments',
                path_style: true,
                access_key_id: 'AKIAEXAMPLE',
                secret_access_key: 'secret-value',
            });
            assert.equal(s3Create.statusCode, 200, s3Create.body);
            const s3Id = s3Create.json().data.storage_id;
            storageIds.push(s3Id);

            const s3Test = await call(
                'POST',
                `/api/platform/file-storages/${s3Id}/test`,
                platformToken,
                {},
            );
            assert.equal(s3Test.statusCode, 200, s3Test.body);
            assert.match(seenAuth ?? '', /^AWS4-HMAC-SHA256 Credential=AKIAEXAMPLE\//);

            const s3Second = await call('POST', '/api/platform/file-storages', platformToken, {
                name: `测试 S3 备用-${Date.now()}`,
                provider: 's3',
                is_default: false,
                is_enabled: true,
                endpoint: `http://127.0.0.1:${port}`,
                region: 'us-east-1',
                bucket: 'mtap-test-2',
                path_style: false,
                access_key_id: 'AKIAEXAMPLE2',
                secret_access_key: 'secret-value-2',
            });
            assert.equal(s3Second.statusCode, 200, s3Second.body);
            storageIds.push(s3Second.json().data.storage_id);

            const storages = await call('GET', '/api/platform/file-storages', platformToken);
            const items = storages.json().data.items;
            assert.ok(items.some((item) => item.id === s3Id));
            assert.equal(
                items.find((item) => item.id === s3Id).has_secret,
                true,
            );
            assert.equal(
                items.find((item) => item.id === s3Id).config.secret_access_key,
                undefined,
            );
        }
    } finally {
        for (const id of exportFileIds) {
            await client.query(
                `DELETE FROM system.platform_notifications
                 WHERE action_type = 'announcement.export' AND action_data->>'file_id' = $1`,
                [id],
            ).catch(() => {});
            await client.query(
                `DELETE FROM system.tenant_notifications
                 WHERE action_type = 'announcement.export' AND action_data->>'file_id' = $1`,
                [id],
            ).catch(() => {});
        }
        for (const id of exportJobIds) {
            await client.query('DELETE FROM system.export_jobs WHERE id = $1', [id]).catch(() => {});
        }
        for (const id of platformAnnouncementIds) {
            await client.query('DELETE FROM system.announcements WHERE id = $1', [id]).catch(() => {});
        }
        for (const id of tenantAnnouncementIds) {
            await client.query('DELETE FROM system.tenant_announcements WHERE id = $1', [id]).catch(() => {});
        }
        for (const id of storageIds) {
            await client.query('DELETE FROM system.platform_files WHERE storage_id = $1', [id]).catch(() => {});
            await client.query('DELETE FROM system.tenant_files WHERE storage_id = $1', [id]).catch(() => {});
            await client.query('DELETE FROM system.file_storages WHERE id = $1', [id]).catch(() => {});
        }
        if (previousDefault) {
            await client.query('UPDATE system.file_storages SET is_default = true WHERE id = $1', [
                previousDefault,
            ]).catch(() => {});
        }
        await app.close();
        await client.end();
        if (mockServer) {
            mockServer.closeAllConnections?.();
            await new Promise((resolve) => mockServer.close(resolve));
        }
        await rm(root, { recursive: true, force: true });
    }
});
