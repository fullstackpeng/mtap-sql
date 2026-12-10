import { envelopeSchema } from '../../shared/errors.js';

export const tenantResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};

export const membershipParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};
