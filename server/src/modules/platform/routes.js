import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { getMe, listTenants } from './repository.js';
import { listTenantsQuerySchema, platformResponseSchema } from './schemas.js';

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
            const token = extractBearer(request);
            if (token === null) {
                throw new AppError(401, 'INVALID_TOKEN');
            }
            const query = request.query ?? {};
            const result = mapResult(
                await listTenants(app.pools.platform, tokenDigest(token), request.id, {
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
        '/api/platform/me',
        { schema: { response: platformResponseSchema } },
        async (request) => {
            const token = extractBearer(request);
            if (token === null) {
                throw new AppError(401, 'INVALID_TOKEN');
            }
            const result = mapResult(
                await getMe(app.pools.platform, tokenDigest(token), request.id),
            );
            return ok(result, request.id);
        },
    );
}
