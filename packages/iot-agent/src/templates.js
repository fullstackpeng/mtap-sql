import { createHash } from 'node:crypto';

function nodeId(gatewayCode, flowKey, suffix) {
    return createHash('sha256')
        .update(`${gatewayCode}|${flowKey}|${suffix}`)
        .digest('hex')
        .slice(0, 16);
}

export function flowKeyFor(deviceCode, endpointCode) {
    return `${deviceCode}/${endpointCode}`;
}

export function buildFlowLabel(prefix, gatewayCode, flowKey) {
    return `${prefix}[${gatewayCode}][${flowKey}]`;
}

export function isManagedFlowLabel(label, prefix, gatewayCode) {
    return typeof label === 'string' && label.startsWith(`${prefix}[${gatewayCode}][`);
}

export function mapRegisterType(registerType) {
    switch (registerType) {
        case 'holding_register':
            return 'HoldingRegister';
        case 'input_register':
            return 'InputRegister';
        case 'coil':
            return 'Coil';
        case 'discrete_input':
            return 'Input';
        default:
            return 'HoldingRegister';
    }
}

export function effectiveQuantity(point) {
    if (Number.isInteger(point.quantity) && point.quantity > 0) return point.quantity;
    if (point.data_type === 'int32' || point.data_type === 'uint32' || point.data_type === 'float32') {
        return 2;
    }
    return 1;
}

export function effectiveInterval(point, endpoint) {
    const value = point.sample_interval_ms ?? endpoint.poll_interval_ms ?? 1000;
    const numeric = Number(value);
    if (!Number.isFinite(numeric) || numeric < 100) return 1000;
    return Math.round(numeric);
}

// 该函数会被序列化写入 Node-RED function 节点，不能引用模块作用域变量。
export function decodeModbusValue(dataType, byteOrder, payload) {
    let raw = payload;
    if (
        raw &&
        !Array.isArray(raw) &&
        typeof raw === 'object' &&
        Array.isArray(raw.data)
    ) {
        raw = raw.data;
    }
    if (dataType === 'bool') {
        const first = Array.isArray(raw) ? raw[0] : raw;
        return typeof first === 'boolean' ? first : Boolean(first);
    }
    if (!Array.isArray(raw)) raw = [raw];
    const n0 = Number(raw[0]);
    if (!Number.isFinite(n0)) return null;
    const r0 = n0 & 0xffff;
    if (dataType === 'uint16') return r0;
    if (dataType === 'int16') return r0 & 0x8000 ? r0 - 0x10000 : r0;
    if (raw.length < 2) return null;
    const n1 = Number(raw[1]);
    if (!Number.isFinite(n1)) return null;
    const r1 = n1 & 0xffff;
    let bytes = [(r0 >> 8) & 255, r0 & 255, (r1 >> 8) & 255, r1 & 255];
    if (byteOrder === 'big_endian_byte_swap') {
        bytes = [bytes[1], bytes[0], bytes[3], bytes[2]];
    } else if (byteOrder === 'little_endian') {
        bytes = [bytes[3], bytes[2], bytes[1], bytes[0]];
    } else if (byteOrder === 'little_endian_byte_swap') {
        bytes = [bytes[2], bytes[3], bytes[0], bytes[1]];
    }
    const view = new DataView(Uint8Array.from(bytes).buffer);
    if (dataType === 'float32') return view.getFloat32(0, false);
    const unsigned = view.getUint32(0, false);
    if (dataType === 'int32') {
        return unsigned >= 0x80000000 ? unsigned - 0x100000000 : unsigned;
    }
    return unsigned;
}

function buildS7FunctionCode({ deviceCode, endpointCode, points }) {
    const metadata = points.map((point) => ({
        code: point.code,
        scaleFactor: Number(point.scale_factor ?? 1),
    }));
    return [
        `const deviceCode = ${JSON.stringify(deviceCode)};`,
        `const endpointCode = ${JSON.stringify(endpointCode)};`,
        `const points = ${JSON.stringify(metadata)};`,
        'const input = msg.payload && typeof msg.payload === "object" ? msg.payload : {};',
        'const items = [];',
        'for (const p of points) {',
        '    if (!Object.prototype.hasOwnProperty.call(input, p.code)) continue;',
        '    const raw = input[p.code];',
        '    if (raw === null || raw === undefined) continue;',
        '    let value = raw;',
        '    if (typeof value === "number" && Number.isFinite(p.scaleFactor)) value = value * p.scaleFactor;',
        '    items.push({ device_code: deviceCode, endpoint_code: endpointCode, point_code: p.code, value, quality: "good", collected_at: new Date().toISOString() });',
        '}',
        'if (!items.length) return null;',
        'msg.payload = { items };',
        'return msg;',
    ].join('\n');
}

function buildModbusFunctionCode({ deviceCode, endpointCode, points }) {
    const metadata = {};
    for (const point of points) {
        metadata[point.code] = {
            code: point.code,
            dataType: point.data_type || 'float32',
            byteOrder: point.byte_order || 'big_endian',
            scaleFactor: Number(point.scale_factor ?? 1),
        };
    }
    return [
        `const decodeModbusValue = ${decodeModbusValue.toString()};`,
        `const deviceCode = ${JSON.stringify(deviceCode)};`,
        `const endpointCode = ${JSON.stringify(endpointCode)};`,
        `const points = ${JSON.stringify(metadata)};`,
        'const point = points[msg.topic];',
        'if (!point) return null;',
        'let value = decodeModbusValue(point.dataType, point.byteOrder, msg.payload);',
        'if (value === null || value === undefined) return null;',
        'if (typeof value === "number" && !Number.isFinite(value)) return null;',
        'if (typeof value === "number" && Number.isFinite(point.scaleFactor)) value = value * point.scaleFactor;',
        'msg.payload = { items: [{ device_code: deviceCode, endpoint_code: endpointCode, point_code: point.code, value, quality: "good", collected_at: new Date().toISOString() }] };',
        'return msg;',
    ].join('\n');
}

function buildHttpNode(id, ingestUrl, name) {
    return {
        id,
        type: 'http request',
        name: `${name} 上报`,
        method: 'POST',
        ret: 'txt',
        paytoqs: 'ignore',
        url: ingestUrl,
        tls: '',
        persist: false,
        proxy: '',
        insecureHTTPParser: false,
        authType: '',
        senderr: false,
        headers: [{ key: 'content-type', value: 'application/json' }],
        x: 640,
        y: 180,
        wires: [[]],
    };
}

export function buildEndpointFlow({
    gatewayCode,
    device,
    endpoint,
    ingestUrl,
    flowPrefix = '[MTAP]',
}) {
    if (!device || !endpoint) return null;
    const binding = endpoint.flow_binding;
    if (binding && binding.is_enabled === false) return null;
    const points = (endpoint.points ?? []).filter((point) => point.is_enabled !== false);
    if (!points.length) return null;

    const flowKey = binding?.flow_key || flowKeyFor(device.code, endpoint.code);
    const templateKey = binding?.template_key ||
        (endpoint.protocol === 's7' ? 's7_read' : 'modbus_tcp_read');
    const label = buildFlowLabel(flowPrefix, gatewayCode, flowKey);
    const fnId = nodeId(gatewayCode, flowKey, 'function');
    const httpId = nodeId(gatewayCode, flowKey, 'http');
    const configs = [];
    const nodes = [];

    if (endpoint.protocol === 's7') {
        const endpointId = nodeId(gatewayCode, flowKey, 's7-endpoint');
        const inId = nodeId(gatewayCode, flowKey, 's7-in');
        const params = endpoint.params ?? {};
        configs.push({
            id: endpointId,
            type: 's7 endpoint',
            transport: 'iso-on-tcp',
            address: endpoint.host,
            port: String(endpoint.port),
            rack: String(params.rack ?? 0),
            slot: String(params.slot ?? 1),
            localtsaphi: '01',
            localtsaplo: '00',
            remotetsaphi: '01',
            remotetsaplo: '00',
            connmode: 'rack-slot',
            adapter: '',
            busaddr: 2,
            cycletime: effectiveInterval({ sample_interval_ms: null }, endpoint),
            timeout: endpoint.timeout_ms ?? 2000,
            name: `${gatewayCode}/${flowKey}`,
            vartable: points.map((point) => ({
                addr: point.address,
                name: point.code,
            })),
        });
        nodes.push({
            id: inId,
            type: 's7 in',
            name: `${device.name} / ${endpoint.name}`,
            endpoint: endpointId,
            mode: 'all',
            variable: '',
            diff: false,
            x: 240,
            y: 180,
            wires: [[fnId]],
        });
        nodes.push({
            id: fnId,
            type: 'function',
            name: '整理采集数据',
            func: buildS7FunctionCode({
                deviceCode: device.code,
                endpointCode: endpoint.code,
                points,
            }),
            outputs: 1,
            timeout: 0,
            noerr: 0,
            initialize: '',
            finalize: '',
            libs: [],
            x: 440,
            y: 180,
            wires: [[httpId]],
        });
    } else if (endpoint.protocol === 'modbus_tcp') {
        const clientId = nodeId(gatewayCode, flowKey, 'modbus-client');
        const params = endpoint.params ?? {};
        configs.push({
            id: clientId,
            type: 'modbus-client',
            name: `${gatewayCode}/${flowKey} TCP`,
            clienttype: 'tcp',
            bufferCommands: true,
            stateLogEnabled: false,
            queueLogEnabled: false,
            failureLogEnabled: false,
            tcpHost: endpoint.host,
            tcpPort: endpoint.port,
            tcpType: 'DEFAULT',
            serialPort: '/dev/ttyUSB',
            serialType: 'RTU-BUFFERD',
            serialBaudrate: 9600,
            serialDatabits: 8,
            serialStopbits: 1,
            serialParity: 'none',
            serialConnectionDelay: 100,
            serialAsciiResponseStartDelimiter: '0x3A',
            unit_id: Number(params.unit_id ?? 1),
            commandDelay: Number(params.command_delay ?? 1),
            clientTimeout: endpoint.timeout_ms ?? 2000,
            reconnectOnTimeout: true,
            reconnectTimeout: 2000,
            parallelUnitIdsAllowed: true,
            showErrors: false,
            showWarnings: true,
            showLogs: false,
        });
        points.forEach((point, index) => {
            const readId = nodeId(gatewayCode, flowKey, `read-${point.code}`);
            nodes.push({
                id: readId,
                type: 'modbus-read',
                name: `${point.name || point.code}`,
                topic: point.code,
                showStatusActivities: false,
                logIOActivities: false,
                showErrors: false,
                showWarnings: true,
                unitid: String(params.unit_id ?? 1),
                dataType: mapRegisterType(point.register_type),
                adr: String(point.address),
                quantity: String(effectiveQuantity(point)),
                rate: String(effectiveInterval(point, endpoint)),
                rateUnit: 'ms',
                delayOnStart: false,
                enableDeformedMessages: false,
                startDelayTime: '',
                server: clientId,
                useIOFile: false,
                ioFile: '',
                useIOForPayload: false,
                emptyMsgOnFail: false,
                x: 220,
                y: 100 + index * 80,
                wires: [[fnId], []],
            });
        });
        nodes.push({
            id: fnId,
            type: 'function',
            name: '整理采集数据',
            func: buildModbusFunctionCode({
                deviceCode: device.code,
                endpointCode: endpoint.code,
                points,
            }),
            outputs: 1,
            timeout: 0,
            noerr: 0,
            initialize: '',
            finalize: '',
            libs: [],
            x: 450,
            y: 180,
            wires: [[httpId]],
        });
    } else {
        return null;
    }

    nodes.push(buildHttpNode(httpId, ingestUrl, `${device.code}/${endpoint.code}`));
    return {
        flowKey,
        templateKey,
        label,
        nodes,
        configs,
    };
}
