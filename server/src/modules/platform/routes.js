import { createHash, randomBytes } from 'node:crypto';
import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import {
    changeTenantStatus,
    createTenant,
    getMe,
    getTenant,
    acceptInitialInvitation,
    listOwnerCandidates,
    listTenants,
    suggestTenantCode,
    tenantActivationCheck,
    updateTenant,
} from './repository.js';
import {
    createTenantSchema,
    getTenantSchema,
    listTenantsQuerySchema,
    platformResponseSchema,
    statusActionSchema,
    updateTenantSchema,
} from './schemas.js';

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerPlatformRoutes(app) {
    app.get(
        '/api/platform/tenants',
        {
            schema: {
                querystring: listTenantsQuerySchema,
                response: platformResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listTenants(app.pools.platform, requireTokenHash(request), request.id, {
                    limit: Number(query.limit ?? 20),
                    cursor: query.cursor ?? null,
                    status: query.status ?? null,
                    keyword: query.keyword ?? null,
                    offset: Number(query.offset ?? 0),
                }),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/tenants/suggest-code',
        { schema: { response: platformResponseSchema } },
        async (request) => {
            const result = mapResult(
                await suggestTenantCode(app.pools.platform, requireTokenHash(request), request.id),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/owner-candidates',
        { schema: { response: platformResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listOwnerCandidates(app.pools.platform, requireTokenHash(request), request.id),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/tenants/:id/accept-invitation',
        {
            schema: { params: getTenantSchema.params, response: platformResponseSchema },
        },
        async (request) => {
            const result = mapResult(
                await acceptInitialInvitation(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/tenants/:id/activation-check',
        {
            schema: { params: getTenantSchema.params, response: platformResponseSchema },
        },
        async (request) => {
            const result = mapResult(
                await tenantActivationCheck(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/tenants/:id',
        {
            schema: { params: getTenantSchema.params, response: platformResponseSchema },
        },
        async (request) => {
            const result = mapResult(
                await getTenant(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/tenants',
        {
            schema: {
                body: createTenantSchema.body,
                response: platformResponseSchema,
            },
        },
        async (request) => {
            const inviteTokenHash = createHash('sha256').update(randomBytes(32)).digest();
            const result = mapResult(
                await createTenant(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                    inviteTokenHash,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/tenants/:id',
        {
            schema: {
                params: updateTenantSchema.params,
                body: updateTenantSchema.body,
                response: platformResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateTenant(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    const statusActions = [
        ['activate', 'activate'],
        ['suspend', 'suspend'],
        ['resume', 'resume'],
        ['close', 'close'],
    ];
    for (const [path, action] of statusActions) {
        app.post(
            `/api/platform/tenants/:id/${path}`,
            {
                schema: {
                    params: statusActionSchema.params,
                    body: statusActionSchema.body,
                    response: platformResponseSchema,
                },
            },
            async (request) => {
                const result = mapResult(
                    await changeTenantStatus(
                        app.pools.platform,
                        requireTokenHash(request),
                        request.id,
                        Number(request.params.id),
                        action,
                        request.body ?? {},
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.get(
        '/api/platform/me',
        { schema: { response: platformResponseSchema } },
        async (request) => {
            const result = mapResult(
                await getMe(app.pools.platform, requireTokenHash(request), request.id),
            );
            return ok(result, request.id);
        },
    );
}
