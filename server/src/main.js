import 'dotenv/config';
import { buildApp } from './app.js';
import { createPools, loadConfig } from './config/index.js';

const config = loadConfig();
const pools = createPools(config);
const app = await buildApp({ config, pools });

let shuttingDown = false;
async function shutdown() {
    if (shuttingDown) return;
    shuttingDown = true;
    try {
        await app.close();
    } finally {
        process.exit(0);
    }
}

process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);

try {
    await app.listen({ port: config.port, host: '127.0.0.1' });
    app.log.info({ port: config.port }, 'server.started');
} catch (error) {
    app.log.error({ err: error }, 'server.start_failed');
    await app.close();
    process.exit(1);
}
