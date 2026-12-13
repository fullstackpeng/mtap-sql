import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

test('产品目录、套餐版本发布与不可变性', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const unique = `test_${Date.now()}`;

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
        assert.equal(login.statusCode, 200);
        const token = login.json().data.access_token;
        const headers = { authorization: `Bearer ${token}` };

        const call = (method, url, payload) =>
            app.inject({ method, url, headers, payload });

        const productResponse = await call('POST', '/api/platform/products', {
            code: unique,
            name: '测试产品',
            description: '契约测试',
        });
        assert.equal(productResponse.statusCode, 200);
        const productId = productResponse.json().data.product_id;

        const activateProduct = await call('POST', `/api/platform/products/${productId}/activate`, {
            version: 1,
        });
        assert.equal(activateProduct.statusCode, 200);

        const featureResponse = await call('POST', `/api/platform/products/${productId}/features`, {
            code: 'feature_a',
            name: '功能 A',
        });
        assert.equal(featureResponse.statusCode, 200);
        const featureId = featureResponse.json().data.feature_id;

        const quotaResponse = await call('POST', `/api/platform/products/${productId}/quotas`, {
            code: 'members',
            name: '成员数',
            unit: 'count',
            meter_type: 'gauge',
        });
        assert.equal(quotaResponse.statusCode, 200);
        const quotaId = quotaResponse.json().data.quota_id;

        const planResponse = await call('POST', '/api/platform/plans', {
            product_id: productId,
            code: 'basic',
            name: '基础版',
        });
        assert.equal(planResponse.statusCode, 200);
        const planId = planResponse.json().data.plan_id;

        const activatePlan = await call('POST', `/api/platform/plans/${planId}/activate`, {
            version: 1,
        });
        assert.equal(activatePlan.statusCode, 200);

        const versionResponse = await call('POST', `/api/platform/plans/${planId}/versions`, {
            currency: 'CNY',
            price_amount: '99.00',
            duration_days: 365,
            trial_days: 7,
        });
        assert.equal(versionResponse.statusCode, 200);
        const planVersionId = versionResponse.json().data.plan_version_id;

        const entitlementResponse = await call(
            'PUT',
            `/api/platform/plan-versions/${planVersionId}/entitlements`,
            {
                features: [{ feature_id: featureId, is_enabled: true }],
                quotas: [{ quota_id: quotaId, is_unlimited: false, limit_value: '10' }],
                version: 1,
            },
        );
        assert.equal(entitlementResponse.statusCode, 200);
        assert.equal(entitlementResponse.json().data.version, 2);

        const publishResponse = await call(
            'POST',
            `/api/platform/plan-versions/${planVersionId}/publish`,
            { version: 2 },
        );
        assert.equal(publishResponse.statusCode, 200);
        assert.equal(publishResponse.json().data.status, 'published');

        const productDetail = await call('GET', `/api/platform/products/${productId}`);
        assert.equal(productDetail.statusCode, 200);
        const detail = productDetail.json().data;
        assert.equal(detail.product.code, unique);
        assert.equal(detail.features.length, 1);
        assert.equal(detail.quotas.length, 1);
        assert.equal(detail.quotas[0].meter_type, 'gauge');

        const products = await call('GET', '/api/platform/products?limit=10&offset=0');
        assert.equal(products.statusCode, 200);
        assert.ok(products.json().data.items.some((item) => item.id === productId));

        const plans = await call('GET', `/api/platform/plans?product_id=${productId}`);
        assert.equal(plans.statusCode, 200);
        assert.equal(plans.json().data.items[0].published_version_no, 1);

        const versions = await call('GET', `/api/platform/plans/${planId}/versions`);
        assert.equal(versions.statusCode, 200);
        assert.equal(versions.json().data.items[0].status, 'published');

        const versionDetail = await call('GET', `/api/platform/plan-versions/${planVersionId}`);
        assert.equal(versionDetail.statusCode, 200);
        assert.equal(versionDetail.json().data.version.price_amount, '99.0000');
        assert.equal(versionDetail.json().data.quotas[0].limit_value, '10');

        const immutable = await call(
            'PUT',
            `/api/platform/plan-versions/${planVersionId}/entitlements`,
            {
                features: [{ feature_id: featureId, is_enabled: false }],
                quotas: [],
                version: 3,
            },
        );
        assert.equal(immutable.statusCode, 409);
        assert.equal(immutable.json().code, 'VERSION_IMMUTABLE');

        const publishAgain = await call(
            'POST',
            `/api/platform/plan-versions/${planVersionId}/publish`,
            { version: 3 },
        );
        assert.equal(publishAgain.statusCode, 409);
        assert.equal(publishAgain.json().code, 'VERSION_IMMUTABLE');

        const staleUpdate = await call('PATCH', `/api/platform/products/${productId}`, {
            name: '过期版本',
            version: 1,
        });
        assert.equal(staleUpdate.statusCode, 409);
        assert.equal(staleUpdate.json().code, 'VERSION_CONFLICT');

        const retireVersion = await call(
            'POST',
            `/api/platform/plan-versions/${planVersionId}/retire`,
            { version: 3 },
        );
        assert.equal(retireVersion.statusCode, 200);
        assert.equal(retireVersion.json().data.status, 'retired');

        const retirePlan = await call('POST', `/api/platform/plans/${planId}/retire`, {
            version: 2,
        });
        assert.equal(retirePlan.statusCode, 200);

        const retireProduct = await call('POST', `/api/platform/products/${productId}/retire`, {
            version: 2,
        });
        assert.equal(retireProduct.statusCode, 200);
    } finally {
        await app.close();
    }
});
