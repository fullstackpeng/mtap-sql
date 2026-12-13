import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

test('平台 Outbox 列表、详情与人工重放', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const eventId = randomUUID();
    const dedupeKey = `management-${Date.now()}-${Math.random().toString(16).slice(2)}`;

    try {
        await client.query(
            `INSERT INTO system.outbox_events
                (event_id, event_type, dedupe_key, payload, status,
                 attempt_count, max_attempts, last_error_code, finished_at)
             VALUES ($1, 'test.management', $2, '{"value":1}'::jsonb, 'dead',
                     8, 8, 'TEST_DEAD', clock_timestamp())`,
            [eventId, dedupeKey],
        );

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

        const list = await call(
            'GET',
            '/api/platform/outbox?status=dead&event_type=test.management&limit=20&offset=0',
        );
        assert.equal(list.statusCode, 200, list.body);
        const item = list.json().data.items.find((row) => row.event_id === eventId);
        assert.ok(item, list.body);
        assert.equal(item.status, 'dead');
        assert.equal(item.last_error_code, 'TEST_DEAD');

        const stats = await call('GET', '/api/platform/outbox/stats');
        assert.equal(stats.statusCode, 200, stats.body);
        assert.ok(Number(stats.json().data.dead) >= 1);

        const detail = await call('GET', `/api/platform/outbox/${eventId}`);
        assert.equal(detail.statusCode, 200, detail.body);
        assert.deepEqual(detail.json().data.event.payload, { value: 1 });

        const replay = await call('POST', `/api/platform/outbox/${eventId}/replay`, {
            reason: '测试人工重放',
        });
        assert.equal(replay.statusCode, 200, replay.body);
        assert.equal(replay.json().data.status, 'pending');

        const row = await client.query(
            `SELECT status, attempt_count, finished_at, last_error_code
             FROM system.outbox_events WHERE event_id = $1`,
            [eventId],
        );
        assert.equal(row.rows[0].status, 'pending');
        assert.equal(row.rows[0].attempt_count, 0);
        assert.equal(row.rows[0].finished_at, null);
        assert.equal(row.rows[0].last_error_code, null);

        const audit = await client.query(
            `SELECT outcome FROM audit.platform_operations
             WHERE event_type = 'platform.outbox.replay' ORDER BY created_at DESC LIMIT 1`,
        );
        assert.equal(audit.rows[0].outcome, 'success');
    } finally {
        await client.query(
            `DELETE FROM system.outbox_attempts
             WHERE event_id IN (SELECT event_id FROM system.outbox_events WHERE dedupe_key = $1)`,
            [dedupeKey],
        );
        await client.query('DELETE FROM system.outbox_events WHERE dedupe_key = $1', [dedupeKey]);
        await client.end();
        await app.close();
    }
});
