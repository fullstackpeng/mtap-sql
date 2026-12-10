import { envelopeSchema } from '../../shared/errors.js';

export const loginBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['username', 'password', 'audience'],
    properties: {
        username: { type: 'string', minLength: 1, maxLength: 100 },
        password: { type: 'string', minLength: 1, maxLength: 200 },
        audience: { type: 'string', enum: ['platform', 'tenant'] },
    },
};

export const authResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    422: envelopeSchema,
    503: envelopeSchema,
};
