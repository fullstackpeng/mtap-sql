import net from 'node:net';

export function probeTcp(host, port, timeoutMs = 2000) {
    return new Promise((resolve) => {
        const startedAt = Date.now();
        let settled = false;
        const socket = new net.Socket();
        const finish = (result) => {
            if (settled) return;
            settled = true;
            socket.destroy();
            resolve(result);
        };
        socket.setTimeout(timeoutMs);
        socket.once('connect', () => {
            finish({
                status: 'online',
                latencyMs: Date.now() - startedAt,
                error: null,
            });
        });
        socket.once('timeout', () => {
            finish({
                status: 'offline',
                latencyMs: null,
                error: `TCP 连接超时（${timeoutMs}ms）`,
            });
        });
        socket.once('error', (error) => {
            finish({
                status: 'offline',
                latencyMs: null,
                error: error?.code ? `${error.code}: ${error.message}` : error?.message ?? 'connection error',
            });
        });
        socket.connect(port, host);
    });
}
