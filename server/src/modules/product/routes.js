import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import {
    activatePlan,
    activateProduct,
    createFeature,
    createPlan,
    createPlanVersion,
    createProduct,
    createQuota,
    getPlanVersion,
    getProduct,
    listPlanVersions,
    listPlans,
    listProducts,
    publishPlanVersion,
    replacePlanEntitlements,
    retireFeature,
    retirePlan,
    retirePlanVersion,
    retireProduct,
    retireQuota,
    updateFeature,
    updatePlan,
    updateProduct,
    updateQuota,
} from './repository.js';
import {
    actionBody,
    entitlementBody,
    featureCreateBody,
    featureUpdateBody,
    idParams,
    pageQuery,
    planCreateBody,
    planListQuery,
    planUpdateBody,
    planVersionCreateBody,
    productCreateBody,
    productListQuery,
    productUpdateBody,
    quotaCreateBody,
    quotaUpdateBody,
    reasonActionBody,
    responseSchema,
} from './schemas.js';

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

function idOf(request) {
    return Number(request.params.id);
}

export async function registerProductRoutes(app) {
    app.get(
        '/api/platform/products',
        { schema: { querystring: productListQuery, response: responseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listProducts(app.pools.platform, requireTokenHash(request), request.id, {
                    limit: Number(query.limit ?? 20),
                    offset: Number(query.offset ?? 0),
                    status: query.status ?? null,
                    keyword: query.keyword ?? null,
                }),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/products/:id',
        { schema: { params: idParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await getProduct(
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
        '/api/platform/products',
        { schema: { body: productCreateBody, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await createProduct(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/products/:id',
        {
            schema: {
                params: idParams,
                body: productUpdateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateProduct(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    for (const [path, action] of [
        ['activate', 'activate'],
        ['retire', 'retire'],
    ]) {
        app.post(
            `/api/platform/products/:id/${path}`,
            {
                schema: {
                    params: idParams,
                    body: actionBody,
                    response: responseSchema,
                },
            },
            async (request) => {
                const handler = action === 'activate' ? activateProduct : retireProduct;
                const result = mapResult(
                    await handler(
                        app.pools.platform,
                        requireTokenHash(request),
                        request.id,
                        idOf(request),
                        request.body.version,
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.post(
        '/api/platform/products/:id/features',
        {
            schema: {
                params: idParams,
                body: featureCreateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createFeature(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/features/:id',
        {
            schema: {
                params: idParams,
                body: featureUpdateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateFeature(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/features/:id/retire',
        {
            schema: {
                params: idParams,
                body: actionBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await retireFeature(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/products/:id/quotas',
        {
            schema: {
                params: idParams,
                body: quotaCreateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createQuota(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/quotas/:id',
        {
            schema: {
                params: idParams,
                body: quotaUpdateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateQuota(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/quotas/:id/retire',
        {
            schema: {
                params: idParams,
                body: actionBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await retireQuota(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/plans',
        { schema: { querystring: planListQuery, response: responseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listPlans(app.pools.platform, requireTokenHash(request), request.id, {
                    productId: query.product_id ? Number(query.product_id) : null,
                    limit: Number(query.limit ?? 20),
                    offset: Number(query.offset ?? 0),
                    status: query.status ?? null,
                    keyword: query.keyword ?? null,
                }),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/plans',
        { schema: { body: planCreateBody, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await createPlan(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/plans/:id',
        {
            schema: {
                params: idParams,
                body: planUpdateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updatePlan(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    for (const [path, action] of [
        ['activate', 'activate'],
        ['retire', 'retire'],
    ]) {
        app.post(
            `/api/platform/plans/:id/${path}`,
            {
                schema: {
                    params: idParams,
                    body: actionBody,
                    response: responseSchema,
                },
            },
            async (request) => {
                const handler = action === 'activate' ? activatePlan : retirePlan;
                const result = mapResult(
                    await handler(
                        app.pools.platform,
                        requireTokenHash(request),
                        request.id,
                        idOf(request),
                        request.body.version,
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.get(
        '/api/platform/plans/:id/versions',
        {
            schema: {
                params: idParams,
                querystring: pageQuery,
                response: responseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listPlanVersions(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/plans/:id/versions',
        {
            schema: {
                params: idParams,
                body: planVersionCreateBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createPlanVersion(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/plan-versions/:id',
        { schema: { params: idParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await getPlanVersion(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/platform/plan-versions/:id/entitlements',
        {
            schema: {
                params: idParams,
                body: entitlementBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await replacePlanEntitlements(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/plan-versions/:id/publish',
        {
            schema: {
                params: idParams,
                body: reasonActionBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await publishPlanVersion(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/plan-versions/:id/retire',
        {
            schema: {
                params: idParams,
                body: reasonActionBody,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await retirePlanVersion(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    idOf(request),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );
}
