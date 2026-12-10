export async function registerRequestContext(app) {
    app.addHook('onRequest', async (request, reply) => {
        reply.header('x-request-id', request.id);
    });

    app.addHook('onResponse', async (request, reply) => {
        request.log.info(
            {
                request_id: request.id,
                method: request.method,
                route: request.routeOptions?.url ?? request.url,
                status_code: reply.statusCode,
                duration_ms: Math.round(reply.elapsedTime ?? 0),
            },
            'http.completed',
        );
    });
}
