import { envelopeSchema } from '../../shared/errors.js';

export const listTenantsQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        cursor: { type: 'string', pattern: '^[1-9][0-9]*$' },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['pending', 'active', 'suspended', 'closed'] },
        keyword: { type: 'string', minLength: 1, maxLength: 100 },
    },
};

export const platformResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};
