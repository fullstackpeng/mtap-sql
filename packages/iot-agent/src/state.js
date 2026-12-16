import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import path from 'node:path';

function emptyState() {
    return {
        gatewayId: null,
        gatewayCode: null,
        gatewayToken: null,
        appliedConfigVersion: 0,
        managedFlows: {},
        endpointTargets: [],
    };
}

function atomicWriteJson(filePath, data) {
    const tmpPath = `${filePath}.tmp-${process.pid}`;
    writeFileSync(tmpPath, JSON.stringify(data, null, 2), 'utf8');
    renameSync(tmpPath, filePath);
}

function readJson(filePath, fallback) {
    if (!existsSync(filePath)) return fallback;
    try {
        return JSON.parse(readFileSync(filePath, 'utf8'));
    } catch {
        return fallback;
    }
}

export class LocalStateStore {
    constructor(stateDir) {
        this.stateDir = stateDir;
        this.statePath = path.join(stateDir, 'state.json');
        this.queuePath = path.join(stateDir, 'telemetry-queue.json');
        mkdirSync(stateDir, { recursive: true });
    }

    loadState() {
        const data = readJson(this.statePath, {});
        const hasTargets = Array.isArray(data.endpointTargets);
        return {
            ...emptyState(),
            ...data,
            managedFlows: data.managedFlows && typeof data.managedFlows === 'object'
                ? data.managedFlows
                : {},
            // 旧版本状态文件没有该字段：保留 null 让 Agent 重新拉取一次配置以生成探测目标。
            endpointTargets: hasTargets ? data.endpointTargets : null,
        };
    }

    saveState(state) {
        atomicWriteJson(this.statePath, state);
    }

    loadQueue() {
        const data = readJson(this.queuePath, []);
        return Array.isArray(data) ? data : [];
    }

    saveQueue(queue) {
        atomicWriteJson(this.queuePath, Array.isArray(queue) ? queue : []);
    }
}
