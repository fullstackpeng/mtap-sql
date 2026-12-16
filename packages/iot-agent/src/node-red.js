export class NodeRedClient {
    constructor({ nodeRedUrl, adminToken = '', timeoutMs = 10000 }) {
        this.nodeRedUrl = nodeRedUrl.replace(/\/+$/, '');
        this.adminToken = adminToken;
        this.timeoutMs = timeoutMs;
    }

    headers(hasBody = false) {
        const headers = { accept: 'application/json' };
        if (hasBody) headers['content-type'] = 'application/json';
        if (this.adminToken) headers.authorization = `Bearer ${this.adminToken}`;
        return headers;
    }

    async request(method, pathname, body) {
        const response = await fetch(`${this.nodeRedUrl}${pathname}`, {
            method,
            headers: this.headers(body !== undefined),
            body: body === undefined ? undefined : JSON.stringify(body),
            signal: AbortSignal.timeout(this.timeoutMs),
        });
        const text = await response.text();
        let payload = null;
        if (text) {
            try {
                payload = JSON.parse(text);
            } catch {
                payload = text;
            }
        }
        if (!response.ok) {
            const message = payload && typeof payload === 'object'
                ? payload.message ?? payload.error ?? JSON.stringify(payload)
                : payload || `HTTP ${response.status}`;
            const error = new Error(`Node-RED ${method} ${pathname} 失败: ${response.status} ${message}`);
            error.status = response.status;
            throw error;
        }
        return payload;
    }

    async getFlows() {
        const flows = await this.request('GET', '/flows');
        return Array.isArray(flows) ? flows : [];
    }

    async addFlow(flow) {
        const result = await this.request('POST', '/flow', {
            label: flow.label,
            nodes: flow.nodes ?? [],
            configs: flow.configs ?? [],
        });
        return result?.id;
    }

    async updateFlow(id, flow) {
        await this.request('PUT', `/flow/${encodeURIComponent(id)}`, {
            label: flow.label,
            nodes: flow.nodes ?? [],
            configs: flow.configs ?? [],
        });
    }

    async deleteFlow(id) {
        try {
            await this.request('DELETE', `/flow/${encodeURIComponent(id)}`);
        } catch (error) {
            if (error.status !== 404) throw error;
        }
    }

    async health() {
        try {
            const settings = await this.request('GET', '/settings');
            return {
                online: true,
                version: settings?.version ? String(settings.version) : null,
            };
        } catch (error) {
            return { online: false, version: null, error: error.message };
        }
    }
}
