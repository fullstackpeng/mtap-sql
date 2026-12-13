import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

test('平台登录要求 active 平台成员身份', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });

    try {
        const tenantOnly = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devmember',
                password: process.env.DEV_PASSWORD,
                audience: 'platform',
            },
        });
        assert.equal(tenantOnly.statusCode, 403, tenantOnly.body);
        assert.equal(tenantOnly.json().code, 'NOT_PLATFORM_MEMBER');

        const tenantLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devmember',
                password: process.env.DEV_PASSWORD,
                audience: 'tenant',
            },
        });
        assert.equal(tenantLogin.statusCode, 200, tenantLogin.body);
        assert.ok(tenantLogin.json().data.access_token);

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
        assert.ok(platformLogin.json().data.access_token);
    } finally {
        await app.close();
    }
});
