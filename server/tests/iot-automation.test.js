import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app, username, audience) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: { username, password: process.env.DEV_PASSWORD, audience },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('IoT 数据加工与数据告警：表达式、窗口聚合、告警触发恢复与通知', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const suffix = Date.now();
    let tid = null;
    let gatewayId = null;
    let deviceId = null;
    let createdEmailIdentityId = null;

    try {
        const sourceUser = await client.query(
            `SELECT user_id FROM auth.identities
             WHERE kind = 'username' AND normalized_value = 'devadmin' LIMIT 1`,
        );
        const sourceUserId = sourceUser.rows[0].user_id;
        const existingEmail = await client.query(
            `SELECT id FROM auth.identities WHERE user_id = $1 AND kind = 'email'`,
            [sourceUserId],
        );
        if (existingEmail.rowCount === 0) {
            const email = `devadmin-${suffix}@example.test`;
            const inserted = await client.query(
                `INSERT INTO auth.identities
                    (user_id, kind, value, normalized_value, verified_at)
                 VALUES ($1, 'email', $2, $2, clock_timestamp())
                 RETURNING id`,
                [sourceUserId, email],
            );
            createdEmailIdentityId = inserted.rows[0].id;
        }

        const tenantToken = await login(app, 'devadmin', 'tenant');
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const tenants = await call('GET', '/api/tenant/tenants', tenantToken);
        tid = tenants.json().data.tenants.find((item) => item.code === 'dev-tenant').id;

        const myPermissions = await call(
            'GET',
            `/api/tenant/tenants/${tid}/me/permissions`,
            tenantToken,
        );
        const perms = myPermissions.json().data.permissions;
        assert.ok(perms.includes('tenant:iot:processing:manage'));
        assert.ok(perms.includes('tenant:iot:alerting:manage'));

        const gw = await call('POST', `/api/tenant/tenants/${tid}/iot/gateways`, tenantToken, {
            code: `gw_auto_${suffix}`,
            name: '自动化测试网关',
        });
        assert.equal(gw.statusCode, 200, gw.body);
        gatewayId = gw.json().data.gateway.id;
        const registered = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/register',
            payload: { enrollment_code: gw.json().data.enrollment_code },
        });
        assert.equal(registered.statusCode, 200, registered.body);
        const agentToken = registered.json().data.gateway_token;

        const device = await call('POST', `/api/tenant/tenants/${tid}/iot/devices`, tenantToken, {
            gateway_id: gatewayId,
            code: `dev_auto_${suffix}`,
            name: '自动化测试设备',
        });
        assert.equal(device.statusCode, 200, device.body);
        deviceId = device.json().data.device_id;

        const endpoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/endpoints`,
            tenantToken,
            {
                code: 'mb1',
                name: 'Modbus 测试端点',
                protocol: 'modbus_tcp',
                host: '127.0.0.1',
                port: 502,
                poll_interval_ms: 1000,
                timeout_ms: 1000,
                params: { unit_id: 1 },
            },
        );
        assert.equal(endpoint.statusCode, 200, endpoint.body);
        const endpointId = endpoint.json().data.endpoint_id;

        const createRawPoint = async (code, address) => {
            const response = await call(
                'POST',
                `/api/tenant/tenants/${tid}/iot/endpoints/${endpointId}/points`,
                tenantToken,
                {
                    code,
                    name: `点位 ${code}`,
                    address: String(address),
                    register_type: 'holding_register',
                    data_type: 'uint16',
                    quantity: 1,
                    unit: 'U',
                    scale_factor: 1,
                    byte_order: 'big_endian',
                },
            );
            assert.equal(response.statusCode, 200, response.body);
            return response.json().data.point_id;
        };
        const rawPointId = await createRawPoint('v1', 0);
        await createRawPoint('v2', 1);

        const expressionPoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/processing-points`,
            tenantToken,
            {
                device_id: deviceId,
                code: 'calc_sum',
                name: '合成值',
                rule_type: 'expression',
                expression: '{mb1.v1} + {mb1.v2} * 2',
                unit: 'U',
                data_type: 'float32',
                is_enabled: true,
            },
        );
        assert.equal(expressionPoint.statusCode, 200, expressionPoint.body);

        const invalidCycle = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/processing-points`,
            tenantToken,
            {
                device_id: deviceId,
                code: 'calc_self',
                name: '自引用',
                rule_type: 'expression',
                expression: '{calc:calc_self} + 1',
                data_type: 'float32',
            },
        );
        assert.equal(invalidCycle.statusCode, 422, invalidCycle.body);

        const windowPoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/processing-points`,
            tenantToken,
            {
                device_id: deviceId,
                code: 'avg_v1',
                name: 'v1 平均值',
                rule_type: 'window_aggregate',
                window_source: 'mb1.v1',
                aggregate_func: 'avg',
                window_seconds: 3600,
                unit: 'U',
                data_type: 'float32',
                is_enabled: true,
            },
        );
        assert.equal(windowPoint.statusCode, 200, windowPoint.body);

        const pointRule = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/alert-rules`,
            tenantToken,
            {
                device_id: deviceId,
                name: 'v1 超限告警',
                target_type: 'point',
                target_point_id: rawPointId,
                operator: 'gt',
                threshold_value: '15',
                threshold_value_max: null,
                consecutive_count: 2,
                duration_seconds: 0,
                severity: 'warning',
                cooldown_seconds: 0,
                notify_in_app: true,
                notify_email: true,
                notify_on_resolve: true,
                recipient_member_ids: [],
                is_enabled: true,
            },
        );
        assert.equal(pointRule.statusCode, 200, pointRule.body);

        const endpointRule = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/alert-rules`,
            tenantToken,
            {
                device_id: deviceId,
                name: '端点离线告警',
                target_type: 'endpoint',
                target_endpoint_id: endpointId,
                consecutive_count: 1,
                duration_seconds: 0,
                severity: 'critical',
                cooldown_seconds: 0,
                notify_in_app: true,
                notify_email: false,
                notify_on_resolve: true,
                recipient_member_ids: [],
                is_enabled: true,
            },
        );
        assert.equal(endpointRule.statusCode, 200, endpointRule.body);

        const sendTelemetry = async (batch, v1, v2) => {
            const response = await app.inject({
                method: 'POST',
                url: '/api/iot/agent/telemetry',
                headers: { authorization: `Bearer ${agentToken}` },
                payload: {
                    batch_id: batch,
                    items: [
                        {
                            device_code: `dev_auto_${suffix}`,
                            endpoint_code: 'mb1',
                            point_code: 'v1',
                            value: v1,
                            quality: 'good',
                        },
                        {
                            device_code: `dev_auto_${suffix}`,
                            endpoint_code: 'mb1',
                            point_code: 'v2',
                            value: v2,
                            quality: 'good',
                        },
                    ],
                },
            });
            assert.equal(response.statusCode, 200, response.body);
            assert.equal(response.json().data.accepted, 2);
        };

        await sendTelemetry(`auto-1-${suffix}`, 10, 5);
        await sendTelemetry(`auto-2-${suffix}`, 20, 5);
        await sendTelemetry(`auto-3-${suffix}`, 20, 5);

        const processing = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/processing-points?device_id=${deviceId}`,
            tenantToken,
        );
        assert.equal(processing.statusCode, 200, processing.body);
        const processingItems = processing.json().data.items;
        const calcSum = processingItems.find((item) => item.code === 'calc_sum');
        const avgV1 = processingItems.find((item) => item.code === 'avg_v1');
        assert.equal(Number(calcSum.latest_value), 30);
        assert.ok(Math.abs(Number(avgV1.latest_value) - 50 / 3) < 0.0001);

        const endpointStatus = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/endpoint-status',
            headers: { authorization: `Bearer ${agentToken}` },
            payload: {
                statuses: [
                    {
                        device_code: `dev_auto_${suffix}`,
                        endpoint_code: 'mb1',
                        status: 'offline',
                        error: 'ECONNREFUSED',
                    },
                ],
            },
        });
        assert.equal(endpointStatus.statusCode, 200, endpointStatus.body);

        const rules = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/alert-rules`,
            tenantToken,
        );
        assert.equal(rules.statusCode, 200, rules.body);
        const rulesItems = rules.json().data.items;
        const pointRuleRow = rulesItems.find((item) => item.name === 'v1 超限告警');
        const endpointRuleRow = rulesItems.find((item) => item.name === '端点离线告警');
        assert.ok(pointRuleRow.active_alert_id);
        assert.ok(endpointRuleRow.active_alert_id);

        const alerts = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/alerts?limit=50&offset=0&status=active`,
            tenantToken,
        );
        assert.equal(alerts.statusCode, 200, alerts.body);
        const activeAlerts = alerts.json().data.items;
        assert.ok(activeAlerts.length >= 2);
        assert.ok(activeAlerts.some((item) => item.rule_name === 'v1 超限告警' && item.status === 'active'));
        assert.ok(activeAlerts.some((item) => item.rule_name === '端点离线告警' && item.status === 'active'));

        // 通知与邮件 Outbox
        const notificationCount = await client.query(
            `SELECT count(*)::int AS count FROM system.tenant_notifications
             WHERE tenant_id = $1 AND action_type = 'iot.alert'
               AND action_data->>'device_id' = $2`,
            [tid, deviceId],
        );
        assert.ok(notificationCount.rows[0].count >= 2);
        const emailCount = await client.query(
            `SELECT count(*)::int AS count FROM system.outbox_events
             WHERE event_type = 'email.iot_alert'
               AND payload->>'alert_id' IN (
                   SELECT id::text FROM iot.alerts
                   WHERE tenant_id = $1 AND device_id = $2
               )`,
            [tid, deviceId],
        );
        assert.ok(emailCount.rows[0].count >= 1);

        const endpointAlert = activeAlerts.find((item) => item.rule_name === '端点离线告警');
        const ack = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/alerts/${endpointAlert.id}/ack`,
            tenantToken,
        );
        assert.equal(ack.statusCode, 200, ack.body);
        assert.ok(ack.json().data.acknowledged_at);

        // 端点恢复在线 + 点位恢复正常，告警解除
        await app.inject({
            method: 'POST',
            url: '/api/iot/agent/endpoint-status',
            headers: { authorization: `Bearer ${agentToken}` },
            payload: {
                statuses: [
                    {
                        device_code: `dev_auto_${suffix}`,
                        endpoint_code: 'mb1',
                        status: 'online',
                        latency_ms: 2,
                    },
                ],
            },
        });
        await sendTelemetry(`auto-4-${suffix}`, 5, 5);

        const resolvedAlerts = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/alerts?limit=50&offset=0&status=resolved`,
            tenantToken,
        );
        assert.equal(resolvedAlerts.statusCode, 200, resolvedAlerts.body);
        const resolved = resolvedAlerts.json().data.items;
        assert.ok(resolved.some((item) => item.rule_name === 'v1 超限告警' && item.resolved_value === 5));
        assert.ok(resolved.some((item) => item.rule_name === '端点离线告警' && item.status === 'resolved'));

        const rulesAfterResolve = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/alert-rules`,
            tenantToken,
        );
        assert.ok(
            rulesAfterResolve.json().data.items.every((item) => item.active_alert_id === null),
        );
    } finally {
        if (tid && deviceId) {
            await client.query(
                `DELETE FROM system.tenant_notifications
                 WHERE tenant_id = $1 AND action_type = 'iot.alert'
                   AND action_data->>'device_id' = $2`,
                [tid, deviceId],
            );
            await client.query(
                `DELETE FROM system.outbox_events
                 WHERE event_type = 'email.iot_alert'
                   AND payload->>'alert_id' IN (
                       SELECT id::text FROM iot.alerts WHERE tenant_id = $1 AND device_id = $2
                   )`,
                [tid, deviceId],
            );
            await client.query('DELETE FROM iot.alerts WHERE tenant_id = $1 AND device_id = $2', [
                tid,
                deviceId,
            ]);
            await client.query('DELETE FROM iot.devices WHERE tenant_id = $1 AND id = $2', [
                tid,
                deviceId,
            ]);
        }
        if (tid && gatewayId) {
            await client.query('DELETE FROM iot.gateways WHERE tenant_id = $1 AND id = $2', [
                tid,
                gatewayId,
            ]);
        }
        if (createdEmailIdentityId) {
            await client.query('DELETE FROM auth.identities WHERE id = $1', [
                createdEmailIdentityId,
            ]);
        }
        await client.end();
        await app.close();
    }
});
