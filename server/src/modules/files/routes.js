import { AppError, envelopeSchema, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { contentDisposition } from './service.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    413: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
    502: envelopeSchema,
    503: envelopeSchema,
};

const storageBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'provider', 'is_default', 'is_enabled'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        provider: { type: 'string', enum: ['local', 's3'] },
        is_default: { type: 'boolean' },
        is_enabled: { type: 'boolean' },
        root_path: { type: 'string', maxLength: 500 },
        endpoint: { type: 'string', maxLength: 500 },
        region: { type: 'string', maxLength: 100 },
        bucket: { type: 'string', maxLength: 255 },
        prefix: { type: 'string', maxLength: 255 },
        path_style: { type: 'boolean' },
        access_key_id: { type: 'string', maxLength: 255 },
        secret_access_key: { type: ['string', 'null'], maxLength: 1024 },
        clear_secret: { type: 'boolean' },
    },
};
const storageUpdateSchema = {
    ...storageBodySchema,
    required: [...storageBodySchema.required, 'version'],
    properties: { ...storageBodySchema.properties, version: { type: 'integer', minimum: 1 } },
};
const attachmentBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['file_ids'],
    properties: {
        file_ids: {
            type: 'array',
            maxItems: 10,
            items: { type: 'string', pattern: '^[1-9][0-9]*$' },
        },
    },
};
const idParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: { id: { type: 'string', pattern: '^[1-9][0-9]*$' } },
};
const tenantFileParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'source', 'id'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        source: { type: 'string', enum: ['platform', 'tenant'] },
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};
const tenantIdParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid'],
    properties: { tid: { type: 'string', pattern: '^[1-9][0-9]*$' } },
};
const tenantAnnouncementParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'id'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) throw new AppError(401, 'INVALID_TOKEN');
    return tokenDigest(token);
}

function sendDownload(reply, opened) {
    const { meta, stream, contentLength } = opened;
    reply
        .header('Content-Type', meta.content_type)
        .header('Content-Length', contentLength ?? meta.size_bytes)
        .header('Content-Disposition', contentDisposition(meta.original_name))
        .header('Cache-Control', 'private, no-store')
        .header('X-Content-Type-Options', 'nosniff');
    return reply.send(stream);
}

export async function registerFileRoutes(app, service) {
    app.get(
        '/api/platform/file-storages',
        { schema: { response: responseSchema } },
        async (request) => ok(await service.listStorages(requireTokenHash(request), request.id), request.id),
    );

    app.post(
        '/api/platform/file-storages',
        { schema: { body: storageBodySchema, response: responseSchema } },
        async (request) =>
            ok(
                await service.createStorage(requireTokenHash(request), request.id, request.body),
                request.id,
            ),
    );

    app.patch(
        '/api/platform/file-storages/:id',
        {
            schema: {
                params: idParamsSchema,
                body: storageUpdateSchema,
                response: responseSchema,
            },
        },
        async (request) =>
            ok(
                await service.updateStorage(
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    request.body,
                ),
                request.id,
            ),
    );

    app.post(
        '/api/platform/file-storages/:id/test',
        { schema: { params: idParamsSchema, response: responseSchema } },
        async (request) =>
            ok(
                await service.testStorage(
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
                request.id,
            ),
    );

    app.post(
        '/api/platform/files',
        { schema: { response: responseSchema } },
        async (request) => {
            const uploaded = await request.file();
            if (!uploaded) throw new AppError(422, 'INVALID_ARGUMENT');
            const buffer = await uploaded.toBuffer();
            const result = await service.uploadPlatform(requireTokenHash(request), request.id, {
                name: uploaded.filename,
                mimeType: uploaded.mimetype,
                buffer,
            });
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/files/:id/download',
        { schema: { params: idParamsSchema } },
        async (request, reply) => {
            const opened = await service.openPlatformDownload(
                requireTokenHash(request),
                request.id,
                Number(request.params.id),
            );
            return sendDownload(reply, opened);
        },
    );

    app.put(
        '/api/platform/announcements/:id/attachments',
        { schema: { params: idParamsSchema, body: attachmentBodySchema, response: responseSchema } },
        async (request) =>
            ok(
                await service.setPlatformAttachments(
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    request.body.file_ids,
                ),
                request.id,
            ),
    );

    app.post(
        '/api/tenant/tenants/:tid/files',
        { schema: { params: tenantIdParamsSchema, response: responseSchema } },
        async (request) => {
            const uploaded = await request.file();
            if (!uploaded) throw new AppError(422, 'INVALID_ARGUMENT');
            const buffer = await uploaded.toBuffer();
            const result = await service.uploadTenant(
                requireTokenHash(request),
                request.params.tid,
                request.id,
                { name: uploaded.filename, mimeType: uploaded.mimetype, buffer },
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/files/:source/:id/download',
        { schema: { params: tenantFileParamsSchema } },
        async (request, reply) => {
            const opened = await service.openTenantDownload(
                requireTokenHash(request),
                request.params.tid,
                request.id,
                request.params.source,
                Number(request.params.id),
            );
            return sendDownload(reply, opened);
        },
    );

    app.put(
        '/api/tenant/tenants/:tid/announcement-admin/:id/attachments',
        {
            schema: {
                params: tenantAnnouncementParamsSchema,
                body: attachmentBodySchema,
                response: responseSchema,
            },
        },
        async (request) =>
            ok(
                await service.setTenantAttachments(
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.id),
                    request.body.file_ids,
                ),
                request.id,
            ),
    );
}
