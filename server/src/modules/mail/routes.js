import { AppError, envelopeSchema, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};

const mailSettingsBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: [
        'enabled',
        'smtp_host',
        'smtp_port',
        'smtp_secure',
        'smtp_user',
        'from_name',
        'from_address',
        'tenant_app_url',
        'version',
    ],
    properties: {
        enabled: { type: 'boolean' },
        smtp_host: { type: 'string', minLength: 1, maxLength: 255 },
        smtp_port: { type: 'integer', minimum: 1, maximum: 65535 },
        smtp_secure: { type: 'boolean' },
        smtp_user: { type: 'string', minLength: 1, maxLength: 254 },
        smtp_secret: { type: ['string', 'null'], maxLength: 512 },
        clear_secret: { type: 'boolean' },
        from_name: { type: 'string', minLength: 1, maxLength: 100 },
        from_address: { type: 'string', minLength: 3, maxLength: 254 },
        reply_to: { type: ['string', 'null'], maxLength: 254 },
        tenant_app_url: { type: 'string', minLength: 8, maxLength: 500 },
        version: { type: 'integer', minimum: 1 },
    },
};

const mailTestBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['recipient'],
    properties: {
        recipient: { type: 'string', minLength: 3, maxLength: 254 },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerMailRoutes(app, service) {
    app.get(
        '/api/platform/mail-settings',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = await service.getSettings(requireTokenHash(request), request.id);
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/platform/mail-settings',
        { schema: { body: mailSettingsBodySchema, response: responseSchema } },
        async (request) => {
            const result = await service.updateSettings(
                requireTokenHash(request),
                request.id,
                request.body,
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/mail-settings/test',
        {
            schema: { body: mailTestBodySchema, response: responseSchema },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const result = await service.sendTest(
                requireTokenHash(request),
                request.id,
                request.body.recipient,
            );
            return ok(result, request.id);
        },
    );
}
