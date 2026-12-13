import { AppError, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import {
    authResponseSchema,
    loginBodySchema,
    mfaCredentialParamsSchema,
    mfaRegisterVerifyBodySchema,
    mfaVerifyBodySchema,
    onboardingCompleteBodySchema,
    reauthBodySchema,
    reauthVerifyBodySchema,
    tenantInvitationBodySchema,
} from './schemas.js';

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
        {
            schema: { body: loginBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
        },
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

    app.post(
        '/api/auth/mfa/verify',
        {
            schema: { body: mfaVerifyBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 30, timeWindow: '1 minute' } },
        },
        async (request, reply) => {
            const data = await service.verifyMfaLogin({
                mfaTicket: request.body.mfa_ticket,
                response: request.body.response,
                requestId: request.id,
                ipAddress: request.ip,
                userAgent: request.headers['user-agent'],
                reply,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/onboarding/complete',
        {
            schema: { body: onboardingCompleteBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.completeOnboarding({
                token: request.body.token,
                password: request.body.password,
                displayName: request.body.display_name,
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/tenant-invitations/accept',
        {
            schema: { body: tenantInvitationBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.acceptTenantInvitation({
                accessTokenHash: requireBearer(request),
                token: request.body.token,
                requestId: request.id,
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

    app.get(
        '/api/auth/mfa',
        { schema: { response: authResponseSchema } },
        async (request) => {
            const data = await service.listMfa({
                accessTokenHash: requireBearer(request),
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/mfa/register/options',
        {
            schema: { response: authResponseSchema },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.mfaRegistrationOptions({
                accessTokenHash: requireBearer(request),
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/mfa/register/verify',
        {
            schema: { body: mfaRegisterVerifyBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.mfaRegistrationVerify({
                accessTokenHash: requireBearer(request),
                mfaTicket: request.body.mfa_ticket,
                response: request.body.response,
                label: request.body.label,
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.delete(
        '/api/auth/mfa/:id',
        {
            schema: {
                params: mfaCredentialParamsSchema,
                response: authResponseSchema,
            },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.revokeMfa({
                accessTokenHash: requireBearer(request),
                requestId: request.id,
                credentialRowId: Number(request.params.id),
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/reauth',
        {
            schema: { body: reauthBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.reauthStart({
                accessTokenHash: requireBearer(request),
                password: request.body.password,
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/reauth/verify',
        {
            schema: { body: reauthVerifyBodySchema, response: authResponseSchema },
            config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
        },
        async (request) => {
            const data = await service.reauthVerify({
                accessTokenHash: requireBearer(request),
                mfaTicket: request.body.mfa_ticket,
                response: request.body.response,
                requestId: request.id,
            });
            return ok(data, request.id);
        },
    );

    app.post(
        '/api/auth/refresh',
        {
            schema: { response: authResponseSchema },
            config: { rateLimit: { max: 60, timeWindow: '1 minute' } },
        },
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
        {
            schema: { response: authResponseSchema },
            config: { rateLimit: { max: 60, timeWindow: '1 minute' } },
        },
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
