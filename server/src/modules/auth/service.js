import { AppError, mapResult } from '../../shared/errors.js';
import { verifyPassword } from '../../shared/password.js';
import { createToken, tokenDigest } from '../../shared/tokens.js';
import { authRepository } from './repository.js';

const cookieNames = {
    platform: 'platform_refresh',
    tenant: 'tenant_refresh',
};

const cookieMaxAge = {
    platform: 12 * 60 * 60,
    tenant: 30 * 24 * 60 * 60,
};

function truncateUserAgent(value) {
    if (typeof value !== 'string') return null;
    return value.slice(0, 512) || null;
}

export function createAuthService(pools, config) {
    function setRefreshCookie(reply, audience, token) {
        reply.setCookie(cookieNames[audience], token, {
            httpOnly: true,
            secure: config.cookieSecure,
            sameSite: 'strict',
            path: '/api/auth',
            maxAge: cookieMaxAge[audience],
        });
    }

    function clearRefreshCookies(reply) {
        for (const name of Object.values(cookieNames)) {
            reply.clearCookie(name, {
                httpOnly: true,
                secure: config.cookieSecure,
                sameSite: 'strict',
                path: '/api/auth',
            });
        }
    }

    function audienceFromCookies(cookies) {
        if (cookies?.[cookieNames.platform]) return 'platform';
        if (cookies?.[cookieNames.tenant]) return 'tenant';
        return null;
    }

    function assertOrigin(request, audience) {
        const origin = request.headers.origin;
        if (origin !== undefined && origin !== config.origins[audience]) {
            throw new AppError(403, 'ORIGIN_MISMATCH');
        }
    }

    async function login({ username, password, audience, requestId, ipAddress, userAgent, reply }) {
        const begin = mapResult(
            await authRepository.beginLogin(pools.auth, username, audience, requestId),
        );
        const passwordOk = await verifyPassword(begin.password_hash, password);
        const accessToken = createToken();
        const refreshToken = createToken();

        const finish = mapResult(
            await authRepository.finishLogin(pools.auth, {
                userId: Number(begin.user_id),
                securityVersion: Number(begin.security_version),
                passwordOk,
                audience,
                accessTokenHash: tokenDigest(accessToken),
                refreshTokenHash: tokenDigest(refreshToken),
                requestId,
                ipAddress,
                userAgent: truncateUserAgent(userAgent),
            }),
        );

        setRefreshCookie(reply, audience, refreshToken);
        return {
            access_token: accessToken,
            expires_at: finish.access_expires_at,
            refresh_expires_at: finish.refresh_expires_at,
        };
    }

    async function me({ accessTokenHash, requestId }) {
        const result = mapResult(
            await authRepository.getCurrentUser(pools.auth, accessTokenHash, requestId),
        );
        return result.user;
    }

    async function refresh({ request, requestId, ipAddress, userAgent, reply }) {
        const audience = audienceFromCookies(request.cookies);
        if (audience === null) {
            throw new AppError(401, 'INVALID_REFRESH_TOKEN');
        }
        assertOrigin(request, audience);

        const token = request.cookies[cookieNames[audience]];
        const accessToken = createToken();
        const refreshToken = createToken();

        const result = mapResult(
            await authRepository.refreshSession(pools.auth, {
                refreshTokenHash: tokenDigest(token),
                newAccessTokenHash: tokenDigest(accessToken),
                newRefreshTokenHash: tokenDigest(refreshToken),
                requestId,
                ipAddress,
                userAgent: truncateUserAgent(userAgent),
            }),
        );

        setRefreshCookie(reply, audience, refreshToken);
        return {
            access_token: accessToken,
            expires_at: result.access_expires_at,
            refresh_expires_at: result.refresh_expires_at,
        };
    }

    async function logout({ request, accessTokenHash, requestId, reply }) {
        const audience = audienceFromCookies(request.cookies);
        if (audience !== null) {
            assertOrigin(request, audience);
        }
        mapResult(await authRepository.logout(pools.auth, accessTokenHash, requestId));
        clearRefreshCookies(reply);
        return { logged_out: true };
    }

    return {
        login,
        me,
        refresh,
        logout,
        cookieNames,
    };
}
