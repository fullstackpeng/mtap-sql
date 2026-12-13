import { AppError, envelopeSchema, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { announcementRepository } from './repository.js';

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
        status: { type: 'string', enum: ['draft', 'published', 'withdrawn'] },
    },
};
const platformBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['title', 'body', 'audience'],
    properties: {
        title: { type: 'string', minLength: 1, maxLength: 200 },
        body: { type: 'string', minLength: 1, maxLength: 65536 },
        audience: { type: 'string', enum: ['platform', 'all_tenants', 'selected_tenants'] },
        publish_at: { type: ['string', 'null'], format: 'date-time' },
        expires_at: { type: ['string', 'null'], format: 'date-time' },
        tenant_ids: { type: 'array', maxItems: 500, items: { type: 'string', pattern: '^[1-9][0-9]*$' } },
    },
};
const platformUpdateSchema = { ...platformBodySchema, required: ['title', 'body', 'audience', 'version'], properties: { ...platformBodySchema.properties, version: { type: 'integer', minimum: 1 } } };
const tenantBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['title', 'body'],
    properties: {
        title: { type: 'string', minLength: 1, maxLength: 200 },
        body: { type: 'string', minLength: 1, maxLength: 65536 },
        publish_at: { type: ['string', 'null'], format: 'date-time' },
        expires_at: { type: ['string', 'null'], format: 'date-time' },
    },
};
const tenantUpdateSchema = { ...tenantBodySchema, required: ['title', 'body', 'version'], properties: { ...tenantBodySchema.properties, version: { type: 'integer', minimum: 1 } } };
const idParamsSchema = { type: 'object', additionalProperties: false, required: ['id'], properties: { id: { type: 'string', pattern: '^[1-9][0-9]*$' } } };
const tenantIdParamsSchema = { type: 'object', additionalProperties: false, required: ['tid'], properties: { tid: { type: 'string', pattern: '^[1-9][0-9]*$' } } };
const tenantAnnouncementParamsSchema = { type: 'object', additionalProperties: false, required: ['tid', 'id'], properties: { tid: { type: 'string', pattern: '^[1-9][0-9]*$' }, id: { type: 'string', pattern: '^[1-9][0-9]*$' } } };
const versionBodySchema = { type: 'object', additionalProperties: false, required: ['version'], properties: { version: { type: 'integer', minimum: 1 } } };
const readParamsSchema = { type: 'object', additionalProperties: false, required: ['tid', 'source', 'id'], properties: { tid: { type: 'string', pattern: '^[1-9][0-9]*$' }, source: { type: 'string', enum: ['platform', 'tenant'] }, id: { type: 'string', pattern: '^[1-9][0-9]*$' } } };

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) throw new AppError(401, 'INVALID_TOKEN');
    return tokenDigest(token);
}

export async function registerAnnouncementRoutes(app) {
    app.get('/api/platform/announcements', { schema: { querystring: listQuerySchema, response: responseSchema } }, async (request) => {
        const q = request.query ?? {};
        return ok(mapResult(await announcementRepository.listPlatform(app.pools.platform, requireTokenHash(request), request.id, { limit: Number(q.limit ?? 20), offset: Number(q.offset ?? 0), status: q.status ?? null })), request.id);
    });
    app.post('/api/platform/announcements', { schema: { body: platformBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.createPlatform(app.pools.platform, requireTokenHash(request), request.id, request.body)), request.id));
    app.patch('/api/platform/announcements/:id', { schema: { params: idParamsSchema, body: platformUpdateSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.updatePlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id), request.body)), request.id));
    app.post('/api/platform/announcements/:id/publish', { schema: { params: idParamsSchema, body: versionBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.publishPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id), request.body.version)), request.id));
    app.post('/api/platform/announcements/:id/withdraw', { schema: { params: idParamsSchema, body: versionBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.withdrawPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id), request.body.version)), request.id));
    app.post('/api/platform/announcements/:id/send-email', { schema: { params: idParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.sendEmailPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id))), request.id));
    app.get('/api/platform/announcements/:id/read-details', { schema: { params: idParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.exportPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id))), request.id));
    app.post('/api/platform/announcements/cleanup', { schema: { response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.cleanupPlatform(app.pools.platform, requireTokenHash(request), request.id)), request.id));
    app.get('/api/platform/announcements/:id/stats', { schema: { params: idParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.statsPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id))), request.id));
    app.get('/api/platform/announcement-feed', { schema: { response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.feedPlatform(app.pools.platform, requireTokenHash(request), request.id)), request.id));
    app.post('/api/platform/announcement-feed/:id/read', { schema: { params: idParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.readPlatform(app.pools.platform, requireTokenHash(request), request.id, Number(request.params.id))), request.id));

    app.get('/api/tenant/tenants/:tid/announcements', { schema: { params: tenantIdParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.listTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id)), request.id));
    app.post('/api/tenant/tenants/:tid/announcements/:source/:id/read', { schema: { params: readParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.readTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, request.params.source, Number(request.params.id))), request.id));
    app.post('/api/tenant/tenants/:tid/announcement-admin/:id/send-email', { schema: { params: tenantAnnouncementParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.sendEmailTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, Number(request.params.id))), request.id));
    app.get('/api/tenant/tenants/:tid/announcement-admin/:id/read-details', { schema: { params: tenantAnnouncementParamsSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.exportTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, Number(request.params.id))), request.id));
    app.get('/api/tenant/tenants/:tid/announcement-admin', { schema: { params: tenantIdParamsSchema, querystring: listQuerySchema, response: responseSchema } }, async (request) => {
        const q = request.query ?? {};
        return ok(mapResult(await announcementRepository.listTenantManaged(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, { limit: Number(q.limit ?? 20), offset: Number(q.offset ?? 0), status: q.status ?? null })), request.id);
    });
    app.post('/api/tenant/tenants/:tid/announcement-admin', { schema: { params: tenantIdParamsSchema, body: tenantBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.createTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, request.body)), request.id));
    app.patch('/api/tenant/tenants/:tid/announcement-admin/:id', { schema: { params: tenantAnnouncementParamsSchema, body: tenantUpdateSchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.updateTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, Number(request.params.id), request.body)), request.id));
    app.post('/api/tenant/tenants/:tid/announcement-admin/:id/publish', { schema: { params: tenantAnnouncementParamsSchema, body: versionBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.publishTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, Number(request.params.id), request.body.version)), request.id));
    app.post('/api/tenant/tenants/:tid/announcement-admin/:id/withdraw', { schema: { params: tenantAnnouncementParamsSchema, body: versionBodySchema, response: responseSchema } }, async (request) =>
        ok(mapResult(await announcementRepository.withdrawTenant(app.pools.tenant, requireTokenHash(request), request.params.tid, request.id, Number(request.params.id), request.body.version)), request.id));
}
