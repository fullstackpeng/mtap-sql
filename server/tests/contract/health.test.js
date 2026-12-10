import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../../src/app.js';
import { loadConfig } from '../../src/config/index.js';

function fakePools() {
    const pool = {
        query: async () => ({ rows: [{ '?column?': 1 }] }),
        end: async () => {},
    };
    return { auth: pool, platform: pool, tenant: pool };
}

test('GET /health/live 返回统一响应并设置 request id', async () => {
    const app = await buildApp({ config: loadConfig(), pools: fakePools(), logger: false });
    const response = await app.inject({ method: 'GET', url: '/health/live' });

    assert.equal(response.statusCode, 200);
    assert.equal(response.json().code, 'OK');
    assert.equal(response.json().data.status, 'ok');
    assert.ok(response.headers['x-request-id']);

    await app.close();
});

test('GET /health/ready 在依赖不可用时返回 503', async () => {
    const brokenPool = {
        query: async () => {
            throw new Error('unavailable');
        },
        end: async () => {},
    };
    const app = await buildApp({
        config: loadConfig(),
        pools: { auth: brokenPool, platform: brokenPool, tenant: brokenPool },
        logger: false,
    });
    const response = await app.inject({ method: 'GET', url: '/health/ready' });

    assert.equal(response.statusCode, 503);
    assert.equal(response.json().code, 'DEPENDENCY_UNAVAILABLE');

    await app.close();
});
