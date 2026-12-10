import { AppError, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { authResponseSchema, loginBodySchema } from './schemas.js';

function requireBearer(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerAuthRoutes(app, service) {
    app.post(
        '/api/auth/login',
        { schema: { body: loginBodySchema, response: authResponseSchema } },
        async (request, reply) => {
            const data = await service.login({
                username: request.body.username,
                password: request.body.password,
                audience: request.body.audience,
                requestId: request.id,
                ipAddress: request.ip,
                userAgent: request.headers['user-agent'],
                reply,
            });
            return ok(data, request.id);
        },
    );

    app.get(
        '/api/auth/me',
        { schema: { response: authResponseSchema } },
        async (request) => {
            const data = await service.me({
                accessTokenHash: requireBearer(request),
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/refresh',
        { schema: { response: authResponseSchema } },
        async (request, reply) => {
            const data = await service.refresh({
                request,
                requestId: request.id,
                ipAddress: request.ip,
                userAgent: request.headers['user-agent'],
                reply,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/logout',
        { schema: { response: authResponseSchema } },
        async (request, reply) => {
            const data = await service.logout({
                request,
                accessTokenHash: requireBearer(request),
                requestId: request.id,
                reply,
            });
            return ok(data, request.id);
        },
    );
}
