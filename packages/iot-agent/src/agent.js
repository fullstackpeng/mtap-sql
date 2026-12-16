import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { CloudClient, CloudError } from './cloud.js';
import { LocalStateStore } from './state.js';
import { NodeRedClient } from './node-red.js';
import { TelemetryManager } from './telemetry.js';
import { LocalIngestServer } from './ingest-server.js';
import { probeTcp } from './probe.js';
import {
    buildEndpointFlow,
    isManagedFlowLabel,
} from './templates.js';

const agentDir = path.dirname(fileURLToPath(import.meta.url));
const packageJson = JSON.parse(
    readFileSync(path.resolve(agentDir, '../package.json'), 'utf8'),
);
export const AGENT_VERSION = packageJson.version ?? '0.1.0';

function ingestUrlFor(config) {
    let host = config.ingestHost;
    if (host === '0.0.0.0' || host === '::') host = '127.0.0.1';
    return `http://${host}:${config.ingestPort}/ingest`;
}

export class IotAgent {
    constructor({ config, logger = console }) {
        this.config = config;
        this.logger = logger;
        this.cloud = new CloudClient({
            cloudUrl: config.cloudUrl,
            timeoutMs: config.httpTimeoutMs,
        });
        this.nodeRed = new NodeRedClient({
            nodeRedUrl: config.nodeRedUrl,
            adminToken: config.nodeRedAdminToken,
            timeoutMs: config.httpTimeoutMs,
        });
        this.store = new LocalStateStore(config.stateDir);
        this.state = this.store.loadState();
        if (!Array.isArray(this.state.endpointTargets)) {
            this.state.endpointTargets = [];
            if ((this.state.appliedConfigVersion ?? 0) > 0) {
                // 旧状态缺少探测目标，强制重新拉取一次配置。
                this.state.appliedConfigVersion = 0;
            }
            this.store.saveState(this.state);
        }
        this.lastProbeAt = 0;
        this.telemetry = new TelemetryManager({
            cloud: this.cloud,
            store: this.store,
            flushIntervalMs: config.telemetryFlushIntervalMs,
            logger,
        });
        this.ingestServer = new LocalIngestServer({
            host: config.ingestHost,
            port: config.ingestPort,
            logger,
            onItems: (items) => this.telemetry.addItems(items),
        });
        this.running = false;
        this.timer = null;
        this.ticking = false;
    }

    async ensureRegistered() {
        if (this.state.gatewayToken) {
            this.cloud.token = this.state.gatewayToken;
            return;
        }
        if (this.config.gatewayToken) {
            this.state.gatewayToken = this.config.gatewayToken;
            this.store.saveState(this.state);
            this.cloud.token = this.state.gatewayToken;
            return;
        }
        if (!this.config.enrollmentCode) {
            throw new Error('缺少网关 Token 或注册码，请在配置文件中提供 enrollmentCode 或 gatewayToken');
        }
        const result = await this.cloud.register({
            enrollment_code: this.config.enrollmentCode,
            agent_version: AGENT_VERSION,
        });
        if (!result?.ok || !result.gateway_token) {
            throw new Error('网关注册失败：未返回有效 Token');
        }
        this.state.gatewayId = result.gateway_id;
        this.state.gatewayCode = result.gateway_code;
        this.state.gatewayToken = result.gateway_token;
        this.state.appliedConfigVersion = 0;
        this.state.managedFlows = {};
        this.store.saveState(this.state);
        this.cloud.token = this.state.gatewayToken;
        this.logger.log(
            `[agent] registered gateway ${result.gateway_code} (${result.gateway_id})`,
        );
    }

    async heartbeat() {
        const health = await this.nodeRed.health();
        try {
            const result = await this.cloud.heartbeat({
                agent_version: AGENT_VERSION,
                node_red_version: health.version,
                node_red_status: health.online ? 'online' : 'offline',
            });
            if (result?.ok) {
                if (result.gateway_code && result.gateway_code !== this.state.gatewayCode) {
                    this.state.gatewayCode = result.gateway_code;
                    this.store.saveState(this.state);
                }
                return result;
            }
        } catch (error) {
            if (error instanceof CloudError && error.status === 401) {
                throw new Error('网关 Token 无效或已吊销');
            }
            this.logger.warn(`[agent] heartbeat failed: ${error.message}`);
        }
        return null;
    }

    async applyConfig(configPayload) {
        const gateway = configPayload.gateway ?? {};
        const gatewayCode = gateway.code ?? this.state.gatewayCode;
        if (!gatewayCode) throw new Error('缺少网关编码，无法生成受管流程');
        const config = configPayload.config ?? {};
        const prefix = this.config.managedFlowPrefix;
        const ingestUrl = ingestUrlFor(this.config);

        const desired = new Map();
        const endpointTargets = [];
        const gatewayEnabled = config?.gateway?.is_enabled !== false && gateway.is_enabled !== false;
        for (const device of config.devices ?? []) {
            for (const endpoint of device.endpoints ?? []) {
                const enabled = gatewayEnabled
                    && device.is_enabled !== false
                    && endpoint.is_enabled !== false;
                endpointTargets.push({
                    device_code: device.code,
                    endpoint_code: endpoint.code,
                    host: endpoint.host,
                    port: endpoint.port,
                    enabled,
                });
                if (!enabled) continue;
                const flow = buildEndpointFlow({
                    gatewayCode,
                    device,
                    endpoint,
                    ingestUrl,
                    flowPrefix: prefix,
                });
                if (flow) desired.set(flow.flowKey, flow);
            }
        }

        const flows = await this.nodeRed.getFlows();
        const existing = new Map();
        for (const node of flows) {
            if (node.type !== 'tab') continue;
            if (!isManagedFlowLabel(node.label, prefix, gatewayCode)) continue;
            existing.set(node.label, node.id);
        }

        const nextManaged = {};
        const desiredLabels = new Set();
        let created = 0;
        let updated = 0;
        let removed = 0;
        for (const [flowKey, flow] of desired) {
            desiredLabels.add(flow.label);
            const existingId = existing.get(flow.label);
            let flowId = existingId;
            if (existingId) {
                await this.nodeRed.updateFlow(existingId, flow);
                updated += 1;
            } else {
                flowId = await this.nodeRed.addFlow(flow);
                if (!flowId) throw new Error(`Node-RED 未返回受管流程 ID: ${flow.label}`);
                created += 1;
            }
            nextManaged[flowKey] = { flowId, label: flow.label };
        }
        for (const [label, flowId] of existing) {
            if (desiredLabels.has(label)) continue;
            await this.nodeRed.deleteFlow(flowId);
            removed += 1;
        }
        this.state.gatewayCode = gatewayCode;
        this.state.managedFlows = nextManaged;
        this.state.endpointTargets = endpointTargets;
        this.store.saveState(this.state);
        this.lastProbeAt = 0;
        this.logger.log(
            `[agent] config applied: created=${created} updated=${updated} removed=${removed}`,
        );
        return { created, updated, removed };
    }

    async probeEndpoints() {
        if (Date.now() - this.lastProbeAt < this.config.statusProbeIntervalMs) return;
        const targets = this.state.endpointTargets ?? [];
        if (!targets.length) return;
        this.lastProbeAt = Date.now();
        const statuses = await Promise.all(
            targets.map(async (target) => {
                if (!target.enabled) {
                    return {
                        device_code: target.device_code,
                        endpoint_code: target.endpoint_code,
                        status: 'unknown',
                        latency_ms: null,
                        error: null,
                    };
                }
                const result = await probeTcp(
                    target.host,
                    target.port,
                    this.config.statusProbeTimeoutMs,
                );
                return {
                    device_code: target.device_code,
                    endpoint_code: target.endpoint_code,
                    status: result.status,
                    latency_ms: result.latencyMs,
                    error: result.error ? result.error.slice(0, 500) : null,
                };
            }),
        );
        try {
            const result = await this.cloud.postEndpointStatus({ statuses });
            if (!result?.ok) {
                this.logger.warn('[agent] endpoint status response invalid');
            }
        } catch (error) {
            this.logger.warn(`[agent] endpoint status report failed: ${error.message}`);
        }
    }

    async syncConfig() {
        const result = await this.cloud.getConfig(this.state.appliedConfigVersion ?? 0);
        if (!result?.ok) throw new Error(result?.error ?? '拉取配置失败');
        if (result.up_to_date) return;
        const version = result.config_version ?? result.desired_config_version;
        if (!version) return;
        try {
            await this.applyConfig(result);
        } catch (error) {
            const message = error?.message ?? '配置应用失败';
            this.logger.error(`[agent] apply config ${version} failed: ${message}`);
            try {
                await this.cloud.ackConfig({
                    config_version: version,
                    status: 'failed',
                    error: message.slice(0, 500),
                });
            } catch (ackError) {
                this.logger.warn(`[agent] ack failed: ${ackError.message}`);
            }
            return;
        }
        try {
            const ackResult = await this.cloud.ackConfig({
                config_version: version,
                status: 'applied',
            });
            if (ackResult?.ok) {
                this.state.appliedConfigVersion = version;
                this.store.saveState(this.state);
                this.logger.log(`[agent] config version ${version} applied and acknowledged`);
            }
        } catch (error) {
            this.logger.warn(`[agent] ack config ${version} failed: ${error.message}`);
        }
    }

    async tick() {
        if (this.ticking) return;
        this.ticking = true;
        try {
            await this.heartbeat();
            await this.syncConfig();
            await this.probeEndpoints();
            await this.telemetry.flush();
        } catch (error) {
            this.logger.error(`[agent] tick failed: ${error.message}`);
        } finally {
            this.ticking = false;
        }
    }

    scheduleNext() {
        if (!this.running) return;
        this.timer = setTimeout(async () => {
            this.timer = null;
            await this.tick();
            this.scheduleNext();
        }, this.config.pollIntervalMs);
    }

    async start() {
        if (this.running) return;
        await this.ensureRegistered();
        await this.ingestServer.start();
        this.telemetry.start();
        this.running = true;
        this.logger.log(
            `[agent] started gateway=${this.state.gatewayCode ?? 'unknown'} cloud=${this.config.cloudUrl} node-red=${this.config.nodeRedUrl}`,
        );
        await this.tick();
        this.scheduleNext();
    }

    async stop() {
        this.running = false;
        if (this.timer) {
            clearTimeout(this.timer);
            this.timer = null;
        }
        await this.ingestServer.stop();
        await this.telemetry.stop();
        this.logger.log('[agent] stopped');
    }
}
