import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../../src/app.js';
import { createPools, loadConfig } from '../../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

function cookiePair(setCookie) {
    const headers = Array.isArray(setCookie) ? setCookie : [setCookie];
    return headers[0].split(';')[0];
}

test('平台端登录 -> me -> 刷新 -> 登出', { skip: !enabled }, async () => {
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
        const accessToken = login.json().data.access_token;
        const refreshCookie = cookiePair(login.headers['set-cookie']);
        assert.ok(accessToken);
        assert.match(refreshCookie, /^platform_refresh=/);

        const me = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${accessToken}` },
        });
        assert.equal(me.statusCode, 200, me.body);
        assert.equal(me.json().data.status, 'active');

        const platformMe = await app.inject({
            method: 'GET',
            url: '/api/platform/me',
            headers: { authorization: `Bearer ${accessToken}` },
        });
        assert.equal(platformMe.statusCode, 200, platformMe.body);
        assert.ok(platformMe.json().data.permissions.includes('platform:member:list'));

        const refreshed = await app.inject({
            method: 'POST',
            url: '/api/auth/refresh',
            headers: {
                cookie: refreshCookie,
                origin: config.origins.platform,
            },
        });
        assert.equal(refreshed.statusCode, 200, refreshed.body);
        const nextAccessToken = refreshed.json().data.access_token;
        const nextRefreshCookie = cookiePair(refreshed.headers['set-cookie']);
        assert.notEqual(nextAccessToken, accessToken);

        const oldAccess = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${accessToken}` },
        });
        assert.equal(oldAccess.statusCode, 401);

        const logout = await app.inject({
            method: 'POST',
            url: '/api/auth/logout',
            headers: {
                authorization: `Bearer ${nextAccessToken}`,
                cookie: nextRefreshCookie,
                origin: config.origins.platform,
            },
        });
        assert.equal(logout.statusCode, 200, logout.body);

        const afterLogout = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${nextAccessToken}` },
        });
        assert.equal(afterLogout.statusCode, 401);
    } finally {
        await app.close();
    }
});

test('错误密码返回 401 且不泄露敏感信息', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });

    try {
        const response = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: {
                username: 'devadmin',
                password: 'definitely-wrong',
                audience: 'platform',
            },
        });
        assert.equal(response.statusCode, 401);
        assert.equal(response.json().data, null);
        assert.equal(response.json().code, 'INVALID_CREDENTIALS');
        assert.doesNotMatch(response.body, /password_hash|stack|SQLSTATE/i);
    } finally {
        await app.close();
    }
});
