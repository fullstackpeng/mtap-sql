import { AppError, envelopeSchema, ok } from '../../shared/errors.js';

export async function registerHealth(app) {
    app.get(
        '/health/live',
        {
            schema: {
                response: { 200: envelopeSchema },
            },
        },
        async (request) => ok({ status: 'ok' }, request.id),
    );

    app.get(
        '/health/ready',
        {
            schema: {
                response: { 200: envelopeSchema },
            },
        },
        async (request) => {
            for (const [name, pool] of Object.entries(app.pools)) {
                try {
                    await pool.query('SELECT 1');
                } catch {
                    throw new AppError(503, 'DEPENDENCY_UNAVAILABLE', `pool ${name} unavailable`);
                }
            }
            return ok({ status: 'ready' }, request.id);
        },
    );
}
