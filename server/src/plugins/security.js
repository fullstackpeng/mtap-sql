import rateLimit from '@fastify/rate-limit';

export async function registerSecurity(app, config) {
    await app.register(rateLimit, {
        global: true,
        max: 600,
        timeWindow: '1 minute',
    });

    app.addHook('onSend', async (_request, reply, payload) => {
        reply.header('X-Content-Type-Options', 'nosniff');
        reply.header('X-Frame-Options', 'DENY');
        reply.header('Referrer-Policy', 'no-referrer');
        reply.header('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
        reply.header('Cross-Origin-Opener-Policy', 'same-origin');
        reply.header('Cross-Origin-Resource-Policy', 'same-site');
        reply.header('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
        if (config.nodeEnv === 'production') {
            reply.header('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
        }
        return payload;
    });
}
