import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { envelopeSchema } from '../../shared/errors.js';
import { listAuditEvents, listSecurityEvents } from './repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const querySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        from: { type: 'string', format: 'date-time' },
        to: { type: 'string', format: 'date-time' },
        event_type: { type: 'string', minLength: 1, maxLength: 100 },
        outcome: { type: 'string', enum: ['success', 'failure', 'denied'] },
        limit: { type: 'integer', minimum: 1, maximum: 200 },
        cursor_created: { type: 'string', format: 'date-time' },
        cursor_source: { type: 'string', minLength: 1, maxLength: 100 },
        cursor_id: { type: 'string', minLength: 1, maxLength: 100 },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) throw new AppError(401, 'INVALID_TOKEN');
    return tokenDigest(token);
}

export async function registerAuditRoutes(app) {
    app.get(
        '/api/platform/audit/events',
        { schema: { querystring: querySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listAuditEvents(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/audit/security',
        { schema: { querystring: querySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listSecurityEvents(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );
}
