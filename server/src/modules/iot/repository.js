async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const iotRepository = {
    listGateways(pool, hash, tenantId, requestId) {
        return call(
            pool,
            'SELECT api_tenant.list_iot_gateways($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, tenantId],
        );
    },
    createGateway(pool, hash, tenantId, requestId, body, enrollmentHash, enrollmentExpiresAt) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_gateway(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text,
                $7::bytea, $8::timestamptz
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                body.code,
                body.name,
                body.description ?? null,
                enrollmentHash,
                enrollmentExpiresAt,
            ],
        );
    },
    updateGateway(pool, hash, tenantId, requestId, gatewayId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_gateway(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::boolean, $8::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                gatewayId,
                body.name,
                body.description ?? null,
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    issueEnrollment(
        pool,
        hash,
        tenantId,
        requestId,
        gatewayId,
        enrollmentHash,
        enrollmentExpiresAt,
        version,
    ) {
        return call(
            pool,
            `SELECT api_tenant.issue_iot_gateway_enrollment(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bytea,
                $6::timestamptz, $7::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                gatewayId,
                enrollmentHash,
                enrollmentExpiresAt,
                version,
            ],
        );
    },
    revokeGatewayToken(pool, hash, tenantId, requestId, gatewayId, version) {
        return call(
            pool,
            `SELECT api_tenant.revoke_iot_gateway_token(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, gatewayId, version],
        );
    },
    deleteGateway(pool, hash, tenantId, requestId, gatewayId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_gateway(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, gatewayId, version],
        );
    },
    listDevices(pool, hash, tenantId, requestId, tagId = null) {
        return call(
            pool,
            `SELECT api_tenant.list_iot_devices(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, tagId],
        );
    },
    getDevice(pool, hash, tenantId, requestId, deviceId) {
        return call(
            pool,
            `SELECT api_tenant.get_iot_device(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, deviceId],
        );
    },
    createDevice(pool, hash, tenantId, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_device(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text, $7::text
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                Number(body.gateway_id),
                body.code,
                body.name,
                body.description ?? null,
            ],
        );
    },
    updateDevice(pool, hash, tenantId, requestId, deviceId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_device(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::boolean, $8::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                deviceId,
                body.name,
                body.description ?? null,
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deleteDevice(pool, hash, tenantId, requestId, deviceId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_device(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, deviceId, version],
        );
    },
    createEndpoint(pool, hash, tenantId, requestId, deviceId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_endpoint(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::text, $8::text, $9::integer, $10::integer, $11::integer, $12::jsonb
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                deviceId,
                body.code,
                body.name,
                body.protocol,
                body.host,
                body.port,
                body.poll_interval_ms ?? 1000,
                body.timeout_ms ?? 2000,
                JSON.stringify(body.params ?? {}),
            ],
        );
    },
    updateEndpoint(pool, hash, tenantId, requestId, endpointId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_endpoint(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::integer, $8::integer, $9::integer, $10::jsonb, $11::boolean, $12::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                endpointId,
                body.name,
                body.host,
                body.port,
                body.poll_interval_ms,
                body.timeout_ms,
                JSON.stringify(body.params ?? {}),
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deleteEndpoint(pool, hash, tenantId, requestId, endpointId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_endpoint(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, endpointId, version],
        );
    },
    createPoint(pool, hash, tenantId, requestId, endpointId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::text, $8::text, $9::text, $10::integer, $11::text, $12::numeric,
                $13::text, $14::integer, $15::boolean
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                endpointId,
                body.code,
                body.name,
                body.address,
                body.register_type ?? null,
                body.data_type,
                body.quantity ?? null,
                body.unit ?? null,
                body.scale_factor ?? 1,
                body.byte_order,
                body.sample_interval_ms ?? null,
                body.is_enabled ?? null,
            ],
        );
    },
    updatePoint(pool, hash, tenantId, requestId, pointId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::text, $8::text, $9::integer, $10::text, $11::numeric, $12::text,
                $13::integer, $14::boolean, $15::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                pointId,
                body.name,
                body.address,
                body.register_type ?? null,
                body.data_type,
                body.quantity ?? null,
                body.unit ?? null,
                body.scale_factor,
                body.byte_order,
                body.sample_interval_ms ?? null,
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deletePoint(pool, hash, tenantId, requestId, pointId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, pointId, version],
        );
    },
    listTags(pool, hash, tenantId, requestId) {
        return call(
            pool,
            'SELECT api_tenant.list_iot_tags($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, tenantId],
        );
    },
    createTagDimension(pool, hash, tenantId, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_tag_dimension(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::boolean, $7::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                body.code,
                body.name,
                body.allow_multiple ?? false,
                body.sort_order ?? 0,
            ],
        );
    },
    updateTagDimension(pool, hash, tenantId, requestId, dimensionId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_tag_dimension(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::boolean,
                $7::integer, $8::boolean, $9::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                dimensionId,
                body.name,
                body.allow_multiple ?? null,
                body.sort_order,
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deleteTagDimension(pool, hash, tenantId, requestId, dimensionId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_tag_dimension(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, dimensionId, version],
        );
    },
    createTagOption(pool, hash, tenantId, requestId, dimensionId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_tag_option(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text, $7::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                dimensionId,
                body.code,
                body.name,
                body.sort_order ?? 0,
            ],
        );
    },
    updateTagOption(pool, hash, tenantId, requestId, optionId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_tag_option(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::integer,
                $7::boolean, $8::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                optionId,
                body.name,
                body.sort_order,
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deleteTagOption(pool, hash, tenantId, requestId, optionId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_tag_option(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, optionId, version],
        );
    },
    setDeviceTags(pool, hash, tenantId, requestId, deviceId, tagIds) {
        return call(
            pool,
            `SELECT api_tenant.set_iot_device_tags(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb
             ) AS result`,
            [hash, requestId, tenantId, deviceId, JSON.stringify(tagIds ?? [])],
        );
    },
    listProcessingPoints(pool, hash, tenantId, requestId, deviceId = null) {
        return call(
            pool,
            `SELECT api_tenant.list_iot_processing_points(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, deviceId],
        );
    },
    createVirtualPoint(pool, hash, tenantId, requestId, body, expressionAst) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_virtual_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text, $7::text,
                $8::text, $9::jsonb, $10::text, $11::text, $12::integer, $13::text, $14::text,
                $15::boolean
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                Number(body.device_id),
                body.code,
                body.name,
                body.rule_type,
                body.rule_type === 'expression' ? body.expression : null,
                body.rule_type === 'expression' ? JSON.stringify(expressionAst) : null,
                body.rule_type === 'window_aggregate' ? body.window_source : null,
                body.rule_type === 'window_aggregate' ? body.aggregate_func : null,
                body.rule_type === 'window_aggregate' ? body.window_seconds : null,
                body.unit ?? null,
                body.data_type ?? 'float32',
                body.is_enabled ?? null,
            ],
        );
    },
    updateVirtualPoint(pool, hash, tenantId, requestId, pointId, body, expressionAst) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_virtual_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::text, $8::jsonb, $9::text, $10::text, $11::integer, $12::text,
                $13::text, $14::boolean, $15::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                pointId,
                body.name,
                body.rule_type,
                body.rule_type === 'expression' ? body.expression : null,
                body.rule_type === 'expression' ? JSON.stringify(expressionAst) : null,
                body.rule_type === 'window_aggregate' ? body.window_source : null,
                body.rule_type === 'window_aggregate' ? body.aggregate_func : null,
                body.rule_type === 'window_aggregate' ? body.window_seconds : null,
                body.unit ?? null,
                body.data_type ?? 'float32',
                body.is_enabled ?? null,
                body.version,
            ],
        );
    },
    deleteVirtualPoint(pool, hash, tenantId, requestId, pointId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_virtual_point(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, pointId, version],
        );
    },
    listAlertRules(pool, hash, tenantId, requestId) {
        return call(
            pool,
            'SELECT api_tenant.list_iot_alert_rules($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, tenantId],
        );
    },
    createAlertRule(pool, hash, tenantId, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_iot_alert_rule(
                $1::bytea, $2::uuid, $3::bigint, $4::jsonb
             ) AS result`,
            [hash, requestId, tenantId, JSON.stringify(body)],
        );
    },
    updateAlertRule(pool, hash, tenantId, requestId, ruleId, body) {
        return call(
            pool,
            `SELECT api_tenant.update_iot_alert_rule(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb, $6::integer
             ) AS result`,
            [hash, requestId, tenantId, ruleId, JSON.stringify(body), body.version],
        );
    },
    deleteAlertRule(pool, hash, tenantId, requestId, ruleId, version) {
        return call(
            pool,
            `SELECT api_tenant.delete_iot_alert_rule(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, ruleId, version],
        );
    },
    listAlerts(pool, hash, tenantId, requestId, params) {
        return call(
            pool,
            `SELECT api_tenant.list_iot_alerts(
                $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer,
                $6::text, $7::text, $8::bigint
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                params.limit,
                params.offset,
                params.status ?? null,
                params.severity ?? null,
                params.deviceId ?? null,
            ],
        );
    },
    ackAlert(pool, hash, tenantId, requestId, alertId) {
        return call(
            pool,
            `SELECT api_tenant.ack_iot_alert(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, alertId],
        );
    },
    listValues(pool, hash, tenantId, requestId, params) {
        return call(
            pool,
            `SELECT api_tenant.list_iot_values(
                $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, params.limit, params.offset],
        );
    },
    agentRegister(pool, enrollmentHash, tokenHash, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.agent_register_gateway(
                $1::bytea, $2::bytea, $3::uuid, $4::text, $5::text
             ) AS result`,
            [
                enrollmentHash,
                tokenHash,
                requestId,
                body.agent_version ?? null,
                body.node_red_version ?? null,
            ],
        );
    },
    agentHeartbeat(pool, tokenHash, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.agent_heartbeat(
                $1::bytea, $2::uuid, $3::text, $4::text, $5::text
             ) AS result`,
            [
                tokenHash,
                requestId,
                body.agent_version ?? null,
                body.node_red_version ?? null,
                body.node_red_status ?? null,
            ],
        );
    },
    agentGetConfig(pool, tokenHash, requestId, knownVersion) {
        return call(
            pool,
            `SELECT api_tenant.agent_get_config(
                $1::bytea, $2::uuid, $3::integer
             ) AS result`,
            [tokenHash, requestId, knownVersion],
        );
    },
    agentAckConfig(pool, tokenHash, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.agent_ack_config(
                $1::bytea, $2::uuid, $3::integer, $4::text, $5::text
             ) AS result`,
            [
                tokenHash,
                requestId,
                body.config_version,
                body.status,
                body.error ?? null,
            ],
        );
    },
    agentTelemetry(pool, tokenHash, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.agent_telemetry(
                $1::bytea, $2::uuid, $3::text, $4::jsonb
             ) AS result`,
            [tokenHash, requestId, body.batch_id, JSON.stringify(body.items ?? [])],
        );
    },
    agentEndpointStatus(pool, tokenHash, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.agent_endpoint_status(
                $1::bytea, $2::uuid, $3::jsonb
             ) AS result`,
            [tokenHash, requestId, JSON.stringify(body.statuses ?? [])],
        );
    },
    platformListGateways(pool, hash, requestId, params) {
        return call(
            pool,
            `SELECT api_platform.list_iot_gateways(
                $1::bytea, $2::uuid, $3::integer, $4::integer, $5::text
             ) AS result`,
            [hash, requestId, params.limit, params.offset, params.keyword ?? null],
        );
    },
};
