import { envelopeSchema } from '../../shared/errors.js';

export const responseSchema = {
    200: envelopeSchema,
    400: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

export const idParams = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const productIdParams = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

const paginationQuery = {
    limit: { type: 'integer', minimum: 1, maximum: 100 },
    offset: { type: 'integer', minimum: 0 },
};

export const productListQuery = {
    type: 'object',
    additionalProperties: false,
    properties: {
        ...paginationQuery,
        status: { type: 'string', enum: ['draft', 'active', 'retired'] },
        keyword: { type: 'string', maxLength: 100 },
    },
};

export const planListQuery = {
    type: 'object',
    additionalProperties: false,
    properties: {
        ...paginationQuery,
        product_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        status: { type: 'string', enum: ['draft', 'active', 'retired'] },
        keyword: { type: 'string', maxLength: 100 },
    },
};

export const pageQuery = {
    type: 'object',
    additionalProperties: false,
    properties: { ...paginationQuery },
};

export const productCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
    },
};

export const productUpdateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        version: { type: 'integer', minimum: 1 },
    },
};

export const featureCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
    },
};

export const featureUpdateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        version: { type: 'integer', minimum: 1 },
    },
};

export const quotaCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name', 'unit', 'meter_type'],
    properties: {
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        unit: { type: 'string', enum: ['count', 'bytes', 'requests'] },
        meter_type: { type: 'string', enum: ['gauge', 'monthly_counter'] },
        description: { type: ['string', 'null'], maxLength: 1000 },
    },
};

export const quotaUpdateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        version: { type: 'integer', minimum: 1 },
    },
};

export const planCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['product_id', 'code', 'name'],
    properties: {
        product_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
    },
};

export const planUpdateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        version: { type: 'integer', minimum: 1 },
    },
};

export const planVersionCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['currency', 'price_amount', 'duration_days'],
    properties: {
        currency: { type: 'string', pattern: '^[A-Z]{3}$' },
        price_amount: { type: 'string', pattern: '^[0-9]{1,14}(\\.[0-9]{1,4})?$' },
        duration_days: { type: 'integer', minimum: 1, maximum: 3660 },
        trial_days: { type: 'integer', minimum: 0, maximum: 90 },
    },
};

export const entitlementBody = {
    type: 'object',
    additionalProperties: false,
    required: ['features', 'quotas', 'version'],
    properties: {
        features: {
            type: 'array',
            maxItems: 200,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['feature_id'],
                properties: {
                    feature_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    is_enabled: { type: 'boolean' },
                },
            },
        },
        quotas: {
            type: 'array',
            maxItems: 200,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['quota_id', 'is_unlimited'],
                properties: {
                    quota_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    limit_value: { type: ['string', 'null'], pattern: '^[0-9]{1,18}$' },
                    is_unlimited: { type: 'boolean' },
                },
            },
        },
        version: { type: 'integer', minimum: 1 },
    },
};

export const actionBody = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: {
        version: { type: 'integer', minimum: 1 },
    },
};

export const reasonActionBody = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: {
        version: { type: 'integer', minimum: 1 },
        reason: { type: ['string', 'null'], maxLength: 300 },
    },
};
