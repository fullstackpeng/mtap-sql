import { AppError, envelopeSchema, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { outboxRepository } from './repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const listQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['pending', 'processing', 'succeeded', 'dead'] },
        event_type: { type: 'string', minLength: 1, maxLength: 100 },
    },
};

const eventParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', format: 'uuid' },
    },
};

const replayBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['reason'],
    properties: {
        reason: { type: 'string', minLength: 3, maxLength: 300 },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerOutboxRoutes(app) {
    app.get(
        '/api/platform/outbox',
        { schema: { querystring: listQuerySchema, response: responseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await outboxRepository.listEvents(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        status: query.status ?? null,
                        event_type: query.event_type ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/outbox/stats',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await outboxRepository.stats(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/outbox/:id',
        { schema: { params: eventParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await outboxRepository.getEvent(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.params.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/outbox/:id/replay',
        {
            schema: {
                params: eventParamsSchema,
                body: replayBodySchema,
                response: responseSchema,
            },
            config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
        },
        async (request) => {
            const result = mapResult(
                await outboxRepository.replayEvent(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.params.id,
                    request.body.reason,
                ),
            );
            return ok(result, request.id);
        },
    );
}
