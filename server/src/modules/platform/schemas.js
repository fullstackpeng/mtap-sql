import { envelopeSchema } from '../../shared/errors.js';

export const platformResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};
