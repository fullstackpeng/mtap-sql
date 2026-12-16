import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

export const DEFAULT_AGENT_CONFIG = {
    cloudUrl: 'http://127.0.0.1:3000',
    enrollmentCode: '',
    gatewayToken: '',
    nodeRedUrl: 'http://127.0.0.1:1880',
    nodeRedAdminToken: '',
    ingestHost: '127.0.0.1',
    ingestPort: 1881,
    pollIntervalMs: 15000,
    telemetryFlushIntervalMs: 1000,
    statusProbeIntervalMs: 10000,
    statusProbeTimeoutMs: 2000,
    httpTimeoutMs: 10000,
    stateDir: './.agent-state',
    managedFlowPrefix: '[MTAP]',
};

function positiveInt(value, fallback, name) {
    const parsed = Number.parseInt(value, 10);
    if (!Number.isInteger(parsed) || parsed <= 0) {
        if (value === undefined || value === null || value === '') return fallback;
        throw new Error(`配置项 ${name} 必须为正整数`);
    }
    return parsed;
}

function parseConfigArg(argv) {
    for (let index = 0; index < argv.length; index += 1) {
        const arg = argv[index];
        if (arg === '--config' && argv[index + 1]) return argv[index + 1];
        if (arg.startsWith('--config=')) return arg.slice('--config='.length);
    }
    return null;
}

export function loadAgentConfig({ argv = process.argv.slice(2), env = process.env, cwd = process.cwd() } = {}) {
    const explicitPath = parseConfigArg(argv) ?? env.AGENT_CONFIG ?? null;
    const configPath = explicitPath
        ? path.resolve(cwd, explicitPath)
        : path.resolve(cwd, 'agent.config.json');
    let fileConfig = {};
    if (explicitPath && !existsSync(configPath)) {
        throw new Error(`Agent 配置文件不存在: ${configPath}`);
    }
    if (existsSync(configPath)) {
        try {
            fileConfig = JSON.parse(readFileSync(configPath, 'utf8'));
        } catch (error) {
            throw new Error(`Agent 配置文件解析失败: ${error.message}`);
        }
    }

    const envOverrides = {
        cloudUrl: env.AGENT_CLOUD_URL,
        enrollmentCode: env.AGENT_ENROLLMENT_CODE,
        gatewayToken: env.AGENT_GATEWAY_TOKEN,
        nodeRedUrl: env.AGENT_NODE_RED_URL,
        nodeRedAdminToken: env.AGENT_NODE_RED_ADMIN_TOKEN,
        ingestHost: env.AGENT_INGEST_HOST,
        ingestPort: env.AGENT_INGEST_PORT,
        pollIntervalMs: env.AGENT_POLL_INTERVAL_MS,
        telemetryFlushIntervalMs: env.AGENT_TELEMETRY_FLUSH_MS,
        statusProbeIntervalMs: env.AGENT_STATUS_PROBE_INTERVAL_MS,
        statusProbeTimeoutMs: env.AGENT_STATUS_PROBE_TIMEOUT_MS,
        httpTimeoutMs: env.AGENT_HTTP_TIMEOUT_MS,
        stateDir: env.AGENT_STATE_DIR,
        managedFlowPrefix: env.AGENT_MANAGED_FLOW_PREFIX,
    };
    const merged = { ...DEFAULT_AGENT_CONFIG, ...fileConfig };
    for (const [key, value] of Object.entries(envOverrides)) {
        if (value !== undefined && value !== '') merged[key] = value;
    }

    const cloudUrl = String(merged.cloudUrl ?? '').trim().replace(/\/+$/, '');
    if (!/^https?:\/\//i.test(cloudUrl)) {
        throw new Error('配置项 cloudUrl 必须以 http:// 或 https:// 开头');
    }
    const nodeRedUrl = String(merged.nodeRedUrl ?? '').trim().replace(/\/+$/, '');
    if (!/^https?:\/\//i.test(nodeRedUrl)) {
        throw new Error('配置项 nodeRedUrl 必须以 http:// 或 https:// 开头');
    }

    const baseDir = explicitPath ? path.dirname(configPath) : cwd;
    const stateDirRaw = String(merged.stateDir || '.agent-state');
    const stateDir = path.isAbsolute(stateDirRaw)
        ? stateDirRaw
        : path.resolve(baseDir, stateDirRaw);

    return {
        configPath: existsSync(configPath) ? configPath : null,
        cloudUrl,
        enrollmentCode: String(merged.enrollmentCode ?? '').trim(),
        gatewayToken: String(merged.gatewayToken ?? '').trim(),
        nodeRedUrl,
        nodeRedAdminToken: String(merged.nodeRedAdminToken ?? '').trim(),
        ingestHost: String(merged.ingestHost ?? '127.0.0.1').trim() || '127.0.0.1',
        ingestPort: positiveInt(merged.ingestPort, 1881, 'ingestPort'),
        pollIntervalMs: positiveInt(merged.pollIntervalMs, 15000, 'pollIntervalMs'),
        telemetryFlushIntervalMs: positiveInt(
            merged.telemetryFlushIntervalMs,
            1000,
            'telemetryFlushIntervalMs',
        ),
        statusProbeIntervalMs: positiveInt(
            merged.statusProbeIntervalMs,
            10000,
            'statusProbeIntervalMs',
        ),
        statusProbeTimeoutMs: positiveInt(
            merged.statusProbeTimeoutMs,
            2000,
            'statusProbeTimeoutMs',
        ),
        httpTimeoutMs: positiveInt(merged.httpTimeoutMs, 10000, 'httpTimeoutMs'),
        stateDir,
        managedFlowPrefix: String(merged.managedFlowPrefix ?? '[MTAP]').trim() || '[MTAP]',
    };
}
