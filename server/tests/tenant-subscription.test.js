import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

async function platformLogin(app) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: {
            username: 'devadmin',
            password: process.env.DEV_PASSWORD,
            audience: 'platform',
        },
    });
    assert.equal(response.statusCode, 200, response.body);
    return `Bearer ${response.json().data.access_token}`;
}

async function tenantLogin(app) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: {
            username: 'devadmin',
            password: process.env.DEV_PASSWORD,
            audience: 'tenant',
        },
    });
    assert.equal(response.statusCode, 200, response.body);
    return `Bearer ${response.json().data.access_token}`;
}

test('租户端订阅读取与 RBAC 默认拒绝', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const suffix = Date.now();

    try {
        const platformAuthorization = await platformLogin(app);
        const platformCall = (method, url, payload) =>
            app.inject({ method, url, headers: { authorization: platformAuthorization }, payload });

        const tenants = await platformCall('GET', '/api/platform/tenants?keyword=dev-tenant&limit=10');
        const tenantId = tenants.json().data.items[0].id;

        const code = `tenant_api_${suffix}`;
        const product = await platformCall('POST', '/api/platform/products', {
            code,
            name: '租户端订阅测试产品',
        });
        const productId = product.json().data.product_id;
        await platformCall('POST', `/api/platform/products/${productId}/activate`, { version: 1 });

        const feature = await platformCall('POST', `/api/platform/products/${productId}/features`, {
            code: 'export',
            name: '导出功能',
        });
        const featureId = feature.json().data.feature_id;
        const quota = await platformCall('POST', `/api/platform/products/${productId}/quotas`, {
            code: 'members',
            name: '成员数',
            unit: 'count',
            meter_type: 'gauge',
        });
        const quotaId = quota.json().data.quota_id;

        const plan = await platformCall('POST', '/api/platform/plans', {
            product_id: productId,
            code: 'basic',
            name: '基础版',
        });
        const planId = plan.json().data.plan_id;
        await platformCall('POST', `/api/platform/plans/${planId}/activate`, { version: 1 });

        const version = await platformCall('POST', `/api/platform/plans/${planId}/versions`, {
            currency: 'CNY',
            price_amount: '99.00',
            duration_days: 30,
            trial_days: 0,
        });
        const versionId = version.json().data.plan_version_id;
        await platformCall('PUT', `/api/platform/plan-versions/${versionId}/entitlements`, {
            features: [{ feature_id: featureId, is_enabled: true }],
            quotas: [{ quota_id: quotaId, is_unlimited: false, limit_value: '10' }],
            version: 1,
        });
        await platformCall('POST', `/api/platform/plan-versions/${versionId}/publish`, {
            version: 2,
        });

        const subscription = await platformCall(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            {
                product_id: productId,
                plan_version_id: versionId,
                period_type: 'standard',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(subscription.statusCode, 200, subscription.body);
        const subscriptionId = subscription.json().data.subscription_id;

        await platformCall('POST', `/api/platform/subscriptions/${subscriptionId}/reconcile`, {
            quota_id: quotaId,
            used_value: '3',
            reason: '租户接口测试',
            idempotency_key: randomUUID(),
        });

        const authorization = await tenantLogin(app);
        const tenantCall = (method, url, payload) =>
            app.inject({ method, url, headers: { authorization }, payload });

        const subscriptions = await tenantCall(
            'GET',
            `/api/tenant/tenants/${tenantId}/subscriptions?limit=100&offset=0`,
        );
        assert.equal(subscriptions.statusCode, 200, subscriptions.body);
        const subscriptionsData = subscriptions.json().data;
        assert.equal(subscriptionsData.ok, true);
        assert.ok(Number(subscriptionsData.total) >= 1);
        assert.equal(subscriptionsData.limit, 100);
        assert.ok(
            subscriptionsData.subscriptions.some(
                (item) => item.product_id === productId && item.status === 'open',
            ),
        );

        const entitlements = await tenantCall(
            'GET',
            `/api/tenant/tenants/${tenantId}/entitlements`,
        );
        assert.equal(entitlements.statusCode, 200, entitlements.body);
        const entitlementData = entitlements.json().data;
        const item = entitlementData.subscriptions.find(
            (entry) => entry.subscription.product_id === productId,
        );
        assert.ok(item);
        assert.equal(item.features[0].effective_enabled, true);
        assert.equal(item.quotas[0].effective_limit_value, '10');

        const usage = await tenantCall(
            'GET',
            `/api/tenant/tenants/${tenantId}/quota-usage`,
        );
        assert.equal(usage.statusCode, 200, usage.body);
        assert.ok(
            usage.json().data.items.some(
                (entry) => entry.quota_id === quotaId && entry.used_value === '3',
            ),
        );

        const noToken = await app.inject({
            method: 'GET',
            url: `/api/tenant/tenants/${tenantId}/subscriptions`,
        });
        assert.equal(noToken.statusCode, 401);

        const platformTokenAsTenant = await app.inject({
            method: 'GET',
            url: `/api/tenant/tenants/${tenantId}/subscriptions`,
            headers: { authorization: platformAuthorization },
        });
        assert.equal(platformTokenAsTenant.statusCode, 403);
        assert.equal(platformTokenAsTenant.json().code, 'AUDIENCE_MISMATCH');
    } finally {
        await app.close();
    }
});
