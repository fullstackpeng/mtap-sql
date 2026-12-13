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

export const roleParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'rid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        rid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const memberParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'mid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        mid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const departmentParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'did'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        did: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const positionParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'pid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        pid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const positionCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        sort_order: { type: 'integer', minimum: 0 },
    },
};

export const positionUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'sort_order', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        sort_order: { type: 'integer', minimum: 0 },
        is_enabled: { type: ['boolean', 'null'] },
        version: { type: 'integer', minimum: 1 },
    },
};

export const memberPositionsBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['positions', 'version'],
    properties: {
        positions: {
            type: 'array',
            maxItems: 50,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['position_id'],
                properties: {
                    position_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    is_primary: { type: 'boolean' },
                },
            },
        },
        version: { type: 'integer', minimum: 1 },
    },
};

export const departmentCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['parent_id', 'code', 'name'],
    properties: {
        parent_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        code: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        sort_order: { type: 'integer', minimum: 0 },
    },
};

export const departmentUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'sort_order', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        sort_order: { type: 'integer', minimum: 0 },
        is_enabled: { type: ['boolean', 'null'] },
        version: { type: 'integer', minimum: 1 },
    },
};

export const departmentMoveBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['parent_id', 'version'],
    properties: {
        parent_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        version: { type: 'integer', minimum: 1 },
    },
};

export const pageQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['pending', 'active', 'suspended', 'removed'] },
    },
};

export const roleCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', minLength: 2, maxLength: 64, pattern: '^[a-z][a-z0-9_]*$' },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
    },
};

export const roleUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        description: { type: ['string', 'null'], maxLength: 1000 },
        is_enabled: { type: ['boolean', 'null'] },
        version: { type: 'integer', minimum: 1 },
    },
};

export const versionBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: { version: { type: 'integer', minimum: 1 } },
};

export const rolePermissionsBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['permissions', 'version'],
    properties: {
        permissions: {
            type: 'array',
            maxItems: 200,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['permission_id'],
                properties: {
                    permission_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    data_scope: {
                        type: 'string',
                        enum: ['none', 'self', 'department', 'department_tree', 'custom_departments', 'all'],
                    },
                    department_ids: {
                        type: 'array',
                        maxItems: 200,
                        items: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    },
                },
            },
        },
        version: { type: 'integer', minimum: 1 },
    },
};

export const memberStatusBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: {
        version: { type: 'integer', minimum: 1 },
        reason: { type: ['string', 'null'], maxLength: 300 },
    },
};

export const auditQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        from: { type: 'string', format: 'date-time' },
        to: { type: 'string', format: 'date-time' },
        event_type: { type: 'string', minLength: 1, maxLength: 100 },
        outcome: { type: 'string', enum: ['success', 'failure', 'denied'] },
        limit: { type: 'integer', minimum: 1, maximum: 200 },
        cursor_created: { type: 'string', format: 'date-time' },
        cursor_source: { type: 'string', maxLength: 64 },
        cursor_id: { type: 'string', maxLength: 64 },
    },
};

export const ownershipTransferBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['to_member_id'],
    properties: {
        to_member_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const invitationCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['target_username'],
    properties: {
        target_username: { type: 'string', minLength: 1, maxLength: 254 },
        department_id: { type: ['string', 'null'], pattern: '^[1-9][0-9]*$' },
        allow_onboarding: { type: 'boolean' },
        target_email: { type: ['string', 'null'], maxLength: 254 },
    },
};

export const invitationQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: {
            type: 'string',
            enum: ['pending', 'accepted', 'revoked', 'expired'],
        },
    },
};

export const invitationParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'iid'],
    properties: {
        tid: { type: 'string', pattern: '^[1-9][0-9]*$' },
        iid: { type: 'string', pattern: '^[1-9][0-9]*$' },
    },
};

export const memberDepartmentBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['department_id', 'version'],
    properties: {
        department_id: { type: 'string', pattern: '^[1-9][0-9]*$' },
        version: { type: 'integer', minimum: 1 },
    },
};

export const memberRolesBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['role_ids', 'version'],
    properties: {
        role_ids: {
            type: 'array',
            maxItems: 50,
            items: { type: 'string', pattern: '^[1-9][0-9]*$' },
        },
        version: { type: 'integer', minimum: 1 },
    },
};
