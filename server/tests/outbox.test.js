import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import pg from 'pg';
import { createPools, loadConfig } from '../src/config/index.js';
import { outboxRepository } from '../src/modules/outbox/repository.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

test('Outbox 入队、领取、完成、重试与过期回收', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const prefix = `test-${Date.now()}-${Math.random().toString(16).slice(2)}`;
    let deadId = null;

    try {
        const firstId = randomUUID();
        const enqueued = await outboxRepository.enqueue(pools.platform, {
            eventId: firstId,
            eventType: 'test.outbox',
            dedupeKey: `${prefix}-success`,
            payload: { value: 1 },
            maxAttempts: 3,
        });
        assert.equal(enqueued.ok, true, JSON.stringify(enqueued));
        assert.equal(enqueued.event_id, firstId);

        const claimed = await outboxRepository.claim(pools.worker, 10, 120);
        assert.equal(claimed.ok, true);
        const first = claimed.events.find((item) => item.event_id === firstId);
        assert.ok(first);

        const succeeded = await outboxRepository.complete(
            pools.worker,
            first.event_id,
            first.lease_token,
            'succeeded',
            null,
        );
        assert.equal(succeeded.ok, true);
        assert.equal(succeeded.status, 'succeeded');

        const retryId = randomUUID();
        await outboxRepository.enqueue(pools.platform, {
            eventId: retryId,
            eventType: 'test.outbox',
            dedupeKey: `${prefix}-retry`,
            payload: { value: 2 },
            maxAttempts: 3,
        });
        const claimedRetry = await outboxRepository.claim(pools.worker, 10, 120);
        const retryEvent = claimedRetry.events.find((item) => item.event_id === retryId);
        assert.ok(retryEvent);
        const retried = await outboxRepository.complete(
            pools.worker,
            retryEvent.event_id,
            retryEvent.lease_token,
            'retry',
            'TEST_RETRY',
        );
        assert.equal(retried.ok, true);
        assert.equal(retried.status, 'pending');

        const retryRow = await client.query(
            `SELECT status, available_at > clock_timestamp() AS delayed, last_error_code
             FROM system.outbox_events WHERE event_id = $1`,
            [retryId],
        );
        assert.equal(retryRow.rows[0].status, 'pending');
        assert.equal(retryRow.rows[0].delayed, true);
        assert.equal(retryRow.rows[0].last_error_code, 'TEST_RETRY');

        deadId = randomUUID();
        await outboxRepository.enqueue(pools.platform, {
            eventId: deadId,
            eventType: 'test.outbox',
            dedupeKey: `${prefix}-dead`,
            payload: { value: 3 },
            maxAttempts: 1,
        });
        const claimedDead = await outboxRepository.claim(pools.worker, 10, 120);
        const deadEvent = claimedDead.events.find((item) => item.event_id === deadId);
        assert.ok(deadEvent);
        const dead = await outboxRepository.complete(
            pools.worker,
            deadEvent.event_id,
            deadEvent.lease_token,
            'retry',
            'TEST_DEAD',
        );
        assert.equal(dead.status, 'dead');

        const recoverId = randomUUID();
        await outboxRepository.enqueue(pools.platform, {
            eventId: recoverId,
            eventType: 'test.outbox',
            dedupeKey: `${prefix}-recover`,
            payload: { value: 4 },
            maxAttempts: 3,
        });
        const claimedRecover = await outboxRepository.claim(pools.worker, 10, 120);
        const recoverEvent = claimedRecover.events.find((item) => item.event_id === recoverId);
        assert.ok(recoverEvent);
        await client.query(
            `UPDATE system.outbox_events
             SET lease_until = clock_timestamp() - interval '1 minute'
             WHERE event_id = $1`,
            [recoverId],
        );
        const recovered = await outboxRepository.recover(pools.worker, 50);
        assert.equal(recovered.ok, true);
        assert.ok(recovered.recovered >= 1);
        const recoveredRow = await client.query(
            `SELECT status FROM system.outbox_events WHERE event_id = $1`,
            [recoverId],
        );
        assert.equal(recoveredRow.rows[0].status, 'pending');

        const deadAudit = await client.query(
            `SELECT outcome, actor_service FROM audit.platform_operations
             WHERE event_type = 'platform.outbox.dead' AND request_id = $1`,
            [deadId],
        );
        assert.equal(deadAudit.rowCount, 1);
        assert.equal(deadAudit.rows[0].outcome, 'failure');
        assert.equal(deadAudit.rows[0].actor_service, 'outbox_worker');

        const deadNotification = await client.query(
            `SELECT 1 FROM system.platform_notifications
             WHERE event_key LIKE $1`,
            [`outbox.dead:${deadId}:%`],
        );
        assert.ok(deadNotification.rowCount >= 1);

        await client.query('BEGIN');
        try {
            await client.query('SET LOCAL ROLE platform_api');
            await assert.rejects(
                () => client.query('SELECT system.claim_outbox_events(1, 120)'),
                /permission denied/,
            );
        } finally {
            await client.query('ROLLBACK');
        }

        await client.query('BEGIN');
        try {
            await client.query('SET LOCAL ROLE worker_api');
            const workerClaim = await client.query(
                'SELECT system.claim_outbox_events(1, 120) AS result',
            );
            assert.equal(workerClaim.rows[0].result.ok, true);
        } finally {
            await client.query('ROLLBACK');
        }
    } finally {
        await client.query(
            `DELETE FROM system.outbox_attempts
             WHERE event_id IN (SELECT event_id FROM system.outbox_events WHERE dedupe_key LIKE $1)`,
            [`${prefix}%`],
        );
        if (deadId) {
            await client.query('DELETE FROM system.platform_notifications WHERE event_key LIKE $1', [
                `outbox.dead:${deadId}:%`,
            ]);
        }
        await client.query('DELETE FROM system.outbox_events WHERE dedupe_key LIKE $1', [
            `${prefix}%`,
        ]);
        await client.end();
        await Promise.allSettled([
            pools.platform.end(),
            pools.auth.end(),
            pools.tenant.end(),
            pools.worker.end(),
        ]);
    }
});
