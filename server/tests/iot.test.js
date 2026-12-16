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

test('IoT 边缘管理：注册、配置同步、遥测与监管', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();
    const suffix = Date.now();
    let gatewayId = null;
    let deviceId = null;
    let s7EndpointId = null;
    let modbusEndpointId = null;
    let s7PointId = null;
    let modbusPointId = null;

    try {
        const tenantToken = await login(app, 'devadmin', 'tenant');
        const platformToken = await login(app, 'devadmin', 'platform');
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const tenants = await call('GET', '/api/tenant/tenants', tenantToken);
        const tenant = tenants.json().data.tenants.find((item) => item.code === 'dev-tenant');
        assert.ok(tenant);
        const tid = tenant.id;

        const myMenus = await call('GET', `/api/tenant/tenants/${tid}/me/menus`, tenantToken);
        const menuCodes = [];
        const collect = (nodes) => {
            for (const node of nodes ?? []) {
                menuCodes.push(node.code);
                collect(node.children);
            }
        };
        collect(myMenus.json().data.menu_tree);
        assert.ok(menuCodes.includes('tenant.iot.gateways'));
        assert.ok(menuCodes.includes('tenant.iot.devices'));
        assert.ok(menuCodes.includes('tenant.iot.values'));

        const createdGateway = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/gateways`,
            tenantToken,
            { code: `gw_${suffix}`, name: '测试网关', description: 'IoT 测试' },
        );
        assert.equal(createdGateway.statusCode, 200, createdGateway.body);
        const gatewayData = createdGateway.json().data;
        assert.equal(gatewayData.ok, true);
        assert.equal(gatewayData.desired_config_version, 1);
        assert.ok(gatewayData.enrollment_code);
        assert.equal(gatewayData.gateway.registered, false);
        gatewayId = gatewayData.gateway.id;

        const badRegister = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/register',
            payload: { enrollment_code: 'invalid-enrollment-code' },
        });
        assert.equal(badRegister.statusCode, 401, badRegister.body);

        const registered = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/register',
            payload: {
                enrollment_code: gatewayData.enrollment_code,
                agent_version: '0.1.0',
                node_red_version: '5.0.10',
            },
        });
        assert.equal(registered.statusCode, 200, registered.body);
        const gatewayToken = registered.json().data.gateway_token;
        assert.ok(gatewayToken);
        assert.equal(registered.json().data.gateway_code, `gw_${suffix}`);

        const reuse = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/register',
            payload: { enrollment_code: gatewayData.enrollment_code },
        });
        assert.equal(reuse.statusCode, 401, reuse.body);

        const invalidToken = await app.inject({
            method: 'GET',
            url: '/api/iot/agent/config?known_version=0',
            headers: { authorization: 'Bearer not-a-token' },
        });
        assert.equal(invalidToken.statusCode, 401, invalidToken.body);

        const heartbeat = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/heartbeat',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: {
                agent_version: '0.1.0',
                node_red_version: '5.0.10',
                node_red_status: 'online',
            },
        });
        assert.equal(heartbeat.statusCode, 200, heartbeat.body);
        assert.equal(heartbeat.json().data.desired_config_version, 1);

        const createdDevice = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/devices`,
            tenantToken,
            { gateway_id: gatewayId, code: `dev_${suffix}`, name: '测试设备' },
        );
        assert.equal(createdDevice.statusCode, 200, createdDevice.body);
        deviceId = createdDevice.json().data.device_id;
        assert.equal(createdDevice.json().data.desired_config_version, 2);

        // 标签预设与设备标签
        const tagLibrary = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/tags`,
            tenantToken,
        );
        assert.equal(tagLibrary.statusCode, 200, tagLibrary.body);
        const defaultDimensions = tagLibrary.json().data.dimensions;
        const factoryDim = defaultDimensions.find((dim) => dim.code === 'factory');
        const deviceTypeDim = defaultDimensions.find((dim) => dim.code === 'device_type');
        assert.ok(factoryDim && factoryDim.options.length >= 2);
        assert.ok(deviceTypeDim && deviceTypeDim.allow_multiple === true);
        const factoryOption = factoryDim.options[0];
        const plcOption = deviceTypeDim.options.find((opt) => opt.code === 'plc');

        const setTags = await call(
            'PUT',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/tags`,
            tenantToken,
            { tag_ids: [factoryOption.id, plcOption.id] },
        );
        assert.equal(setTags.statusCode, 200, setTags.body);
        assert.equal(setTags.json().data.tags.length, 2);

        const filteredDevices = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/devices?tag_id=${plcOption.id}`,
            tenantToken,
        );
        assert.equal(filteredDevices.statusCode, 200, filteredDevices.body);
        assert.ok(filteredDevices.json().data.items.some((item) => item.id === deviceId));
        assert.equal(filteredDevices.json().data.items[0].tags.length, 2);

        const dimensionCode = `line_${suffix}`;
        const createdDimension = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/tag-dimensions`,
            tenantToken,
            {
                code: dimensionCode,
                name: '产线',
                allow_multiple: false,
                sort_order: 50,
            },
        );
        assert.equal(createdDimension.statusCode, 200, createdDimension.body);
        const dimensionId = createdDimension.json().data.dimension_id;

        const updatedDimension = await call(
            'PATCH',
            `/api/tenant/tenants/${tid}/iot/tag-dimensions/${dimensionId}`,
            tenantToken,
            {
                name: '生产线',
                allow_multiple: false,
                sort_order: 55,
                is_enabled: true,
                version: 1,
            },
        );
        assert.equal(updatedDimension.statusCode, 200, updatedDimension.body);
        assert.equal(updatedDimension.json().data.version, 2);

        const createdOption = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/tag-dimensions/${dimensionId}/options`,
            tenantToken,
            { code: 'line_a', name: 'A 线', sort_order: 10 },
        );
        assert.equal(createdOption.statusCode, 200, createdOption.body);
        const optionId = createdOption.json().data.option_id;

        const updatedOption = await call(
            'PATCH',
            `/api/tenant/tenants/${tid}/iot/tag-options/${optionId}`,
            tenantToken,
            { name: 'A 生产线', sort_order: 10, is_enabled: false, version: 1 },
        );
        assert.equal(updatedOption.statusCode, 200, updatedOption.body);
        assert.equal(updatedOption.json().data.version, 2);

        const disabledOptionRejected = await call(
            'PUT',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/tags`,
            tenantToken,
            { tag_ids: [factoryOption.id, optionId] },
        );
        assert.equal(disabledOptionRejected.statusCode, 422, disabledOptionRejected.body);

        const deletedOption = await call(
            'DELETE',
            `/api/tenant/tenants/${tid}/iot/tag-options/${optionId}?version=2`,
            tenantToken,
        );
        assert.equal(deletedOption.statusCode, 200, deletedOption.body);

        const deletedDimension = await call(
            'DELETE',
            `/api/tenant/tenants/${tid}/iot/tag-dimensions/${dimensionId}?version=2`,
            tenantToken,
        );
        assert.equal(deletedDimension.statusCode, 200, deletedDimension.body);

        const inUse = await call(
            'DELETE',
            `/api/tenant/tenants/${tid}/iot/gateways/${gatewayId}?version=2`,
            tenantToken,
        );
        assert.equal(inUse.statusCode, 409, inUse.body);
        assert.equal(inUse.json().code, 'GATEWAY_IN_USE');

        const s7Endpoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/endpoints`,
            tenantToken,
            {
                code: 's7_1',
                name: 'S7 端点',
                protocol: 's7',
                host: '127.0.0.1',
                port: 102,
                poll_interval_ms: 2000,
                timeout_ms: 2000,
                params: { rack: 0, slot: 1 },
            },
        );
        assert.equal(s7Endpoint.statusCode, 200, s7Endpoint.body);
        s7EndpointId = s7Endpoint.json().data.endpoint_id;
        assert.equal(s7Endpoint.json().data.flow_binding.template_key, 's7_read');
        assert.equal(s7Endpoint.json().data.flow_binding.flow_key, `dev_${suffix}/s7_1`);
        assert.equal(s7Endpoint.json().data.desired_config_version, 3);

        const invalidParams = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/endpoints`,
            tenantToken,
            {
                code: 's7_bad',
                name: 'S7 错误参数',
                protocol: 's7',
                host: '127.0.0.1',
                port: 102,
                params: { rack: 99, slot: 1 },
            },
        );
        assert.equal(invalidParams.statusCode, 422, invalidParams.body);

        const modbusEndpoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}/endpoints`,
            tenantToken,
            {
                code: 'mb_1',
                name: 'Modbus 端点',
                protocol: 'modbus_tcp',
                host: '127.0.0.1',
                port: 502,
                poll_interval_ms: 1000,
                timeout_ms: 1000,
                params: { unit_id: 1 },
            },
        );
        assert.equal(modbusEndpoint.statusCode, 200, modbusEndpoint.body);
        modbusEndpointId = modbusEndpoint.json().data.endpoint_id;
        assert.equal(modbusEndpoint.json().data.flow_binding.template_key, 'modbus_tcp_read');
        assert.equal(modbusEndpoint.json().data.desired_config_version, 4);

        const s7Point = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/endpoints/${s7EndpointId}/points`,
            tenantToken,
            {
                code: 'temp_01',
                name: '加热温度',
                address: 'DB1,REAL0',
                data_type: 'float32',
                unit: '°C',
                scale_factor: 1.5,
                byte_order: 'big_endian',
            },
        );
        assert.equal(s7Point.statusCode, 200, s7Point.body);
        s7PointId = s7Point.json().data.point_id;
        assert.equal(s7Point.json().data.desired_config_version, 5);

        const modbusPoint = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/endpoints/${modbusEndpointId}/points`,
            tenantToken,
            {
                code: 'vol_01',
                name: '电压',
                address: '0',
                register_type: 'holding_register',
                data_type: 'float32',
                quantity: 2,
                unit: 'V',
                scale_factor: 0.1,
                byte_order: 'little_endian_byte_swap',
            },
        );
        assert.equal(modbusPoint.statusCode, 200, modbusPoint.body);
        modbusPointId = modbusPoint.json().data.point_id;
        assert.equal(modbusPoint.json().data.desired_config_version, 6);

        const missingRegisterType = await call(
            'POST',
            `/api/tenant/tenants/${tid}/iot/endpoints/${modbusEndpointId}/points`,
            tenantToken,
            {
                code: 'bad_01',
                name: '缺少寄存器类型',
                address: '2',
                data_type: 'uint16',
                scale_factor: 1,
                byte_order: 'big_endian',
            },
        );
        assert.equal(missingRegisterType.statusCode, 422, missingRegisterType.body);

        const detail = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}`,
            tenantToken,
        );
        assert.equal(detail.statusCode, 200, detail.body);
        const device = detail.json().data.device;
        assert.equal(device.endpoints.length, 2);
        const s7Detail = device.endpoints.find((item) => item.code === 's7_1');
        assert.equal(s7Detail.points[0].code, 'temp_01');
        assert.equal(s7Detail.points[0].quantity, 1);
        assert.equal(s7Detail.points[0].scale_factor, '1.500000');

        const configResponse = await app.inject({
            method: 'GET',
            url: '/api/iot/agent/config?known_version=0',
            headers: { authorization: `Bearer ${gatewayToken}` },
        });
        assert.equal(configResponse.statusCode, 200, configResponse.body);
        const configData = configResponse.json().data;
        assert.equal(configData.up_to_date, false);
        assert.equal(configData.config_version, 6);
        const cfgEndpoint = configData.config.devices[0].endpoints.find(
            (item) => item.code === 'mb_1',
        );
        assert.equal(cfgEndpoint.points[0].byte_order, 'little_endian_byte_swap');
        assert.equal(Number(cfgEndpoint.points[0].scale_factor), 0.1);

        const upToDate = await app.inject({
            method: 'GET',
            url: '/api/iot/agent/config?known_version=6',
            headers: { authorization: `Bearer ${gatewayToken}` },
        });
        assert.equal(upToDate.statusCode, 200, upToDate.body);
        assert.equal(upToDate.json().data.up_to_date, true);

        const ack = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/config/ack',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: { config_version: 6, status: 'applied' },
        });
        assert.equal(ack.statusCode, 200, ack.body);
        assert.equal(ack.json().data.last_sync_status, 'applied');
        assert.equal(ack.json().data.applied_config_version, 6);

        const gatewayList = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/gateways`,
            tenantToken,
        );
        const listedGateway = gatewayList
            .json()
            .data.items.find((item) => item.id === gatewayId);
        assert.equal(listedGateway.applied_config_version, 6);
        assert.equal(listedGateway.last_sync_status, 'applied');
        assert.equal(listedGateway.registered, true);
        assert.equal(listedGateway.online, true);

        const endpointStatus = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/endpoint-status',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: {
                statuses: [
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 's7_1',
                        status: 'offline',
                        error: 'ECONNREFUSED: connect ECONNREFUSED 127.0.0.1:102',
                    },
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 'mb_1',
                        status: 'online',
                        latency_ms: 2,
                    },
                ],
            },
        });
        assert.equal(endpointStatus.statusCode, 200, endpointStatus.body);
        assert.equal(endpointStatus.json().data.updated, 2);

        const detailAfterStatus = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}`,
            tenantToken,
        );
        const s7Status = detailAfterStatus
            .json()
            .data.device.endpoints.find((item) => item.code === 's7_1');
        const mbStatus = detailAfterStatus
            .json()
            .data.device.endpoints.find((item) => item.code === 'mb_1');
        assert.equal(s7Status.runtime_status, 'offline');
        assert.match(s7Status.last_status_error, /ECONNREFUSED/);
        assert.equal(mbStatus.runtime_status, 'online');
        assert.equal(mbStatus.last_status_latency_ms, 2);

        const valuesAfterStatus = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/values?limit=500&offset=0`,
            tenantToken,
        );
        assert.equal(
            valuesAfterStatus
                .json()
                .data.items.find((item) => item.point_id === s7PointId).endpoint_status,
            'offline',
        );

        const batchId = `batch-${suffix}`;
        const telemetry = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/telemetry',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: {
                batch_id: batchId,
                items: [
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 's7_1',
                        point_code: 'temp_01',
                        value: 36.5,
                        quality: 'good',
                        collected_at: '2026-12-16T10:00:00.000Z',
                    },
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 'mb_1',
                        point_code: 'vol_01',
                        value: 220.5,
                        quality: 'good',
                        collected_at: '2026-12-16T10:00:00.000Z',
                    },
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 'mb_1',
                        point_code: 'missing',
                        value: 1,
                    },
                ],
            },
        });
        assert.equal(telemetry.statusCode, 200, telemetry.body);
        assert.equal(telemetry.json().data.accepted, 2);
        assert.equal(telemetry.json().data.skipped, 1);

        const duplicate = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/telemetry',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: {
                batch_id: batchId,
                items: [
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 's7_1',
                        point_code: 'temp_01',
                        value: 99,
                    },
                ],
            },
        });
        assert.equal(duplicate.statusCode, 200, duplicate.body);
        assert.equal(duplicate.json().data.duplicate, true);

        const older = await app.inject({
            method: 'POST',
            url: '/api/iot/agent/telemetry',
            headers: { authorization: `Bearer ${gatewayToken}` },
            payload: {
                batch_id: `batch-old-${suffix}`,
                items: [
                    {
                        device_code: `dev_${suffix}`,
                        endpoint_code: 's7_1',
                        point_code: 'temp_01',
                        value: 1,
                        collected_at: '2026-12-16T09:00:00.000Z',
                    },
                ],
            },
        });
        assert.equal(older.statusCode, 200, older.body);

        const values = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/values?limit=500&offset=0`,
            tenantToken,
        );
        assert.equal(values.statusCode, 200, values.body);
        const valueItems = values.json().data.items;
        const s7Value = valueItems.find((item) => item.point_id === s7PointId);
        const mbValue = valueItems.find((item) => item.point_id === modbusPointId);
        assert.equal(s7Value.value, 36.5);
        assert.equal(s7Value.unit, '°C');
        assert.equal(s7Value.quality, 'good');
        assert.equal(mbValue.value, 220.5);
        assert.equal(mbValue.unit, 'V');

        const platformList = await call(
            'GET',
            `/api/platform/iot/gateways?keyword=gw_${suffix}`,
            platformToken,
        );
        assert.equal(platformList.statusCode, 200, platformList.body);
        const platformGateway = platformList
            .json()
            .data.items.find((item) => item.id === gatewayId);
        assert.ok(platformGateway);
        assert.equal(platformGateway.tenant_code, 'dev-tenant');
        assert.equal(platformGateway.device_count, 1);
        assert.equal(platformGateway.endpoint_count, 2);
        assert.equal(platformGateway.point_count, 2);

        // 订阅权益门槛：暂停 IoT 订阅后菜单隐藏、权限列表不返回、业务接口返回 FEATURE_NOT_ENABLED。
        const subscriptionRow = await client.query(
            `SELECT s.id, s.status
             FROM billing.subscriptions AS s
             JOIN product.products AS p ON p.id = s.product_id
             WHERE s.tenant_id = $1 AND p.code = 'iot'`,
            [tid],
        );
        assert.equal(subscriptionRow.rowCount, 1, 'dev-tenant 缺少 IoT 订阅，请先执行开发种子或平台开通');
        const iotSubscriptionId = subscriptionRow.rows[0].id;
        const originalSubscriptionStatus = subscriptionRow.rows[0].status;
        try {
            await client.query('UPDATE billing.subscriptions SET status = $2 WHERE id = $1', [
                iotSubscriptionId,
                'suspended',
            ]);
            const denied = await call(
                'GET',
                `/api/tenant/tenants/${tid}/iot/gateways`,
                tenantToken,
            );
            assert.equal(denied.statusCode, 403, denied.body);
            assert.equal(denied.json().code, 'FEATURE_NOT_ENABLED');

            const menusWhileSuspended = await call(
                'GET',
                `/api/tenant/tenants/${tid}/me/menus`,
                tenantToken,
            );
            const suspendedMenuCodes = [];
            const collectSuspended = (nodes) => {
                for (const node of nodes ?? []) {
                    suspendedMenuCodes.push(node.code);
                    collectSuspended(node.children);
                }
            };
            collectSuspended(menusWhileSuspended.json().data.menu_tree);
            assert.ok(!suspendedMenuCodes.includes('tenant.iot'));
            assert.ok(!suspendedMenuCodes.includes('tenant.iot.gateways'));

            const permissionsWhileSuspended = await call(
                'GET',
                `/api/tenant/tenants/${tid}/me/permissions`,
                tenantToken,
            );
            assert.ok(
                !permissionsWhileSuspended.json().data.permissions.includes('tenant:iot:view'),
            );

            const tagsDenied = await call(
                'GET',
                `/api/tenant/tenants/${tid}/iot/tags`,
                tenantToken,
            );
            assert.equal(tagsDenied.statusCode, 403, tagsDenied.body);
            assert.equal(tagsDenied.json().code, 'FEATURE_NOT_ENABLED');

            const agentDenied = await app.inject({
                method: 'GET',
                url: '/api/iot/agent/config?known_version=0',
                headers: { authorization: `Bearer ${gatewayToken}` },
            });
            assert.equal(agentDenied.statusCode, 403, agentDenied.body);
            assert.equal(agentDenied.json().code, 'FEATURE_NOT_ENABLED');

            const endpointStatusDenied = await app.inject({
                method: 'POST',
                url: '/api/iot/agent/endpoint-status',
                headers: { authorization: `Bearer ${gatewayToken}` },
                payload: {
                    statuses: [
                        {
                            device_code: `dev_${suffix}`,
                            endpoint_code: 's7_1',
                            status: 'offline',
                        },
                    ],
                },
            });
            assert.equal(endpointStatusDenied.statusCode, 403, endpointStatusDenied.body);
            assert.equal(endpointStatusDenied.json().code, 'FEATURE_NOT_ENABLED');
        } finally {
            await client.query('UPDATE billing.subscriptions SET status = $2 WHERE id = $1', [
                iotSubscriptionId,
                originalSubscriptionStatus,
            ]);
        }

        const restoredMenus = await call(
            'GET',
            `/api/tenant/tenants/${tid}/me/menus`,
            tenantToken,
        );
        const restoredMenuCodes = [];
        const collectRestored = (nodes) => {
            for (const node of nodes ?? []) {
                restoredMenuCodes.push(node.code);
                collectRestored(node.children);
            }
        };
        collectRestored(restoredMenus.json().data.menu_tree);
        assert.ok(restoredMenuCodes.includes('tenant.iot'));
        assert.ok(restoredMenuCodes.includes('tenant.iot.gateways'));

        const memberToken = await login(app, 'devmember', 'tenant');
        const forbidden = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/gateways`,
            memberToken,
        );
        assert.equal(forbidden.statusCode, 403, forbidden.body);
        assert.equal(forbidden.json().code, 'PERMISSION_DENIED');

        const deleteDevice = await call(
            'DELETE',
            `/api/tenant/tenants/${tid}/iot/devices/${deviceId}?version=1`,
            tenantToken,
        );
        assert.equal(deleteDevice.statusCode, 200, deleteDevice.body);
        assert.equal(deleteDevice.json().data.desired_config_version, 7);
        deviceId = null;

        const currentGateway = await call(
            'GET',
            `/api/tenant/tenants/${tid}/iot/gateways`,
            tenantToken,
        );
        const gwVersion = currentGateway
            .json()
            .data.items.find((item) => item.id === gatewayId).version;
        const deleteGateway = await call(
            'DELETE',
            `/api/tenant/tenants/${tid}/iot/gateways/${gatewayId}?version=${gwVersion}`,
            tenantToken,
        );
        assert.equal(deleteGateway.statusCode, 200, deleteGateway.body);
        gatewayId = null;
    } finally {
        if (gatewayId) {
            await client.query('DELETE FROM iot.devices WHERE gateway_id = $1', [gatewayId]);
            await client.query('DELETE FROM iot.gateways WHERE id = $1', [gatewayId]);
        }
        await client.end();
        await app.close();
    }
});
