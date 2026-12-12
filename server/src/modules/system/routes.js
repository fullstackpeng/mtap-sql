import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { envelopeSchema } from '../../shared/errors.js';
import {
    createDictionaryItem,
    deleteDictionaryItem,
    dictionaryItems,
    listDictionaries,
    updateDictionaryItem,
} from './repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const idParams = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: { id: { type: 'string', pattern: '^[1-9][0-9]*$' } },
};

const itemBody = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'label'],
    properties: {
        code: { type: 'string', minLength: 1, maxLength: 64 },
        label: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 300 },
        sort_order: { type: 'integer', minimum: 0 },
    },
};

const updateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['label', 'version'],
    properties: {
        label: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 300 },
        sort_order: { type: 'integer', minimum: 0 },
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) throw new AppError(401, 'INVALID_TOKEN');
    return tokenDigest(token);
}

export async function registerSystemRoutes(app) {
    app.get(
        '/api/platform/dictionaries',
        {
            schema: {
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    properties: {
                        include_disabled: { type: 'string', enum: ['true', 'false'] },
                        limit: { type: 'integer', minimum: 1, maximum: 100 },
                        offset: { type: 'integer', minimum: 0 },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const includeDisabled = String(request.query?.include_disabled ?? '') === 'true';
            const result = mapResult(
                await listDictionaries(app.pools.platform, requireTokenHash(request), request.id, includeDisabled, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/dictionaries/:code/items',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await dictionaryItems(app.pools.platform, requireTokenHash(request), request.id, request.params.code),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/dictionaries/:code/items',
        { schema: { body: itemBody, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await createDictionaryItem(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.params.code,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/platform/dictionary-items/:id',
        { schema: { params: idParams, body: updateBody, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await updateDictionaryItem(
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

    app.delete(
        '/api/platform/dictionary-items/:id',
        {
            schema: {
                params: idParams,
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['version'],
                    properties: { version: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await deleteDictionaryItem(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );
}
