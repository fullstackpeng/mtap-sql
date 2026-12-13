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

const tenantIdParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

const tenantWriteBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name', 'owner_user_id', 'timezone', 'locale'],
    properties: {
        code: { type: 'string', pattern: '^[a-z0-9][a-z0-9-]{2,63}$' },
        name: { type: 'string', minLength: 1, maxLength: 150 },
        owner_user_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        description: { type: ['string', 'null'], maxLength: 500 },
        timezone: { type: 'string', minLength: 1, maxLength: 64 },
        locale: { type: 'string', minLength: 2, maxLength: 20 },
        version: { type: 'integer', minimum: 1 },
    },
};

const statusActionBodySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        version: { type: 'integer', minimum: 1 },
        reason: { type: 'string', minLength: 2, maxLength: 300 },
    },
};

export const createTenantSchema = {
    body: {
        ...tenantWriteBodySchema,
        required: [...tenantWriteBodySchema.required, 'core_plan_version_id'],
        properties: {
            ...tenantWriteBodySchema.properties,
            core_plan_version_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        },
    },
    params: undefined,
};

export const updateTenantSchema = {
    params: tenantIdParamsSchema,
    body: {
        ...tenantWriteBodySchema,
        required: ['code', 'name', 'timezone', 'locale', 'version'],
    },
};

export const getTenantSchema = { params: tenantIdParamsSchema };
export const statusActionSchema = {
    params: tenantIdParamsSchema,
    body: statusActionBodySchema,
};

export const platformResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};
