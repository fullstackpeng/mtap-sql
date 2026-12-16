import http from 'node:http';
import { randomUUID } from 'node:crypto';

const MAX_BODY_BYTES = 1024 * 1024;
const QUALITY_VALUES = new Set(['good', 'bad', 'stale', 'timeout']);

function normalizeItem(raw) {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
    const deviceCode = typeof raw.device_code === 'string' ? raw.device_code.trim() : '';
    const endpointCode = typeof raw.endpoint_code === 'string' ? raw.endpoint_code.trim() : '';
    const pointCode = typeof raw.point_code === 'string' ? raw.point_code.trim() : '';
    if (!deviceCode || !endpointCode || !pointCode) return null;
    if (!Object.prototype.hasOwnProperty.call(raw, 'value')) return null;
    if (raw.value === null || raw.value === undefined) return null;
    const quality = raw.quality === undefined || raw.quality === null || raw.quality === ''
        ? 'good'
        : String(raw.quality);
    if (!QUALITY_VALUES.has(quality)) return null;
    let collectedAt = new Date().toISOString();
    if (typeof raw.collected_at === 'string' && raw.collected_at.trim()) {
        const parsed = Date.parse(raw.collected_at);
        if (Number.isFinite(parsed)) collectedAt = new Date(parsed).toISOString();
    }
    return {
        device_code: deviceCode,
        endpoint_code: endpointCode,
        point_code: pointCode,
        value: raw.value,
        quality,
        collected_at: collectedAt,
    };
}

export function normalizeIngestPayload(body) {
    const rawItems = Array.isArray(body)
        ? body
        : Array.isArray(body?.items)
          ? body.items
          : body && typeof body === 'object'
            ? [body]
            : [];
    const items = [];
    let rejected = 0;
    for (const raw of rawItems) {
        const item = normalizeItem(raw);
        if (item) items.push(item);
        else rejected += 1;
    }
    return { items, rejected };
}

function sendJson(response, statusCode, payload) {
    const text = JSON.stringify(payload);
    response.writeHead(statusCode, {
        'content-type': 'application/json; charset=utf-8',
        'content-length': Buffer.byteLength(text),
    });
    response.end(text);
}

export class LocalIngestServer {
    constructor({ host = '127.0.0.1', port = 1881, onItems, logger = console }) {
        this.host = host;
        this.port = port;
        this.onItems = onItems;
        this.logger = logger;
        this.server = null;
    }

    async start() {
        if (this.server) return;
        this.server = http.createServer((request, response) => {
            this.handleRequest(request, response).catch((error) => {
                this.logger.error(`[agent] ingest error: ${error.message}`);
                if (!response.headersSent) {
                    sendJson(response, 500, {
                        code: 'INTERNAL_ERROR',
                        data: null,
                        request_id: randomUUID(),
                    });
                } else {
                    response.end();
                }
            });
        });
        await new Promise((resolve, reject) => {
            this.server.once('error', reject);
            this.server.listen(this.port, this.host, () => {
                this.server.off('error', reject);
                resolve();
            });
        });
        const address = this.server.address();
        this.logger.log(
            `[agent] local ingest listening at http://${this.host}:${address.port}/ingest`,
        );
    }

    async handleRequest(request, response) {
        const requestId = randomUUID();
        const url = new URL(request.url ?? '/', `http://${this.host}`);
        if (request.method === 'GET' && url.pathname === '/health') {
            sendJson(response, 200, { code: 'OK', data: { status: 'ok' }, request_id: requestId });
            return;
        }
        if (request.method !== 'POST' || url.pathname !== '/ingest') {
            sendJson(response, 404, {
                code: 'NOT_FOUND',
                data: null,
                request_id: requestId,
            });
            return;
        }
        const chunks = [];
        let size = 0;
        for await (const chunk of request) {
            size += chunk.length;
            if (size > MAX_BODY_BYTES) {
                sendJson(response, 413, {
                    code: 'PAYLOAD_TOO_LARGE',
                    data: null,
                    request_id: requestId,
                });
                return;
            }
            chunks.push(chunk);
        }
        let body;
        try {
            body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        } catch {
            sendJson(response, 422, {
                code: 'INVALID_JSON',
                data: null,
                request_id: requestId,
            });
            return;
        }
        const { items, rejected } = normalizeIngestPayload(body);
        if (!items.length) {
            sendJson(response, 422, {
                code: 'INVALID_ARGUMENT',
                data: { accepted: 0, rejected },
                request_id: requestId,
            });
            return;
        }
        this.onItems?.(items);
        sendJson(response, 200, {
            code: 'OK',
            data: { accepted: items.length, rejected },
            request_id: requestId,
        });
    }

    async stop() {
        if (!this.server) return;
        const server = this.server;
        this.server = null;
        await new Promise((resolve) => server.close(() => resolve()));
    }
}
