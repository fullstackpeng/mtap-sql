import { loadAgentConfig } from './config.js';
import { IotAgent } from './agent.js';

async function main() {
    const config = loadAgentConfig();
    const agent = new IotAgent({ config });
    let shuttingDown = false;
    const shutdown = async () => {
        if (shuttingDown) return;
        shuttingDown = true;
        try {
            await agent.stop();
        } finally {
            process.exit(0);
        }
    };
    process.on('SIGINT', shutdown);
    process.on('SIGTERM', shutdown);
    try {
        await agent.start();
    } catch (error) {
        console.error(`[agent] startup failed: ${error.message}`);
        process.exit(1);
    }
}

main();
