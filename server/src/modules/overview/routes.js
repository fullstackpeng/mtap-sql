import { AppError, envelopeSchema, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { overviewRepository } from './repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const tenantParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerOverviewRoutes(app) {
    app.get(
        '/api/platform/overview',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await overviewRepository.getPlatformOverview(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/overview',
        { schema: { params: tenantParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await overviewRepository.getTenantOverview(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.tid),
                ),
            );
            return ok(result, request.id);
        },
    );
}
