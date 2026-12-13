import { createHash } from 'node:crypto';
import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import {
    cancelSubscriptionPeriod,
    changeSubscriptionPlan,
    changeSubscriptionStatus,
    createEntitlementOverride,
    createSubscription,
    getSubscription,
    getSubscriptionEntitlements,
    listTenantSubscriptions,
    reconcileQuotaUsage,
    renewSubscription,
    revokeEntitlementOverride,
} from './repository.js';
import {
    entitlementOverrideBody,
    idParams,
    overrideParams,
    reconcileBody,
    responseSchema,
    revokeOverrideBody,
    subscriptionActionBody,
    subscriptionChangeBody,
    subscriptionCreateBody,
    subscriptionListQuery,
    subscriptionRenewBody,
} from './schemas.js';

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

function requestHash(operation, payload) {
    return createHash('sha256')
        .update(JSON.stringify({ operation, ...payload }))
        .digest();
}

function idOf(request) {
    return Number(request.params.id);
}

export async function registerBillingRoutes(app) {
    app.get(
        '/api/platform/tenants/:id/subscriptions',
        {
            schema: {
                params: idParams,
                querystring: subscriptionListQuery,
                response: responseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listTenantSubscriptions(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        status: query.status ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/tenants/:id/subscriptions',
        {
            schema: {
                params: idParams,
                body: subscriptionCreateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const tenantId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await createSubscription(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    tenantId,
                    body,
                    requestHash('create_subscription', {
                        tenant_id: String(tenantId),
                        product_id: body.product_id,
                        plan_version_id: body.plan_version_id,
                        period_type: body.period_type,
                        reason: body.reason ?? null,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/subscriptions/:id',
        { schema: { params: idParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await getSubscription(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscriptions/:id/renew',
        {
            schema: {
                params: idParams,
                body: subscriptionRenewBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const subscriptionId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await renewSubscription(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    subscriptionId,
                    body,
                    requestHash('renew_subscription', {
                        subscription_id: String(subscriptionId),
                        plan_version_id: body.plan_version_id,
                        reason: body.reason ?? null,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscriptions/:id/change-plan',
        {
            schema: {
                params: idParams,
                body: subscriptionChangeBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const subscriptionId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await changeSubscriptionPlan(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    subscriptionId,
                    body,
                    requestHash('change_subscription_plan', {
                        subscription_id: String(subscriptionId),
                        plan_version_id: body.plan_version_id,
                        immediate: body.immediate,
                        reason: body.reason ?? null,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    for (const action of ['suspend', 'resume', 'close']) {
        app.post(
            `/api/platform/subscriptions/:id/${action}`,
            {
                schema: {
                    params: idParams,
                    body: subscriptionActionBody,
                    response: responseSchema,
                },
            },
            async (request) => {
                const subscriptionId = idOf(request);
                const body = request.body;
                const result = mapResult(
                    await changeSubscriptionStatus(
                        app.pools.platform,
                        requireTokenHash(request),
                        request.id,
                        subscriptionId,
                        action,
                        body,
                        requestHash('subscription.' + action, {
                            subscription_id: String(subscriptionId),
                            action,
                            reason: body.reason ?? null,
                        }),
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.get(
        '/api/platform/subscriptions/:id/entitlements',
        { schema: { params: idParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await getSubscriptionEntitlements(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscriptions/:id/overrides',
        {
            schema: {
                params: idParams,
                body: entitlementOverrideBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const subscriptionId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await createEntitlementOverride(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    subscriptionId,
                    body,
                    requestHash('create_entitlement_override', {
                        subscription_id: String(subscriptionId),
                        kind: body.kind,
                        target_id: body.target_id,
                        is_enabled: body.is_enabled ?? null,
                        limit_value: body.limit_value ?? null,
                        is_unlimited: body.is_unlimited ?? null,
                        starts_at: body.starts_at,
                        ends_at: body.ends_at,
                        reason: body.reason,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscriptions/:id/overrides/:kind/:overrideId/revoke',
        {
            schema: {
                params: overrideParams,
                body: revokeOverrideBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const subscriptionId = Number(request.params.id);
            const overrideId = Number(request.params.overrideId);
            const kind = request.params.kind;
            const body = request.body;
            const result = mapResult(
                await revokeEntitlementOverride(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    subscriptionId,
                    kind,
                    overrideId,
                    body,
                    requestHash('revoke_entitlement_override', {
                        subscription_id: String(subscriptionId),
                        kind,
                        override_id: String(overrideId),
                        reason: body.reason ?? null,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscriptions/:id/reconcile',
        {
            schema: {
                params: idParams,
                body: reconcileBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const subscriptionId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await reconcileQuotaUsage(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    subscriptionId,
                    body,
                    requestHash('reconcile_quota_usage', {
                        subscription_id: String(subscriptionId),
                        quota_id: body.quota_id,
                        used_value: body.used_value,
                        reason: body.reason,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/subscription-periods/:id/cancel',
        {
            schema: {
                params: idParams,
                body: subscriptionActionBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const periodId = idOf(request);
            const body = request.body;
            const result = mapResult(
                await cancelSubscriptionPeriod(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    periodId,
                    body,
                    requestHash('cancel_subscription_period', {
                        period_id: String(periodId),
                        reason: body.reason ?? null,
                    }),
                ),
            );
            return ok(result, request.id);
        },
    );
}
