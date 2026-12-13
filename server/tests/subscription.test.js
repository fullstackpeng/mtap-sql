import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app) {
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

async function createCatalog(app, authorization, { code, name, trialDays, price = '99.00' }) {
    const call = (method, url, payload) =>
        app.inject({ method, url, headers: { authorization }, payload });

    const product = await call('POST', '/api/platform/products', { code, name });
    assert.equal(product.statusCode, 200, product.body);
    const productId = product.json().data.product_id;
    await call('POST', `/api/platform/products/${productId}/activate`, { version: 1 });

    const plan = await call('POST', '/api/platform/plans', {
        product_id: productId,
        code: 'basic',
        name: '基础版',
    });
    assert.equal(plan.statusCode, 200, plan.body);
    const planId = plan.json().data.plan_id;
    await call('POST', `/api/platform/plans/${planId}/activate`, { version: 1 });

    const version = await call('POST', `/api/platform/plans/${planId}/versions`, {
        currency: 'CNY',
        price_amount: price,
        duration_days: 30,
        trial_days: trialDays,
    });
    assert.equal(version.statusCode, 200, version.body);
    const versionId = version.json().data.plan_version_id;
    await call('PUT', `/api/platform/plan-versions/${versionId}/entitlements`, {
        features: [],
        quotas: [],
        version: 1,
    });
    await call('POST', `/api/platform/plan-versions/${versionId}/publish`, { version: 2 });

    return { productId, planId, versionId };
}

test('订阅开通、幂等、续期、换套餐、暂停恢复与关闭', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const suffix = Date.now();

    try {
        const authorization = await login(app);
        const call = (method, url, payload) =>
            app.inject({ method, url, headers: { authorization }, payload });

        const tenants = await call('GET', '/api/platform/tenants?keyword=dev-tenant&limit=10');
        assert.equal(tenants.statusCode, 200, tenants.body);
        const tenantId = tenants.json().data.items[0].id;

        const catalog = await createCatalog(app, authorization, {
            code: `sub_${suffix}`,
            name: '订阅测试产品',
            trialDays: 5,
        });

        const createKey = randomUUID();
        const createPayload = {
            product_id: catalog.productId,
            plan_version_id: catalog.versionId,
            period_type: 'standard',
            idempotency_key: createKey,
        };
        const created = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            createPayload,
        );
        assert.equal(created.statusCode, 200, created.body);
        const createdData = created.json().data;
        assert.equal(createdData.ok, true);
        assert.equal(createdData.status, 'open');
        const subscriptionId = createdData.subscription_id;

        const replay = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            createPayload,
        );
        assert.equal(replay.statusCode, 200, replay.body);
        assert.equal(replay.json().data.period_id, createdData.period_id);

        const conflict = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            { ...createPayload, period_type: 'trial' },
        );
        assert.equal(conflict.statusCode, 409, conflict.body);
        assert.equal(conflict.json().code, 'IDEMPOTENCY_CONFLICT');

        const overlap = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            { ...createPayload, idempotency_key: randomUUID() },
        );
        assert.equal(overlap.statusCode, 409, overlap.body);
        assert.equal(overlap.json().code, 'PERIOD_OVERLAP');

        const list = await call(
            'GET',
            `/api/platform/tenants/${tenantId}/subscriptions?limit=20&offset=0`,
        );
        assert.equal(list.statusCode, 200, list.body);
        assert.ok(list.json().data.items.some((item) => item.id === subscriptionId));

        const secondVersion = await call(
            'POST',
            `/api/platform/plans/${catalog.planId}/versions`,
            {
                currency: 'CNY',
                price_amount: '199.00',
                duration_days: 30,
                trial_days: 0,
            },
        );
        assert.equal(secondVersion.statusCode, 200, secondVersion.body);
        const secondVersionId = secondVersion.json().data.plan_version_id;
        await call('PUT', `/api/platform/plan-versions/${secondVersionId}/entitlements`, {
            features: [],
            quotas: [],
            version: 1,
        });
        await call('POST', `/api/platform/plan-versions/${secondVersionId}/publish`, {
            version: 2,
        });

        const renewed = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/renew`,
            { plan_version_id: secondVersionId, idempotency_key: randomUUID() },
        );
        assert.equal(renewed.statusCode, 200, renewed.body);
        assert.ok(renewed.json().data.period_id);

        const detail = await call('GET', `/api/platform/subscriptions/${subscriptionId}`);
        assert.equal(detail.statusCode, 200, detail.body);
        const periods = detail.json().data.periods;
        assert.equal(periods.length, 2);
        const future = periods.find(
            (period) => period.status === 'valid' && Date.parse(period.starts_at) > Date.now(),
        );
        assert.ok(future);

        const cancelled = await call(
            'POST',
            `/api/platform/subscription-periods/${future.id}/cancel`,
            { idempotency_key: randomUUID() },
        );
        assert.equal(cancelled.statusCode, 200, cancelled.body);
        assert.equal(cancelled.json().data.status, 'cancelled');

        const changed = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/change-plan`,
            {
                plan_version_id: secondVersionId,
                immediate: true,
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(changed.statusCode, 200, changed.body);

        const suspended = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/suspend`,
            { idempotency_key: randomUUID() },
        );
        assert.equal(suspended.statusCode, 200, suspended.body);
        assert.equal(suspended.json().data.effective_status, 'suspended');

        const resumed = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/resume`,
            { idempotency_key: randomUUID() },
        );
        assert.equal(resumed.statusCode, 200, resumed.body);
        assert.equal(resumed.json().data.effective_status, 'active');

        const closed = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/close`,
            { idempotency_key: randomUUID() },
        );
        assert.equal(closed.statusCode, 200, closed.body);
        assert.equal(closed.json().data.status, 'closed');

        const renewClosed = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/renew`,
            { plan_version_id: secondVersionId, idempotency_key: randomUUID() },
        );
        assert.equal(renewClosed.statusCode, 409, renewClosed.body);
        assert.equal(renewClosed.json().code, 'STATE_CONFLICT');

        const trialCatalog = await createCatalog(app, authorization, {
            code: `trial_${suffix}`,
            name: '试用产品',
            trialDays: 7,
        });
        const trial = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            {
                product_id: trialCatalog.productId,
                plan_version_id: trialCatalog.versionId,
                period_type: 'trial',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(trial.statusCode, 200, trial.body);
        const trialDetail = await call(
            'GET',
            `/api/platform/subscriptions/${trial.json().data.subscription_id}`,
        );
        const trialPeriod = trialDetail.json().data.periods[0];
        assert.equal(trialPeriod.period_type, 'trial');
        assert.equal(trialPeriod.quoted_amount, '0.0000');

        const noTrialCatalog = await createCatalog(app, authorization, {
            code: `notrial_${suffix}`,
            name: '无试用产品',
            trialDays: 0,
        });
        const invalidTrial = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            {
                product_id: noTrialCatalog.productId,
                plan_version_id: noTrialCatalog.versionId,
                period_type: 'trial',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(invalidTrial.statusCode, 422, invalidTrial.body);
        assert.equal(invalidTrial.json().code, 'PRECONDITION_FAILED');
    } finally {
        await app.close();
    }
});
