import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);
const uniqueCode = `test-${Date.now()}`;

test('平台端租户生命周期接口', { skip: !enabled }, async () => {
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

        const created = await app.inject({
            method: 'POST',
            url: '/api/platform/tenants',
            headers: { authorization },
            payload: {
                code: uniqueCode,
                name: '接口测试租户',
                owner_user_id: '1',
                description: 'contract test',
                timezone: 'UTC',
                locale: 'zh-CN',
            },
        });
        assert.equal(created.statusCode, 200, created.body);
        const tenant = created.json().data.tenant;
        assert.equal(tenant.status, 'pending');
        assert.equal(tenant.version, 1);
        const id = tenant.id;

        const detail = await app.inject({
            method: 'GET',
            url: `/api/platform/tenants/${id}`,
            headers: { authorization },
        });
        assert.equal(detail.statusCode, 200, detail.body);
        assert.equal(detail.json().data.tenant.code, uniqueCode);

        const staleUpdate = await app.inject({
            method: 'PATCH',
            url: `/api/platform/tenants/${id}`,
            headers: { authorization },
            payload: {
                code: uniqueCode,
                name: '错误版本',
                timezone: 'UTC',
                locale: 'zh-CN',
                version: 99,
            },
        });
        assert.equal(staleUpdate.statusCode, 409, staleUpdate.body);
        assert.equal(staleUpdate.json().code, 'VERSION_CONFLICT');

        const updated = await app.inject({
            method: 'PATCH',
            url: `/api/platform/tenants/${id}`,
            headers: { authorization },
            payload: {
                code: uniqueCode,
                name: '接口测试租户-更新',
                timezone: 'UTC',
                locale: 'zh-CN',
                version: 1,
            },
        });
        assert.equal(updated.statusCode, 200, updated.body);
        assert.equal(updated.json().data.tenant.version, 2);

        const conflict = await app.inject({
            method: 'POST',
            url: `/api/platform/tenants/${id}/suspend`,
            headers: { authorization },
            payload: {},
        });
        assert.equal(conflict.statusCode, 409, conflict.body);
        assert.equal(conflict.json().code, 'STATE_CONFLICT');

        const closed = await app.inject({
            method: 'POST',
            url: `/api/platform/tenants/${id}/close`,
            headers: { authorization },
            payload: { reason: 'contract test close' },
        });
        assert.equal(closed.statusCode, 200, closed.body);
        assert.equal(closed.json().data.tenant.status, 'closed');
    } finally {
        await app.close();
    }
});
