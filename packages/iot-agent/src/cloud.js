export class CloudError extends Error {
    constructor(status, code, message) {
        super(message ?? code);
        this.name = 'CloudError';
        this.status = status;
        this.code = code;
    }
}

export class CloudClient {
    constructor({ cloudUrl, timeoutMs = 10000 }) {
        this.cloudUrl = cloudUrl.replace(/\/+$/, '');
        this.timeoutMs = timeoutMs;
        this.token = null;
    }

    async request(method, pathname, body, { auth = true } = {}) {
        const headers = { accept: 'application/json' };
        if (body !== undefined) headers['content-type'] = 'application/json';
        if (auth && this.token) headers.authorization = `Bearer ${this.token}`;
        let response;
        try {
            response = await fetch(`${this.cloudUrl}${pathname}`, {
                method,
                headers,
                body: body === undefined ? undefined : JSON.stringify(body),
                signal: AbortSignal.timeout(this.timeoutMs),
            });
        } catch (error) {
            throw new CloudError(0, 'NETWORK_ERROR', error?.message ?? 'network error');
        }
        const text = await response.text();
        let payload = null;
        if (text) {
            try {
                payload = JSON.parse(text);
            } catch {
                payload = null;
            }
        }
        if (!response.ok) {
            throw new CloudError(
                response.status,
                payload?.code ?? `HTTP_${response.status}`,
                payload?.message ?? `HTTP ${response.status}`,
            );
        }
        if (!payload || payload.code !== 'OK') {
            throw new CloudError(response.status, payload?.code ?? 'INVALID_RESPONSE', '云端响应格式错误');
        }
        return payload.data;
    }

    register(body) {
        return this.request('POST', '/api/iot/agent/register', body, { auth: false });
    }

    heartbeat(body) {
        return this.request('POST', '/api/iot/agent/heartbeat', body);
    }

    getConfig(knownVersion) {
        return this.request(
            'GET',
            `/api/iot/agent/config?known_version=${encodeURIComponent(knownVersion)}`,
        );
    }

    ackConfig(body) {
        return this.request('POST', '/api/iot/agent/config/ack', body);
    }

    postTelemetry(body) {
        return this.request('POST', '/api/iot/agent/telemetry', body);
    }

    postEndpointStatus(body) {
        return this.request('POST', '/api/iot/agent/endpoint-status', body);
    }
}
