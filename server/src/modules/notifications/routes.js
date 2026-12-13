import { AppError, envelopeSchema, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { notificationRepository } from './repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const listQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        unread_only: { type: 'boolean' },
        include_archived: { type: 'boolean' },
    },
};

const notificationParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

const tenantNotificationParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'id'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

const tenantParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

const readAllBodySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        until_id: { type: ['string', 'null'], pattern: '^[1-9][0-9]*$' },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerNotificationRoutes(app) {
    app.get(
        '/api/platform/notifications',
        { schema: { querystring: listQuerySchema, response: responseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await notificationRepository.listPlatform(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        unread_only: query.unread_only === true,
                        include_archived: query.include_archived === true,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/notifications/unread-count',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.unreadPlatform(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/notifications/read-all',
        { schema: { body: readAllBodySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.readAllPlatform(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.body.until_id ? Number(request.body.until_id) : null,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/notifications/:id/read',
        { schema: { params: notificationParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.readPlatform(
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
        '/api/platform/notifications/:id/archive',
        { schema: { params: notificationParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.archivePlatform(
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
        '/api/tenant/tenants/:tid/notifications',
        {
            schema: {
                params: tenantParamsSchema,
                querystring: listQuerySchema,
                response: responseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await notificationRepository.listTenant(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        unread_only: query.unread_only === true,
                        include_archived: query.include_archived === true,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/notifications/unread-count',
        { schema: { params: tenantParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.unreadTenant(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/notifications/read-all',
        {
            schema: {
                params: tenantParamsSchema,
                body: readAllBodySchema,
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await notificationRepository.readAllTenant(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    request.body.until_id ? Number(request.body.until_id) : null,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/notifications/:id/read',
        { schema: { params: tenantNotificationParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.readTenant(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/notifications/:id/archive',
        { schema: { params: tenantNotificationParamsSchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await notificationRepository.archiveTenant(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );
}
