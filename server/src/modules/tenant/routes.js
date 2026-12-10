import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { getMyMembership, listMyTenants } from './repository.js';
import { membershipParamsSchema, tenantResponseSchema } from './schemas.js';

function requireBearer(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerTenantRoutes(app) {
    app.get(
        '/api/tenant/tenants',
        { schema: { response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listMyTenants(app.pools.tenant, requireBearer(request), request.id),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/membership',
        {
            schema: {
                params: membershipParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await getMyMembership(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );
}
