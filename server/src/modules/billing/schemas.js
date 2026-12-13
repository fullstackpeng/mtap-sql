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

export const subscriptionListQuery = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['open', 'suspended', 'closed'] },
    },
};

const idempotencyKey = {
    type: 'string',
    pattern: '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
};

const reason = { type: ['string', 'null'], maxLength: 300 };

export const subscriptionCreateBody = {
    type: 'object',
    additionalProperties: false,
    required: ['product_id', 'plan_version_id', 'period_type', 'idempotency_key'],
    properties: {
        product_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        plan_version_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        period_type: { type: 'string', enum: ['trial', 'standard'] },
        idempotency_key: idempotencyKey,
        reason,
    },
};

export const subscriptionRenewBody = {
    type: 'object',
    additionalProperties: false,
    required: ['plan_version_id', 'idempotency_key'],
    properties: {
        plan_version_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        idempotency_key: idempotencyKey,
        reason,
    },
};

export const subscriptionChangeBody = {
    type: 'object',
    additionalProperties: false,
    required: ['plan_version_id', 'immediate', 'idempotency_key'],
    properties: {
        plan_version_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        immediate: { type: 'boolean' },
        idempotency_key: idempotencyKey,
        reason,
    },
};

export const subscriptionActionBody = {
    type: 'object',
    additionalProperties: false,
    required: ['idempotency_key'],
    properties: {
        idempotency_key: idempotencyKey,
        reason,
    },
};

export const overrideParams = {
    type: 'object',
    additionalProperties: false,
    required: ['id', 'kind', 'overrideId'],
    properties: {
        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        kind: { type: 'string', enum: ['feature', 'quota'] },
        overrideId: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const entitlementOverrideBody = {
    type: 'object',
    additionalProperties: false,
    required: ['kind', 'target_id', 'starts_at', 'ends_at', 'reason', 'idempotency_key'],
    properties: {
        kind: { type: 'string', enum: ['feature', 'quota'] },
        target_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        is_enabled: { type: ['boolean', 'null'] },
        limit_value: { type: ['string', 'null'], maxLength: 19 },
        is_unlimited: { type: ['boolean', 'null'] },
        starts_at: { type: 'string', minLength: 10, maxLength: 40 },
        ends_at: { type: 'string', minLength: 10, maxLength: 40 },
        reason: { type: 'string', minLength: 1, maxLength: 300 },
        idempotency_key: idempotencyKey,
    },
};

export const revokeOverrideBody = {
    type: 'object',
    additionalProperties: false,
    required: ['idempotency_key'],
    properties: {
        idempotency_key: idempotencyKey,
        reason,
    },
};

export const reconcileBody = {
    type: 'object',
    additionalProperties: false,
    required: ['quota_id', 'used_value', 'reason', 'idempotency_key'],
    properties: {
        quota_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        used_value: { type: 'string', pattern: '^[0-9]{1,19}$' },
        reason: { type: 'string', minLength: 1, maxLength: 300 },
        idempotency_key: idempotencyKey,
    },
};
