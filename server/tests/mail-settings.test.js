import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';
import { createMailService } from '../src/modules/mail/service.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

test('平台邮件设置：授权码加密保存且读取不回显', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const original = await client.query('SELECT * FROM system.mail_settings WHERE id = 1');

    try {
        const login = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devadmin',
                password: process.env.DEV_PASSWORD,
                audience: 'platform',
            },
        });
        assert.equal(login.statusCode, 200, login.body);
        const token = login.json().data.access_token;
        const call = (method, url, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const initial = await call('GET', '/api/platform/mail-settings');
        assert.equal(initial.statusCode, 200, initial.body);
        assert.equal(initial.json().data.smtp_secret_ciphertext, undefined);
        const version = initial.json().data.version;

        const updated = await call('PUT', '/api/platform/mail-settings', {
            enabled: false,
            smtp_host: 'smtp.qq.com',
            smtp_port: 465,
            smtp_secure: true,
            smtp_user: 'mail-test@qq.com',
            smtp_secret: 'qq-auth-code-test',
            from_name: 'mtap 测试',
            from_address: 'mail-test@qq.com',
            reply_to: null,
            tenant_app_url: 'http://127.0.0.1:5174',
            version,
        });
        assert.equal(updated.statusCode, 200, updated.body);
        assert.equal(updated.json().data.ok, true);

        const afterUpdate = await call('GET', '/api/platform/mail-settings');
        assert.equal(afterUpdate.statusCode, 200, afterUpdate.body);
        assert.equal(afterUpdate.json().data.has_secret, true);
        assert.equal(afterUpdate.json().data.smtp_secret_ciphertext, undefined);

        const ciphertext = await client.query(
            'SELECT smtp_secret_ciphertext, version FROM system.mail_settings WHERE id = 1',
        );
        assert.ok(ciphertext.rows[0].smtp_secret_ciphertext);
        assert.notEqual(
            ciphertext.rows[0].smtp_secret_ciphertext.toString('utf8'),
            'qq-auth-code-test',
        );

        const testSend = await call('POST', '/api/platform/mail-settings/test', {
            recipient: 'mail-test@qq.com',
        });
        assert.equal(testSend.statusCode, 200, testSend.body);
        assert.equal(testSend.json().data.sent, false);
        assert.equal(testSend.json().data.reason, 'MAIL_DISABLED');

        const enabled = await call('PUT', '/api/platform/mail-settings', {
            enabled: true,
            smtp_host: 'smtp.qq.com',
            smtp_port: 465,
            smtp_secure: true,
            smtp_user: 'mail-test@qq.com',
            from_name: 'mtap 测试',
            from_address: 'mail-test@qq.com',
            reply_to: null,
            tenant_app_url: 'http://127.0.0.1:5174',
            version: ciphertext.rows[0].version,
        });
        assert.equal(enabled.statusCode, 200, enabled.body);

        const mailService = createMailService(pools, config);
        const queued = await mailService.queueTenantInvitation({
            to: 'queued@example.com',
            tenantId: 1,
            invitationId: 999999,
            tenantName: '队列测试租户',
            inviterName: '队列测试',
            token: 'outbox-test-token',
            expiresAt: new Date(Date.now() + 3600_000).toISOString(),
            accountPending: false,
        });
        assert.equal(queued.queued, true, JSON.stringify(queued));
        await client.query(
            `UPDATE system.outbox_events
             SET available_at = clock_timestamp() + interval '1 hour'
             WHERE dedupe_key LIKE 'tenant-invitation:999999:%'`,
        );
        const queuedEvent = await client.query(
            `SELECT status FROM system.outbox_events
             WHERE event_type = 'email.tenant_invitation'
               AND dedupe_key LIKE 'tenant-invitation:999999:%'`,
        );
        assert.equal(queuedEvent.rowCount, 1);
        assert.equal(queuedEvent.rows[0].status, 'pending');

        const enabledRow = await client.query(
            'SELECT version FROM system.mail_settings WHERE id = 1',
        );
        const cleared = await call('PUT', '/api/platform/mail-settings', {
            enabled: false,
            smtp_host: 'smtp.qq.com',
            smtp_port: 465,
            smtp_secure: true,
            smtp_user: 'mail-test@qq.com',
            from_name: 'mtap 测试',
            from_address: 'mail-test@qq.com',
            reply_to: null,
            tenant_app_url: 'http://127.0.0.1:5174',
            clear_secret: true,
            version: enabledRow.rows[0].version,
        });
        assert.equal(cleared.statusCode, 200, cleared.body);

        const clearedSettings = await call('GET', '/api/platform/mail-settings');
        assert.equal(clearedSettings.json().data.has_secret, false);

        const rateRecipient = `rate-${Date.now()}@example.com`;
        for (let index = 0; index < 20; index += 1) {
            await client.query(
                `INSERT INTO system.mail_send_logs
                    (tenant_id, recipient, template_code, status)
                 VALUES (1, $1, 'tenant.invitation', 'sent')`,
                [rateRecipient],
            );
        }
        const tenantLimited = await client.query(
            'SELECT system.allow_mail_send(1, $1) AS result',
            [rateRecipient],
        );
        assert.equal(tenantLimited.rows[0].result.ok, false);
        assert.equal(tenantLimited.rows[0].result.reason, 'TENANT_RATE_LIMITED');

        await client.query(
            `INSERT INTO system.mail_send_logs
                (recipient, template_code, status)
             SELECT $1, 'tenant.invitation', 'sent' FROM generate_series(1, 5)`,
            [`recipient-${Date.now()}@example.com`],
        );
        const recipientLimited = await client.query(
            `SELECT system.allow_mail_send(NULL, recipient) AS result
             FROM system.mail_send_logs
             WHERE recipient LIKE 'recipient-%@example.com'
             ORDER BY id DESC LIMIT 1`,
        );
        assert.equal(recipientLimited.rows[0].result.ok, false);
        assert.equal(recipientLimited.rows[0].result.reason, 'RECIPIENT_RATE_LIMITED');

        await client.query(
            `DELETE FROM system.outbox_attempts
             WHERE event_id IN (SELECT event_id FROM system.outbox_events
                                WHERE dedupe_key LIKE 'tenant-invitation:999999:%')`,
        );
        await client.query(
            `DELETE FROM system.outbox_events
             WHERE dedupe_key LIKE 'tenant-invitation:999999:%'`,
        );
        await client.query(
            `DELETE FROM system.mail_send_logs
             WHERE recipient LIKE 'rate-%@example.com'
                OR recipient LIKE 'recipient-%@example.com'`,
        );
    } finally {
        if (original.rowCount === 1) {
            const row = original.rows[0];
            await client.query(
                `UPDATE system.mail_settings
                 SET enabled = $1, smtp_host = $2, smtp_port = $3, smtp_secure = $4,
                     smtp_user = $5, smtp_secret_ciphertext = $6, from_name = $7,
                     from_address = $8, reply_to = $9, tenant_app_url = $10,
                     version = $11, last_test_at = $12, last_test_status = $13,
                     last_test_error = $14
                 WHERE id = 1`,
                [
                    row.enabled,
                    row.smtp_host,
                    row.smtp_port,
                    row.smtp_secure,
                    row.smtp_user,
                    row.smtp_secret_ciphertext,
                    row.from_name,
                    row.from_address,
                    row.reply_to,
                    row.tenant_app_url,
                    row.version,
                    row.last_test_at,
                    row.last_test_status,
                    row.last_test_error,
                ],
            );
        }
        await client.end();
        await app.close();
    }
});
