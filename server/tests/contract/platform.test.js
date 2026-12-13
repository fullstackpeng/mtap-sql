import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../../src/app.js';
import { createPools, loadConfig } from '../../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

test('GET /api/platform/tenants 返回租户列表并支持游标分页', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });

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
        const authorization = `Bearer ${login.json().data.access_token}`;

        const first = await app.inject({
            method: 'GET',
            url: '/api/platform/tenants?limit=1',
            headers: { authorization },
        });
        assert.equal(first.statusCode, 200, first.body);
        const firstData = first.json().data;
        assert.equal(firstData.ok, true);
        assert.equal(firstData.items.length, 1);
        assert.ok(Number(firstData.total) >= 1);
        assert.equal(firstData.limit, 1);
        assert.equal(firstData.offset, 0);
        assert.ok(firstData.next_cursor);
        assert.equal(typeof firstData.items[0].id, 'string');

        const offsetPage = await app.inject({
            method: 'GET',
            url: '/api/platform/tenants?limit=20&offset=0',
            headers: { authorization },
        });
        assert.equal(offsetPage.statusCode, 200, offsetPage.body);
        assert.ok(offsetPage.json().data.items.length >= 1);
        assert.ok(Number(offsetPage.json().data.total) >= 1);

        const second = await app.inject({
            method: 'GET',
            url: `/api/platform/tenants?limit=1&cursor=${firstData.next_cursor}`,
            headers: { authorization },
        });
        assert.equal(second.statusCode, 200, second.body);
        assert.equal(second.json().data.ok, true);

        const filtered = await app.inject({
            method: 'GET',
            url: '/api/platform/tenants?status=active',
            headers: { authorization },
        });
        assert.equal(filtered.statusCode, 200, filtered.body);
        assert.equal(filtered.json().data.ok, true);
    } finally {
        await app.close();
    }
});

test('字典列表返回分页 total', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });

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
        const authorization = `Bearer ${login.json().data.access_token}`;

        const response = await app.inject({
            method: 'GET',
            url: '/api/platform/dictionaries?limit=1&offset=0',
            headers: { authorization },
        });
        assert.equal(response.statusCode, 200, response.body);
        const data = response.json().data;
        assert.equal(data.ok, true);
        assert.ok(Number(data.total) >= 1);
        assert.equal(data.limit, 1);
    } finally {
        await app.close();
    }
});
