import { randomUUID } from 'node:crypto';
import { CloudError } from './cloud.js';

export class TelemetryManager {
    constructor({ cloud, store, flushIntervalMs = 1000, logger = console, maxBatchItems = 200 }) {
        this.cloud = cloud;
        this.store = store;
        this.flushIntervalMs = flushIntervalMs;
        this.logger = logger;
        this.maxBatchItems = maxBatchItems;
        this.queue = this.store.loadQueue();
        this.pending = [];
        this.timer = null;
        this.flushing = false;
    }

    addItems(items) {
        for (const item of items ?? []) {
            this.pending.push(item);
        }
        if (this.pending.length >= this.maxBatchItems) {
            this.createBatch();
        }
    }

    createBatch() {
        if (!this.pending.length) return;
        const chunks = [];
        while (this.pending.length) {
            chunks.push({
                batch_id: randomUUID(),
                items: this.pending.splice(0, this.maxBatchItems),
            });
        }
        this.queue.push(...chunks);
        this.store.saveQueue(this.queue);
    }

    start() {
        if (this.timer) return;
        this.timer = setInterval(() => {
            this.flush().catch((error) => {
                this.logger.warn(`[agent] telemetry flush failed: ${error.message}`);
            });
        }, this.flushIntervalMs);
        if (typeof this.timer.unref === 'function') this.timer.unref();
    }

    async flush() {
        if (this.flushing) return;
        this.createBatch();
        this.flushing = true;
        try {
            while (this.queue.length) {
                const batch = this.queue[0];
                try {
                    const result = await this.cloud.postTelemetry(batch);
                    if (!result?.ok) {
                        throw new CloudError(500, 'INVALID_RESPONSE', '遥测响应异常');
                    }
                    this.queue.shift();
                    this.store.saveQueue(this.queue);
                } catch (error) {
                    const permanent =
                        error instanceof CloudError &&
                        error.status >= 400 &&
                        error.status < 500 &&
                        error.status !== 408 &&
                        error.status !== 429;
                    if (permanent) {
                        this.logger.warn(
                            `[agent] telemetry batch ${batch.batch_id} rejected: ${error.code}`,
                        );
                        this.queue.shift();
                        this.store.saveQueue(this.queue);
                        continue;
                    }
                    break;
                }
            }
        } finally {
            this.flushing = false;
        }
    }

    async stop() {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
        await this.flush();
    }
}
