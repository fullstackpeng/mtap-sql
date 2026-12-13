import { AppError, mapResult } from '../../shared/errors.js';
import { hashPassword, verifyPassword } from '../../shared/password.js';
import { createToken, tokenDigest } from '../../shared/tokens.js';
import { authRepository } from './repository.js';
import {
    base64urlToBuffer,
    buildAuthenticationOptions,
    buildRegistrationOptions,
    hexToBase64url,
    verifyAuthentication,
    verifyRegistration,
} from './webauthn.js';

const cookieNames = {
    platform: 'platform_refresh',
    tenant: 'tenant_refresh',
};

const cookieMaxAge = {
    platform: 12 * 60 * 60,
    tenant: 30 * 24 * 60 * 60,
};

const MFA_TTL_SECONDS = 300;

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

    function setCsrfCookie(reply, audience) {
        reply.setCookie('csrf_token', createToken(), {
            httpOnly: false,
            secure: config.cookieSecure,
            sameSite: 'strict',
            path: '/',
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
        reply.clearCookie('csrf_token', {
            httpOnly: false,
            secure: config.cookieSecure,
            sameSite: 'strict',
            path: '/',
        });
    }

    function audienceFromRequest(request) {
        const cookies = request.cookies ?? {};
        const origin = request.headers.origin;
        // 平台端与租户端可能运行在同一主机的不同端口，刷新 Cookie 会同时存在。
        // 先按 Origin 选择受众，避免租户端刷新误用平台刷新令牌。
        if (origin === config.origins.tenant && cookies[cookieNames.tenant]) return 'tenant';
        if (origin === config.origins.platform && cookies[cookieNames.platform]) return 'platform';
        if (cookies[cookieNames.platform]) return 'platform';
        if (cookies[cookieNames.tenant]) return 'tenant';
        return null;
    }

    function assertOrigin(request, audience) {
        const origin = request.headers.origin;
        if (origin !== undefined && origin !== config.origins[audience]) {
            throw new AppError(403, 'ORIGIN_MISMATCH');
        }
    }

    function assertCsrf(request) {
        const cookieToken = request.cookies?.csrf_token;
        const headerToken = request.headers['x-csrf-token'];
        if (!cookieToken || !headerToken || cookieToken !== headerToken) {
            throw new AppError(403, 'CSRF_INVALID');
        }
    }

    function issueSession(reply, audience, finish, accessToken, refreshToken) {
        setRefreshCookie(reply, audience, refreshToken);
        setCsrfCookie(reply, audience);
        return {
            access_token: accessToken,
            expires_at: finish.access_expires_at,
            refresh_expires_at: finish.refresh_expires_at,
        };
    }

    async function beginMfaTicket({ values, requestId }) {
        const ticket = createToken();
        const options = await buildAuthenticationOptions({
            config,
            credentialIds: values.credentialIds,
        });
        const challenge = base64urlToBuffer(options.challenge);
        mapResult(
            await authRepository.beginMfaChallenge(pools.auth, {
                userId: values.userId,
                securityVersion: values.securityVersion,
                audience: values.audience,
                purpose: values.purpose,
                ticketHash: tokenDigest(ticket),
                challenge,
                ttlSeconds: MFA_TTL_SECONDS,
                requestId,
            }),
        );
        return { ticket, options };
    }

    async function verifyMfaAssertion({
        ticket,
        response,
        purpose,
        requestId,
        accessTokenHash,
    }) {
        if (typeof ticket !== 'string' || ticket.length === 0) {
            throw new AppError(401, 'INVALID_CHALLENGE');
        }
        if (!response || typeof response.id !== 'string') {
            throw new AppError(401, 'INVALID_MFA');
        }
        const ticketHash = tokenDigest(ticket);
        const challenge = mapResult(
            await authRepository.getMfaChallenge(pools.auth, {
                ticketHash,
                purpose,
                requestId,
            }),
        );
        const credentialId = base64urlToBuffer(response.id);
        const stored = mapResult(
            await authRepository.getMfaCredential(pools.auth, {
                ticketHash,
                purpose,
                credentialId,
                requestId,
            }),
        );

        let verification;
        try {
            verification = await verifyAuthentication({
                config,
                audience: challenge.audience,
                response,
                expectedChallenge: Buffer.from(challenge.challenge, 'hex').toString('base64url'),
                credential: {
                    id: response.id,
                    publicKey: new Uint8Array(Buffer.from(stored.public_key, 'hex')),
                    counter: Number(stored.sign_count),
                },
            });
        } catch {
            await authRepository.failMfaChallenge(pools.auth, { ticketHash, requestId });
            throw new AppError(401, 'INVALID_MFA');
        }

        if (!verification.verified) {
            await authRepository.failMfaChallenge(pools.auth, { ticketHash, requestId });
            throw new AppError(401, 'INVALID_MFA');
        }

        return {
            ticketHash,
            challenge: Buffer.from(challenge.challenge, 'hex'),
            audience: challenge.audience,
            credentialId,
            newSignCount: verification.authenticationInfo.newCounter,
            accessTokenHash,
        };
    }

    async function login({ username, password, audience, requestId, ipAddress, userAgent, reply }) {
        const begin = mapResult(
            await authRepository.beginLogin(pools.auth, username, audience, requestId),
        );
        const passwordOk = await verifyPassword(begin.password_hash, password);

        if (!passwordOk) {
            mapResult(
                await authRepository.finishLogin(pools.auth, {
                    userId: Number(begin.user_id),
                    securityVersion: Number(begin.security_version),
                    passwordOk: false,
                    audience,
                    accessTokenHash: tokenDigest(createToken()),
                    refreshTokenHash: tokenDigest(createToken()),
                    requestId,
                    ipAddress,
                    userAgent: truncateUserAgent(userAgent),
                }),
            );
        }

        if (begin.mfa_enabled) {
            const { ticket, options } = await beginMfaTicket({
                values: {
                    userId: Number(begin.user_id),
                    securityVersion: Number(begin.security_version),
                    audience,
                    purpose: 'login',
                    credentialIds: (begin.credential_ids ?? []).map(hexToBase64url),
                },
                requestId,
            });
            return { mfa_required: true, mfa_ticket: ticket, options };
        }

        if (audience === 'platform' && config.webauthn.platformRequired) {
            throw new AppError(403, 'MFA_ENROLLMENT_REQUIRED');
        }

        const accessToken = createToken();
        const refreshToken = createToken();
        const finish = mapResult(
            await authRepository.finishLogin(pools.auth, {
                userId: Number(begin.user_id),
                securityVersion: Number(begin.security_version),
                passwordOk: true,
                audience,
                accessTokenHash: tokenDigest(accessToken),
                refreshTokenHash: tokenDigest(refreshToken),
                requestId,
                ipAddress,
                userAgent: truncateUserAgent(userAgent),
            }),
        );
        return issueSession(reply, audience, finish, accessToken, refreshToken);
    }

    async function verifyMfaLogin({ mfaTicket, response, requestId, ipAddress, userAgent, reply }) {
        const assertion = await verifyMfaAssertion({
            ticket: mfaTicket,
            response,
            purpose: 'login',
            requestId,
        });

        const accessToken = createToken();
        const refreshToken = createToken();
        const finish = mapResult(
            await authRepository.finishMfaLogin(pools.auth, {
                ticketHash: assertion.ticketHash,
                challenge: assertion.challenge,
                credentialId: assertion.credentialId,
                newSignCount: assertion.newSignCount,
                accessTokenHash: tokenDigest(accessToken),
                refreshTokenHash: tokenDigest(refreshToken),
                requestId,
                ipAddress,
                userAgent: truncateUserAgent(userAgent),
            }),
        );
        return issueSession(reply, assertion.audience, finish, accessToken, refreshToken);
    }

    async function me({ accessTokenHash, requestId }) {
        const result = mapResult(
            await authRepository.getCurrentUser(pools.auth, accessTokenHash, requestId),
        );
        return result.user;
    }

    async function refresh({ request, requestId, ipAddress, userAgent, reply }) {
        const audience = audienceFromRequest(request);
        if (audience === null) {
            throw new AppError(401, 'INVALID_REFRESH_TOKEN');
        }
        assertOrigin(request, audience);
        assertCsrf(request);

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
        setCsrfCookie(reply, audience);
        return {
            access_token: accessToken,
            expires_at: result.access_expires_at,
            refresh_expires_at: result.refresh_expires_at,
        };
    }

    async function logout({ request, accessTokenHash, requestId, reply }) {
        const audience = audienceFromRequest(request);
        if (audience !== null) {
            assertOrigin(request, audience);
            assertCsrf(request);
        }
        mapResult(await authRepository.logout(pools.auth, accessTokenHash, requestId));
        clearRefreshCookies(reply);
        return { logged_out: true };
    }

    async function listMfa({ accessTokenHash, requestId }) {
        return mapResult(
            await authRepository.listMfaCredentials(pools.auth, accessTokenHash, requestId),
        );
    }

    async function mfaRegistrationOptions({ accessTokenHash, requestId }) {
        const current = mapResult(
            await authRepository.getCurrentUser(pools.auth, accessTokenHash, requestId),
        );
        const existing = mapResult(
            await authRepository.listMfaCredentials(pools.auth, accessTokenHash, requestId),
        );
        const options = await buildRegistrationOptions({
            config,
            audience: current.user.audience,
            user: current.user,
            credentialIds: (existing.credentials ?? [])
                .filter((item) => item.credential_id)
                .map((item) => hexToBase64url(item.credential_id)),
        });
        const ticket = createToken();
        mapResult(
            await authRepository.beginMfaRegistration(pools.auth, {
                accessTokenHash,
                ticketHash: tokenDigest(ticket),
                challenge: base64urlToBuffer(options.challenge),
                requestId,
            }),
        );
        return { mfa_ticket: ticket, options };
    }

    async function mfaRegistrationVerify({
        accessTokenHash,
        mfaTicket,
        response,
        label,
        requestId,
    }) {
        if (typeof mfaTicket !== 'string' || !response?.id) {
            throw new AppError(401, 'INVALID_CHALLENGE');
        }
        const ticketHash = tokenDigest(mfaTicket);
        const challenge = mapResult(
            await authRepository.getMfaChallenge(pools.auth, {
                ticketHash,
                purpose: 'register',
                requestId,
            }),
        );

        let verification;
        try {
            verification = await verifyRegistration({
                config,
                audience: challenge.audience,
                response,
                expectedChallenge: Buffer.from(challenge.challenge, 'hex').toString('base64url'),
            });
        } catch {
            await authRepository.failMfaChallenge(pools.auth, { ticketHash, requestId });
            throw new AppError(401, 'INVALID_MFA');
        }

        if (!verification.verified || !verification.registrationInfo?.credential) {
            await authRepository.failMfaChallenge(pools.auth, { ticketHash, requestId });
            throw new AppError(401, 'INVALID_MFA');
        }

        const credential = verification.registrationInfo.credential;
        return mapResult(
            await authRepository.finishMfaRegistration(pools.auth, {
                accessTokenHash,
                ticketHash,
                challenge: Buffer.from(challenge.challenge, 'hex'),
                credentialId: base64urlToBuffer(credential.id),
                publicKey: Buffer.from(credential.publicKey),
                signCount: credential.counter,
                transports: credential.transports ?? null,
                label: (label ?? '').trim() || '安全密钥',
                requestId,
            }),
        );
    }

    async function revokeMfa({ accessTokenHash, requestId, credentialRowId }) {
        return mapResult(
            await authRepository.revokeMfaCredential(pools.auth, {
                accessTokenHash,
                requestId,
                credentialRowId,
            }),
        );
    }

    async function reauthStart({ accessTokenHash, password, requestId }) {
        const secret = mapResult(
            await authRepository.getReauthSecret(pools.auth, accessTokenHash, requestId),
        );
        const passwordOk = await verifyPassword(secret.password_hash, password);

        if (!passwordOk) {
            mapResult(
                await authRepository.finishReauthPassword(pools.auth, {
                    accessTokenHash,
                    passwordOk: false,
                    requestId,
                }),
            );
        }

        if (secret.mfa_enabled) {
            const ticket = createToken();
            const options = await buildAuthenticationOptions({
                config,
                credentialIds: (secret.credential_ids ?? []).map(hexToBase64url),
            });
            mapResult(
                await authRepository.beginReauthMfa(pools.auth, {
                    accessTokenHash,
                    ticketHash: tokenDigest(ticket),
                    challenge: base64urlToBuffer(options.challenge),
                    requestId,
                }),
            );
            return { mfa_required: true, mfa_ticket: ticket, options };
        }

        return mapResult(
            await authRepository.finishReauthPassword(pools.auth, {
                accessTokenHash,
                passwordOk: true,
                requestId,
            }),
        );
    }

    async function reauthVerify({ accessTokenHash, mfaTicket, response, requestId }) {
        const assertion = await verifyMfaAssertion({
            ticket: mfaTicket,
            response,
            purpose: 'reauth',
            requestId,
            accessTokenHash,
        });
        return mapResult(
            await authRepository.finishReauthMfa(pools.auth, {
                accessTokenHash,
                ticketHash: assertion.ticketHash,
                challenge: assertion.challenge,
                credentialId: assertion.credentialId,
                newSignCount: assertion.newSignCount,
                requestId,
            }),
        );
    }

    async function completeOnboarding({ token, password, displayName, requestId }) {
        if (typeof token !== 'string' || token.length === 0) {
            throw new AppError(422, 'INVALID_ARGUMENT');
        }
        const passwordHash = await hashPassword(password);
        return mapResult(
            await authRepository.completeAccountOnboarding(pools.auth, {
                tokenHash: tokenDigest(token),
                passwordHash,
                displayName: displayName ?? null,
                requestId,
            }),
        );
    }

    async function acceptTenantInvitation({ accessTokenHash, token, requestId }) {
        if (typeof token !== 'string' || token.length === 0) {
            throw new AppError(422, 'INVALID_ARGUMENT');
        }
        return mapResult(
            await authRepository.acceptTenantInvitation(pools.auth, {
                accessTokenHash,
                tokenHash: tokenDigest(token),
                requestId,
            }),
        );
    }

    return {
        login,
        verifyMfaLogin,
        completeOnboarding,
        acceptTenantInvitation,
        me,
        refresh,
        logout,
        listMfa,
        mfaRegistrationOptions,
        mfaRegistrationVerify,
        revokeMfa,
        reauthStart,
        reauthVerify,
        cookieNames,
    };
}
