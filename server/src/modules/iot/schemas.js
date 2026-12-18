import { envelopeSchema } from '../../shared/errors.js';

export const iotResponseSchema = {
    200: envelopeSchema,
    400: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
    503: envelopeSchema,
};

const idPattern = '^[1-9][0-9]*$';
const codePattern = '^[a-z0-9][a-z0-9_-]{1,63}$';
const nullableText = (maxLength) => ({ type: ['string', 'null'], maxLength });

export const tenantParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid'],
    properties: { tid: { type: 'string', pattern: idPattern } },
};

export const gatewayParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'gid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        gid: { type: 'string', pattern: idPattern },
    },
};

export const deviceParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'did'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        did: { type: 'string', pattern: idPattern },
    },
};

export const endpointParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'eid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        eid: { type: 'string', pattern: idPattern },
    },
};

export const pointParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'pid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        pid: { type: 'string', pattern: idPattern },
    },
};

export const tagDimensionParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'tdid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        tdid: { type: 'string', pattern: idPattern },
    },
};

export const tagOptionParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'toid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        toid: { type: 'string', pattern: idPattern },
    },
};

export const deviceListQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        tag_id: { type: 'string', pattern: idPattern },
    },
};

export const versionQuerySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: { version: { type: 'string', pattern: idPattern } },
};

export const valuesQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 500 },
        offset: { type: 'integer', minimum: 0 },
    },
};

export const gatewayCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', pattern: codePattern },
        name: { type: 'string', minLength: 1, maxLength: 120 },
        description: nullableText(500),
    },
};

export const gatewayUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 120 },
        description: nullableText(500),
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

export const gatewayVersionBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['version'],
    properties: { version: { type: 'integer', minimum: 1 } },
};

export const deviceCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['gateway_id', 'code', 'name'],
    properties: {
        gateway_id: { type: 'string', pattern: idPattern },
        code: { type: 'string', pattern: codePattern },
        name: { type: 'string', minLength: 1, maxLength: 120 },
        description: nullableText(500),
    },
};

export const deviceUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 120 },
        description: nullableText(500),
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

const endpointBaseProperties = {
    name: { type: 'string', minLength: 1, maxLength: 120 },
    host: { type: 'string', minLength: 1, maxLength: 255 },
    port: { type: 'integer', minimum: 1, maximum: 65535 },
    poll_interval_ms: { type: 'integer', minimum: 100, maximum: 3600000 },
    timeout_ms: { type: 'integer', minimum: 100, maximum: 60000 },
    params: { type: 'object' },
};

export const endpointCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name', 'protocol', 'host', 'port'],
    properties: {
        code: { type: 'string', pattern: codePattern },
        protocol: { type: 'string', enum: ['s7', 'modbus_tcp'] },
        ...endpointBaseProperties,
    },
};

export const endpointUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: [
        'name',
        'host',
        'port',
        'poll_interval_ms',
        'timeout_ms',
        'params',
        'version',
    ],
    properties: {
        ...endpointBaseProperties,
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

const pointBaseProperties = {
    name: { type: 'string', minLength: 1, maxLength: 120 },
    address: { type: 'string', minLength: 1, maxLength: 128 },
    register_type: {
        type: ['string', 'null'],
        enum: ['holding_register', 'input_register', 'coil', 'discrete_input', null],
    },
    data_type: {
        type: 'string',
        enum: ['bool', 'int16', 'uint16', 'int32', 'uint32', 'float32'],
    },
    quantity: { type: ['integer', 'null'], minimum: 1, maximum: 125 },
    unit: nullableText(32),
    scale_factor: { type: 'number' },
    byte_order: {
        type: 'string',
        enum: ['big_endian', 'little_endian', 'big_endian_byte_swap', 'little_endian_byte_swap'],
    },
    sample_interval_ms: { type: ['integer', 'null'], minimum: 100, maximum: 3600000 },
    is_enabled: { type: 'boolean' },
};

export const pointCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name', 'address', 'data_type', 'byte_order'],
    properties: {
        code: { type: 'string', pattern: codePattern },
        ...pointBaseProperties,
    },
};

export const pointUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: [
        'name',
        'address',
        'data_type',
        'byte_order',
        'scale_factor',
        'version',
    ],
    properties: {
        ...pointBaseProperties,
        version: { type: 'integer', minimum: 1 },
    },
};

export const alertRuleParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'rid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        rid: { type: 'string', pattern: idPattern },
    },
};

export const alertParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tid', 'aid'],
    properties: {
        tid: { type: 'string', pattern: idPattern },
        aid: { type: 'string', pattern: idPattern },
    },
};

export const processingPointListQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        device_id: { type: 'string', pattern: idPattern },
    },
};

export const virtualPointCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['device_id', 'code', 'name', 'rule_type'],
    properties: {
        device_id: { type: 'string', pattern: idPattern },
        code: { type: 'string', pattern: codePattern },
        name: { type: 'string', minLength: 1, maxLength: 120 },
        rule_type: { type: 'string', enum: ['expression', 'window_aggregate'] },
        expression: nullableText(1000),
        window_source: nullableText(140),
        aggregate_func: {
            type: ['string', 'null'],
            enum: ['avg', 'min', 'max', 'sum', 'count', 'last', 'first', null],
        },
        window_seconds: { type: ['integer', 'null'], minimum: 1, maximum: 2592000 },
        unit: nullableText(32),
        data_type: { type: 'string', enum: ['float32', 'float64'] },
        is_enabled: { type: 'boolean' },
    },
};

export const virtualPointUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'rule_type', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 120 },
        rule_type: { type: 'string', enum: ['expression', 'window_aggregate'] },
        expression: nullableText(1000),
        window_source: nullableText(140),
        aggregate_func: {
            type: ['string', 'null'],
            enum: ['avg', 'min', 'max', 'sum', 'count', 'last', 'first', null],
        },
        window_seconds: { type: ['integer', 'null'], minimum: 1, maximum: 2592000 },
        unit: nullableText(32),
        data_type: { type: 'string', enum: ['float32', 'float64'] },
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

const alertRuleBaseProperties = {
    device_id: { type: 'string', pattern: idPattern },
    name: { type: 'string', minLength: 1, maxLength: 120 },
    target_type: { type: 'string', enum: ['point', 'endpoint'] },
    target_point_id: { type: ['string', 'null'], pattern: idPattern },
    target_endpoint_id: { type: ['string', 'null'], pattern: idPattern },
    operator: {
        type: ['string', 'null'],
        enum: ['gt', 'gte', 'lt', 'lte', 'eq', 'neq', 'between', null],
    },
    threshold_value: { type: ['string', 'null'], maxLength: 40 },
    threshold_value_max: { type: ['string', 'null'], maxLength: 40 },
    consecutive_count: { type: 'integer', minimum: 1, maximum: 1000 },
    duration_seconds: { type: 'integer', minimum: 0, maximum: 86400 },
    severity: { type: 'string', enum: ['info', 'warning', 'critical'] },
    cooldown_seconds: { type: 'integer', minimum: 0, maximum: 86400 },
    notify_in_app: { type: 'boolean' },
    notify_email: { type: 'boolean' },
    notify_on_resolve: { type: 'boolean' },
    recipient_member_ids: {
        type: 'array',
        maxItems: 50,
        items: { type: 'string', pattern: idPattern },
    },
    is_enabled: { type: 'boolean' },
};

export const alertRuleCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['device_id', 'name', 'target_type'],
    properties: alertRuleBaseProperties,
};

export const alertRuleUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['device_id', 'name', 'target_type', 'version'],
    properties: {
        ...alertRuleBaseProperties,
        version: { type: 'integer', minimum: 1 },
    },
};

export const alertListQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['active', 'resolved'] },
        severity: { type: 'string', enum: ['info', 'warning', 'critical'] },
        device_id: { type: 'string', pattern: idPattern },
    },
};

export const tagDimensionCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', pattern: codePattern },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        allow_multiple: { type: 'boolean' },
        sort_order: { type: 'integer', minimum: -9999, maximum: 9999 },
    },
};

export const tagDimensionUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'sort_order', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        allow_multiple: { type: 'boolean' },
        sort_order: { type: 'integer', minimum: -9999, maximum: 9999 },
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

export const tagOptionCreateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'name'],
    properties: {
        code: { type: 'string', pattern: codePattern },
        name: { type: 'string', minLength: 1, maxLength: 100 },
        sort_order: { type: 'integer', minimum: -9999, maximum: 9999 },
    },
};

export const tagOptionUpdateBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['name', 'sort_order', 'version'],
    properties: {
        name: { type: 'string', minLength: 1, maxLength: 100 },
        sort_order: { type: 'integer', minimum: -9999, maximum: 9999 },
        is_enabled: { type: 'boolean' },
        version: { type: 'integer', minimum: 1 },
    },
};

export const deviceTagsBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['tag_ids'],
    properties: {
        tag_ids: {
            type: 'array',
            maxItems: 200,
            items: { type: 'string', pattern: idPattern },
        },
    },
};

export const agentRegisterBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['enrollment_code'],
    properties: {
        enrollment_code: { type: 'string', minLength: 10, maxLength: 200 },
        agent_version: nullableText(64),
        node_red_version: nullableText(64),
        node_red_status: nullableText(200),
    },
};

export const agentHeartbeatBodySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        agent_version: nullableText(64),
        node_red_version: nullableText(64),
        node_red_status: nullableText(200),
    },
};

export const agentConfigQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        known_version: { type: 'integer', minimum: 0 },
    },
};

export const agentAckBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['config_version', 'status'],
    properties: {
        config_version: { type: 'integer', minimum: 1 },
        status: { type: 'string', enum: ['applied', 'failed'] },
        error: nullableText(500),
    },
};

export const agentTelemetryBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['batch_id', 'items'],
    properties: {
        batch_id: { type: 'string', minLength: 1, maxLength: 100 },
        items: {
            type: 'array',
            minItems: 1,
            maxItems: 500,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['device_code', 'endpoint_code', 'point_code', 'value'],
                properties: {
                    device_code: { type: 'string', minLength: 1, maxLength: 64 },
                    endpoint_code: { type: 'string', minLength: 1, maxLength: 64 },
                    point_code: { type: 'string', minLength: 1, maxLength: 64 },
                    value: {},
                    quality: { type: 'string', enum: ['good', 'bad', 'stale', 'timeout'] },
                    collected_at: { type: ['string', 'null'], maxLength: 64 },
                },
            },
        },
    },
};

export const agentEndpointStatusBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['statuses'],
    properties: {
        statuses: {
            type: 'array',
            maxItems: 500,
            items: {
                type: 'object',
                additionalProperties: false,
                required: ['device_code', 'endpoint_code', 'status'],
                properties: {
                    device_code: { type: 'string', minLength: 1, maxLength: 64 },
                    endpoint_code: { type: 'string', minLength: 1, maxLength: 64 },
                    status: { type: 'string', enum: ['unknown', 'online', 'offline'] },
                    latency_ms: { type: ['integer', 'null'], minimum: 0, maximum: 60000 },
                    error: nullableText(500),
                },
            },
        },
    },
};

export const platformIotQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 200 },
        offset: { type: 'integer', minimum: 0 },
        keyword: { type: 'string', maxLength: 100 },
    },
};
