import { AppError, mapResult, ok } from '../../shared/errors.js';
import { createToken, extractBearer, tokenDigest } from '../../shared/tokens.js';
import { iotRepository } from './repository.js';
import { ExpressionError, parseExpression } from './expression.js';
import {
    alertListQuerySchema,
    alertParamsSchema,
    alertRuleCreateBodySchema,
    alertRuleParamsSchema,
    alertRuleUpdateBodySchema,
    agentAckBodySchema,
    agentConfigQuerySchema,
    agentEndpointStatusBodySchema,
    agentHeartbeatBodySchema,
    agentRegisterBodySchema,
    agentTelemetryBodySchema,
    deviceCreateBodySchema,
    deviceListQuerySchema,
    deviceParamsSchema,
    deviceTagsBodySchema,
    deviceUpdateBodySchema,
    endpointCreateBodySchema,
    endpointParamsSchema,
    endpointUpdateBodySchema,
    gatewayCreateBodySchema,
    gatewayParamsSchema,
    gatewayUpdateBodySchema,
    gatewayVersionBodySchema,
    iotResponseSchema,
    platformIotQuerySchema,
    pointCreateBodySchema,
    pointParamsSchema,
    pointUpdateBodySchema,
    processingPointListQuerySchema,
    tagDimensionCreateBodySchema,
    tagDimensionParamsSchema,
    tagDimensionUpdateBodySchema,
    tagOptionCreateBodySchema,
    tagOptionParamsSchema,
    tagOptionUpdateBodySchema,
    tenantParamsSchema,
    valuesQuerySchema,
    versionQuerySchema,
    virtualPointCreateBodySchema,
    virtualPointUpdateBodySchema,
} from './schemas.js';

const ENROLLMENT_TTL_MS = 24 * 60 * 60 * 1000;

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

function issueEnrollmentCode() {
    const code = createToken();
    return {
        code,
        hash: tokenDigest(code),
        expiresAt: new Date(Date.now() + ENROLLMENT_TTL_MS).toISOString(),
    };
}

function prepareVirtualPointBody(body) {
    if (body.rule_type !== 'expression') {
        return { body: { ...body, expression: null, data_type: body.data_type ?? 'float32' }, ast: null };
    }
    try {
        const ast = parseExpression(body.expression ?? '');
        return {
            body: {
                ...body,
                expression: String(body.expression).trim(),
                window_source: null,
                aggregate_func: null,
                window_seconds: null,
                data_type: body.data_type ?? 'float32',
            },
            ast,
        };
    } catch (error) {
        if (error instanceof ExpressionError) throw new AppError(422, 'INVALID_ARGUMENT');
        throw error;
    }
}

export async function registerIotRoutes(app) {
    // ============ 租户端：网关 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/gateways',
        { schema: { params: tenantParamsSchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.listGateways(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/gateways',
        {
            schema: {
                params: tenantParamsSchema,
                body: gatewayCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const enrollment = issueEnrollmentCode();
            const result = mapResult(
                await iotRepository.createGateway(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    request.body,
                    enrollment.hash,
                    enrollment.expiresAt,
                ),
            );
            return ok(
                {
                    ...result,
                    enrollment_code: enrollment.code,
                    enrollment_expires_at:
                        result.gateway?.enrollment_expires_at ?? enrollment.expiresAt,
                },
                request.id,
            );
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/gateways/:gid',
        {
            schema: {
                params: gatewayParamsSchema,
                body: gatewayUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateGateway(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.gid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/gateways/:gid/enrollment-code',
        {
            schema: {
                params: gatewayParamsSchema,
                body: gatewayVersionBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const enrollment = issueEnrollmentCode();
            const result = mapResult(
                await iotRepository.issueEnrollment(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.gid),
                    enrollment.hash,
                    enrollment.expiresAt,
                    request.body.version,
                ),
            );
            return ok(
                {
                    ...result,
                    enrollment_code: enrollment.code,
                    enrollment_expires_at: enrollment.expiresAt,
                },
                request.id,
            );
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/gateways/:gid/revoke-token',
        {
            schema: {
                params: gatewayParamsSchema,
                body: gatewayVersionBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.revokeGatewayToken(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.gid),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/gateways/:gid',
        {
            schema: {
                params: gatewayParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteGateway(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.gid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：设备 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/devices',
        {
            schema: {
                params: tenantParamsSchema,
                querystring: deviceListQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const tagId = request.query?.tag_id ? Number(request.query.tag_id) : null;
            const result = mapResult(
                await iotRepository.listDevices(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    tagId,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/iot/devices/:did',
        { schema: { params: deviceParamsSchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.getDevice(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/devices',
        {
            schema: {
                params: tenantParamsSchema,
                body: deviceCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createDevice(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/devices/:did',
        {
            schema: {
                params: deviceParamsSchema,
                body: deviceUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateDevice(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/devices/:did',
        {
            schema: {
                params: deviceParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteDevice(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：标签预设 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/tags',
        { schema: { params: tenantParamsSchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.listTags(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/tag-dimensions',
        {
            schema: {
                params: tenantParamsSchema,
                body: tagDimensionCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createTagDimension(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/tag-dimensions/:tdid',
        {
            schema: {
                params: tagDimensionParamsSchema,
                body: tagDimensionUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateTagDimension(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.tdid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/tag-dimensions/:tdid',
        {
            schema: {
                params: tagDimensionParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteTagDimension(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.tdid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/tag-dimensions/:tdid/options',
        {
            schema: {
                params: tagDimensionParamsSchema,
                body: tagOptionCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createTagOption(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.tdid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/tag-options/:toid',
        {
            schema: {
                params: tagOptionParamsSchema,
                body: tagOptionUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateTagOption(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.toid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/tag-options/:toid',
        {
            schema: {
                params: tagOptionParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteTagOption(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.toid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/tenant/tenants/:tid/iot/devices/:did/tags',
        {
            schema: {
                params: deviceParamsSchema,
                body: deviceTagsBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.setDeviceTags(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body.tag_ids,
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：协议端点 ============
    app.post(
        '/api/tenant/tenants/:tid/iot/devices/:did/endpoints',
        {
            schema: {
                params: deviceParamsSchema,
                body: endpointCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createEndpoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/endpoints/:eid',
        {
            schema: {
                params: endpointParamsSchema,
                body: endpointUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateEndpoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.eid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/endpoints/:eid',
        {
            schema: {
                params: endpointParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteEndpoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.eid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：数据点 ============
    app.post(
        '/api/tenant/tenants/:tid/iot/endpoints/:eid/points',
        {
            schema: {
                params: endpointParamsSchema,
                body: pointCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createPoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.eid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/points/:pid',
        {
            schema: {
                params: pointParamsSchema,
                body: pointUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updatePoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/points/:pid',
        {
            schema: {
                params: pointParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deletePoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：数据加工 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/processing-points',
        {
            schema: {
                params: tenantParamsSchema,
                querystring: processingPointListQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const deviceId = request.query?.device_id ? Number(request.query.device_id) : null;
            const result = mapResult(
                await iotRepository.listProcessingPoints(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    deviceId,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/processing-points',
        {
            schema: {
                params: tenantParamsSchema,
                body: virtualPointCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const prepared = prepareVirtualPointBody(request.body);
            const result = mapResult(
                await iotRepository.createVirtualPoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    prepared.body,
                    prepared.ast,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/processing-points/:pid',
        {
            schema: {
                params: pointParamsSchema,
                body: virtualPointUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const prepared = prepareVirtualPointBody(request.body);
            const result = mapResult(
                await iotRepository.updateVirtualPoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    prepared.body,
                    prepared.ast,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/processing-points/:pid',
        {
            schema: {
                params: pointParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteVirtualPoint(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：数据告警 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/alert-rules',
        { schema: { params: tenantParamsSchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.listAlertRules(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/alert-rules',
        {
            schema: {
                params: tenantParamsSchema,
                body: alertRuleCreateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.createAlertRule(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/iot/alert-rules/:rid',
        {
            schema: {
                params: alertRuleParamsSchema,
                body: alertRuleUpdateBodySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.updateAlertRule(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/iot/alert-rules/:rid',
        {
            schema: {
                params: alertRuleParamsSchema,
                querystring: versionQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.deleteAlertRule(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/iot/alerts',
        {
            schema: {
                params: tenantParamsSchema,
                querystring: alertListQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await iotRepository.listAlerts(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 50),
                        offset: Number(query.offset ?? 0),
                        status: query.status ?? null,
                        severity: query.severity ?? null,
                        deviceId: query.device_id ? Number(query.device_id) : null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/iot/alerts/:aid/ack',
        {
            schema: {
                params: alertParamsSchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await iotRepository.ackAlert(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.aid),
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 租户端：最新值 ============
    app.get(
        '/api/tenant/tenants/:tid/iot/values',
        {
            schema: {
                params: tenantParamsSchema,
                querystring: valuesQuerySchema,
                response: iotResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await iotRepository.listValues(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 100),
                        offset: Number(query.offset ?? 0),
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ Agent 接口（网关 Token 鉴权） ============
    app.post(
        '/api/iot/agent/register',
        { schema: { body: agentRegisterBodySchema, response: iotResponseSchema } },
        async (request) => {
            const enrollmentHash = tokenDigest(request.body.enrollment_code.trim());
            const gatewayToken = createToken();
            const tokenHash = tokenDigest(gatewayToken);
            const result = mapResult(
                await iotRepository.agentRegister(
                    app.pools.tenant,
                    enrollmentHash,
                    tokenHash,
                    request.id,
                    request.body,
                ),
            );
            return ok({ ...result, gateway_token: gatewayToken }, request.id);
        },
    );

    app.post(
        '/api/iot/agent/heartbeat',
        { schema: { body: agentHeartbeatBodySchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.agentHeartbeat(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    request.body ?? {},
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/iot/agent/config',
        { schema: { querystring: agentConfigQuerySchema, response: iotResponseSchema } },
        async (request) => {
            const known = Number(request.query?.known_version ?? 0);
            const result = mapResult(
                await iotRepository.agentGetConfig(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    known,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/iot/agent/config/ack',
        { schema: { body: agentAckBodySchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.agentAckConfig(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/iot/agent/telemetry',
        { schema: { body: agentTelemetryBodySchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.agentTelemetry(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/iot/agent/endpoint-status',
        { schema: { body: agentEndpointStatusBodySchema, response: iotResponseSchema } },
        async (request) => {
            const result = mapResult(
                await iotRepository.agentEndpointStatus(
                    app.pools.tenant,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    // ============ 平台端：IoT 监管 ============
    app.get(
        '/api/platform/iot/gateways',
        { schema: { querystring: platformIotQuerySchema, response: iotResponseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await iotRepository.platformListGateways(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    {
                        limit: Number(query.limit ?? 50),
                        offset: Number(query.offset ?? 0),
                        keyword: query.keyword ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );
}
