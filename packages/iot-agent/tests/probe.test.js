import assert from 'node:assert/strict';
import net from 'node:net';
import { test } from 'node:test';
import { probeTcp } from '../src/probe.js';

function listenEphemeral() {
    return new Promise((resolve) => {
        const server = net.createServer((socket) => socket.end());
        server.listen(0, '127.0.0.1', () => {
            resolve({ server, port: server.address().port });
        });
    });
}

test('TCP 探测：端口监听时在线，停止后离线', async () => {
    const { server, port } = await listenEphemeral();
    try {
        const online = await probeTcp('127.0.0.1', port, 1000);
        assert.equal(online.status, 'online');
        assert.ok(Number.isInteger(online.latencyMs) && online.latencyMs >= 0);
        await new Promise((resolve) => server.close(resolve));
        const offline = await probeTcp('127.0.0.1', port, 1000);
        assert.equal(offline.status, 'offline');
        assert.ok(offline.error);
        assert.equal(offline.latencyMs, null);
    } finally {
        if (server.listening) {
            await new Promise((resolve) => server.close(resolve));
        }
    }
});
