import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app, audience) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: {
            username: 'devadmin',
            password: process.env.DEV_PASSWORD,
            audience,
        },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('平台运营概览与租户工作台概览返回真实统计结构', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    try {
        const platformToken = await login(app, 'platform');
        const platform = await app.inject({
            method: 'GET',
            url: '/api/platform/overview',
            headers: { authorization: `Bearer ${platformToken}` },
        });
        assert.equal(platform.statusCode, 200, platform.body);
        const po = platform.json().data;
        assert.equal(po.ok, true);
        assert.ok(po.stats);
        assert.equal(typeof po.stats.tenants_total, 'string');
        assert.equal(typeof po.stats.iot_gateways, 'string');
        assert.equal(po.trend.length, 7);
        assert.ok(Array.isArray(po.recent_tenants));
        assert.ok(Array.isArray(po.recent_events));

        const tenantToken = await login(app, 'tenant');
        const tenants = await app.inject({
            method: 'GET',
            url: '/api/tenant/tenants',
            headers: { authorization: `Bearer ${tenantToken}` },
        });
        const tenantId = tenants
            .json()
            .data.tenants.find((item) => item.code === 'dev-tenant').id;
        const tenant = await app.inject({
            method: 'GET',
            url: `/api/tenant/tenants/${tenantId}/overview`,
            headers: { authorization: `Bearer ${tenantToken}` },
        });
        assert.equal(tenant.statusCode, 200, tenant.body);
        const to = tenant.json().data;
        assert.equal(to.ok, true);
        assert.equal(to.tenant.code, 'dev-tenant');
        assert.ok(to.stats.member_quota);
        assert.equal(typeof to.stats.iot.enabled, 'boolean');
        assert.equal(to.trend.length, 7);
        assert.ok(Array.isArray(to.recent_events));
    } finally {
        await app.close();
    }
});
