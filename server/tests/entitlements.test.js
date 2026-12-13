import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;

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

async function createCatalog(app, authorization, suffix) {
    const call = (method, url, payload) =>
        app.inject({ method, url, headers: { authorization }, payload });

    const code = `ent_${suffix}`;
    const product = await call('POST', '/api/platform/products', {
        code,
        name: '权益测试产品',
    });
    const productId = product.json().data.product_id;
    await call('POST', `/api/platform/products/${productId}/activate`, { version: 1 });

    const feature = await call('POST', `/api/platform/products/${productId}/features`, {
        code: 'export',
        name: '导出功能',
    });
    const featureId = feature.json().data.feature_id;
    const quota = await call('POST', `/api/platform/products/${productId}/quotas`, {
        code: 'members',
        name: '成员数',
        unit: 'count',
        meter_type: 'gauge',
    });
    const quotaId = quota.json().data.quota_id;

    const plan = await call('POST', '/api/platform/plans', {
        product_id: productId,
        code: 'basic',
        name: '基础版',
    });
    const planId = plan.json().data.plan_id;
    await call('POST', `/api/platform/plans/${planId}/activate`, { version: 1 });

    const version = await call('POST', `/api/platform/plans/${planId}/versions`, {
        currency: 'CNY',
        price_amount: '99.00',
        duration_days: 30,
        trial_days: 0,
    });
    const versionId = version.json().data.plan_version_id;
    await call('PUT', `/api/platform/plan-versions/${versionId}/entitlements`, {
        features: [{ feature_id: featureId, is_enabled: true }],
        quotas: [{ quota_id: quotaId, is_unlimited: false, limit_value: '10' }],
        version: 1,
    });
    await call('POST', `/api/platform/plan-versions/${versionId}/publish`, { version: 2 });

    return { code, productId, featureId, quotaId, planId, versionId };
}

test('权益覆盖、配额对账与内部消费/释放', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const suffix = Date.now();

    try {
        const authorization = await login(app);
        const call = (method, url, payload) =>
            app.inject({ method, url, headers: { authorization }, payload });

        const tenants = await call('GET', '/api/platform/tenants?keyword=dev-tenant&limit=10');
        const tenantId = tenants.json().data.items[0].id;
        const catalog = await createCatalog(app, authorization, suffix);

        const subscription = await call(
            'POST',
            `/api/platform/tenants/${tenantId}/subscriptions`,
            {
                product_id: catalog.productId,
                plan_version_id: catalog.versionId,
                period_type: 'standard',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(subscription.statusCode, 200, subscription.body);
        const subscriptionId = subscription.json().data.subscription_id;

        const initial = await call(
            'GET',
            `/api/platform/subscriptions/${subscriptionId}/entitlements`,
        );
        assert.equal(initial.statusCode, 200, initial.body);
        const initialData = initial.json().data;
        assert.equal(initialData.features[0].source, 'plan');
        assert.equal(initialData.features[0].effective_enabled, true);
        assert.equal(initialData.quotas[0].effective_limit_value, '10');

        const startsAt = new Date().toISOString();
        const endsAt = new Date(Date.now() + 30 * 86400000).toISOString();

        const featureOverride = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/overrides`,
            {
                kind: 'feature',
                target_id: catalog.featureId,
                is_enabled: false,
                starts_at: startsAt,
                ends_at: endsAt,
                reason: '临时关闭导出',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(featureOverride.statusCode, 200, featureOverride.body);
        const featureOverrideId = featureOverride.json().data.override_id;

        const quotaOverride = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/overrides`,
            {
                kind: 'quota',
                target_id: catalog.quotaId,
                is_unlimited: false,
                limit_value: '20',
                starts_at: startsAt,
                ends_at: endsAt,
                reason: '临时扩容',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(quotaOverride.statusCode, 200, quotaOverride.body);

        const overridden = await call(
            'GET',
            `/api/platform/subscriptions/${subscriptionId}/entitlements`,
        );
        const overriddenData = overridden.json().data;
        assert.equal(overriddenData.features[0].source, 'override');
        assert.equal(overriddenData.features[0].effective_enabled, false);
        assert.equal(overriddenData.quotas[0].effective_limit_value, '20');
        assert.equal(overriddenData.overrides.length, 2);

        const overlapping = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/overrides`,
            {
                kind: 'feature',
                target_id: catalog.featureId,
                is_enabled: true,
                starts_at: startsAt,
                ends_at: endsAt,
                reason: '重叠覆盖',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(overlapping.statusCode, 409, overlapping.body);
        assert.equal(overlapping.json().code, 'OVERRIDE_OVERLAP');

        const reconciled = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/reconcile`,
            {
                quota_id: catalog.quotaId,
                used_value: '7',
                reason: '核对成员数',
                idempotency_key: randomUUID(),
            },
        );
        assert.equal(reconciled.statusCode, 200, reconciled.body);

        const afterReconcile = await call(
            'GET',
            `/api/platform/subscriptions/${subscriptionId}/entitlements`,
        );
        assert.equal(afterReconcile.json().data.quotas[0].used_value, '7');

        const revoked = await call(
            'POST',
            `/api/platform/subscriptions/${subscriptionId}/overrides/feature/${featureOverrideId}/revoke`,
            { idempotency_key: randomUUID(), reason: '恢复导出' },
        );
        assert.equal(revoked.statusCode, 200, revoked.body);

        const afterRevoke = await call(
            'GET',
            `/api/platform/subscriptions/${subscriptionId}/entitlements`,
        );
        assert.equal(afterRevoke.json().data.features[0].effective_enabled, true);
        assert.equal(afterRevoke.json().data.features[0].source, 'plan');

        const client = new Client({
            connectionString:
                process.env.DATABASE_MIGRATOR_URL ||
                'postgres://postgres@127.0.0.1:5432/mtap-sql',
        });
        await client.connect();
        try {
            await client.query('BEGIN');
            await client.query('SET LOCAL ROLE tenant_executor');
            await client.query("SELECT set_config('app.tenant_id', $1, true)", [tenantId]);
            const hash = (value) => createHash('sha256').update(value).digest();

            const consumed = await client.query(
                `SELECT billing.consume_quota($1::bigint, $2::text, $3::text, $4::uuid, $5::bigint, $6::bytea) AS result`,
                [Number(tenantId), catalog.code, 'members', randomUUID(), 5, hash('consume')],
            );
            assert.equal(consumed.rows[0].result.ok, true, JSON.stringify(consumed.rows[0].result));
            assert.equal(consumed.rows[0].result.used_value, '12');

            const released = await client.query(
                `SELECT billing.release_quota($1::bigint, $2::text, $3::text, $4::uuid, $5::bigint, $6::bytea) AS result`,
                [Number(tenantId), catalog.code, 'members', randomUUID(), 2, hash('release')],
            );
            assert.equal(released.rows[0].result.ok, true, JSON.stringify(released.rows[0].result));
            assert.equal(released.rows[0].result.used_value, '10');

            const exceeded = await client.query(
                `SELECT billing.consume_quota($1::bigint, $2::text, $3::text, $4::uuid, $5::bigint, $6::bytea) AS result`,
                [Number(tenantId), catalog.code, 'members', randomUUID(), 100, hash('exceeded')],
            );
            assert.equal(exceeded.rows[0].result.error, 'QUOTA_EXCEEDED');

            await client.query('COMMIT');
        } catch (error) {
            await client.query('ROLLBACK');
            throw error;
        } finally {
            await client.end();
        }
    } finally {
        await app.close();
    }
});
