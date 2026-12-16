import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
    buildEndpointFlow,
    decodeModbusValue,
    flowKeyFor,
    isManagedFlowLabel,
} from '../src/templates.js';
import { normalizeIngestPayload } from '../src/ingest-server.js';

const baseDevice = { code: 'dev-1', name: '设备1', is_enabled: true };

test('Modbus 解码：字节序与数据类型', () => {
    // 0x42F6 0xE979 -> 123.456
    assert.ok(Math.abs(decodeModbusValue('float32', 'big_endian', [0x42f6, 0xe979]) - 123.456) < 0.001);
    assert.ok(Math.abs(decodeModbusValue('float32', 'little_endian', [0x79e9, 0xf642]) - 123.456) < 0.001);
    assert.ok(
        Math.abs(decodeModbusValue('float32', 'little_endian_byte_swap', [0xe979, 0x42f6]) - 123.456) <
            0.001,
    );
    assert.ok(
        Math.abs(decodeModbusValue('float32', 'big_endian_byte_swap', [0xf642, 0x79e9]) - 123.456) <
            0.001,
    );
    assert.equal(decodeModbusValue('uint16', 'big_endian', [0xffff]), 65535);
    assert.equal(decodeModbusValue('int16', 'big_endian', [0xffff]), -1);
    assert.equal(decodeModbusValue('int32', 'big_endian', [0xffff, 0xffff]), -1);
    assert.equal(decodeModbusValue('uint32', 'big_endian', [0x0000, 0x002a]), 42);
    assert.equal(decodeModbusValue('bool', 'big_endian', [true]), true);
    assert.equal(decodeModbusValue('bool', 'big_endian', [false]), false);
});

test('S7 受管流程模板生成', () => {
    const flow = buildEndpointFlow({
        gatewayCode: 'gw-1',
        device: baseDevice,
        endpoint: {
            code: 's7-1',
            name: 'S7 端点',
            protocol: 's7',
            host: '127.0.0.1',
            port: 102,
            poll_interval_ms: 2000,
            timeout_ms: 2000,
            params: { rack: 0, slot: 1 },
            is_enabled: true,
            flow_binding: {
                flow_key: 'dev-1/s7-1',
                template_key: 's7_read',
                is_enabled: true,
            },
            points: [
                {
                    code: 'temp_01',
                    name: '温度',
                    address: 'DB1,REAL0',
                    data_type: 'float32',
                    scale_factor: 1.5,
                    is_enabled: true,
                },
            ],
        },
        ingestUrl: 'http://127.0.0.1:1881/ingest',
    });
    assert.ok(flow);
    assert.equal(flow.flowKey, flowKeyFor('dev-1', 's7-1'));
    assert.equal(flow.label, '[MTAP][gw-1][dev-1/s7-1]');
    assert.ok(isManagedFlowLabel(flow.label, '[MTAP]', 'gw-1'));
    assert.equal(flow.configs.length, 1);
    const endpointNode = flow.configs[0];
    assert.equal(endpointNode.type, 's7 endpoint');
    assert.equal(endpointNode.address, '127.0.0.1');
    assert.equal(endpointNode.port, '102');
    assert.deepEqual(endpointNode.vartable, [{ addr: 'DB1,REAL0', name: 'temp_01' }]);
    const s7In = flow.nodes.find((node) => node.type === 's7 in');
    const fn = flow.nodes.find((node) => node.type === 'function');
    const http = flow.nodes.find((node) => node.type === 'http request');
    assert.ok(s7In && fn && http);
    assert.equal(s7In.mode, 'all');
    assert.equal(s7In.diff, false);
    assert.equal(fn.func.includes('temp_01'), true);
    assert.equal(http.url, 'http://127.0.0.1:1881/ingest');
});

test('Modbus TCP 受管流程模板生成', () => {
    const flow = buildEndpointFlow({
        gatewayCode: 'gw-1',
        device: baseDevice,
        endpoint: {
            code: 'mb-1',
            name: 'Modbus 端点',
            protocol: 'modbus_tcp',
            host: '127.0.0.1',
            port: 502,
            poll_interval_ms: 1000,
            timeout_ms: 1000,
            params: { unit_id: 2 },
            is_enabled: true,
            flow_binding: {
                flow_key: 'dev-1/mb-1',
                template_key: 'modbus_tcp_read',
                is_enabled: true,
            },
            points: [
                {
                    code: 'vol_01',
                    name: '电压',
                    address: '0',
                    register_type: 'holding_register',
                    data_type: 'float32',
                    quantity: 2,
                    scale_factor: 0.1,
                    byte_order: 'little_endian_byte_swap',
                    sample_interval_ms: 500,
                    is_enabled: true,
                },
            ],
        },
        ingestUrl: 'http://127.0.0.1:1881/ingest',
    });
    assert.ok(flow);
    const client = flow.configs.find((node) => node.type === 'modbus-client');
    assert.equal(client.tcpHost, '127.0.0.1');
    assert.equal(client.tcpPort, 502);
    assert.equal(client.unit_id, 2);
    const read = flow.nodes.find((node) => node.type === 'modbus-read');
    assert.equal(read.topic, 'vol_01');
    assert.equal(read.dataType, 'HoldingRegister');
    assert.equal(read.unitid, '2');
    assert.equal(read.adr, '0');
    assert.equal(read.quantity, '2');
    assert.equal(read.rate, '500');
    assert.equal(read.wires[0].length, 1);
    const fn = flow.nodes.find((node) => node.type === 'function');
    assert.equal(fn.func.includes('little_endian_byte_swap'), true);
});

test('无启用数据点或绑定停用时不生成受管流程', () => {
    const base = {
        gatewayCode: 'gw-1',
        device: baseDevice,
        ingestUrl: 'http://127.0.0.1:1881/ingest',
    };
    assert.equal(
        buildEndpointFlow({
            ...base,
            endpoint: {
                code: 's7-1',
                protocol: 's7',
                host: '127.0.0.1',
                port: 102,
                params: {},
                points: [{ code: 'p1', address: 'DB1,REAL0', is_enabled: false }],
            },
        }),
        null,
    );
    assert.equal(
        buildEndpointFlow({
            ...base,
            endpoint: {
                code: 's7-1',
                protocol: 's7',
                host: '127.0.0.1',
                port: 102,
                params: {},
                flow_binding: { flow_key: 'dev-1/s7-1', is_enabled: false },
                points: [{ code: 'p1', address: 'DB1,REAL0', is_enabled: true }],
            },
        }),
        null,
    );
});

test('本地采集入参归一化', () => {
    const { items, rejected } = normalizeIngestPayload({
        items: [
            {
                device_code: 'dev-1',
                endpoint_code: 's7-1',
                point_code: 'temp_01',
                value: 36.5,
            },
            { device_code: 'dev-1', endpoint_code: 's7-1', point_code: 'bad', value: null },
            { device_code: 'dev-1' },
        ],
    });
    assert.equal(items.length, 1);
    assert.equal(rejected, 2);
    assert.equal(items[0].quality, 'good');
    assert.ok(items[0].collected_at);
});
