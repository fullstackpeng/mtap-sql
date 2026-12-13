async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const authRepository = {
    beginLogin(pool, username, audience, requestId) {
        return call(
            pool,
            'SELECT api_auth.begin_login($1::text, $2::text, $3::uuid) AS result',
            [username, audience, requestId],
        );
    },

    finishLogin(pool, values) {
        return call(
            pool,
            `SELECT api_auth.finish_login(
                $1::bigint, $2::bigint, $3::boolean, $4::text,
                $5::bytea, $6::bytea, $7::uuid, $8::inet, $9::text
             ) AS result`,
            [
                values.userId,
                values.securityVersion,
                values.passwordOk,
                values.audience,
                values.accessTokenHash,
                values.refreshTokenHash,
                values.requestId,
                values.ipAddress,
                values.userAgent,
            ],
        );
    },

    getCurrentUser(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_auth.get_current_user($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    refreshSession(pool, values) {
        return call(
            pool,
            `SELECT api_auth.refresh_session(
                $1::bytea, $2::bytea, $3::bytea, $4::uuid, $5::inet, $6::text
             ) AS result`,
            [
                values.refreshTokenHash,
                values.newAccessTokenHash,
                values.newRefreshTokenHash,
                values.requestId,
                values.ipAddress,
                values.userAgent,
            ],
        );
    },

    logout(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_auth.logout($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    beginMfaChallenge(pool, values) {
        return call(
            pool,
            `SELECT api_auth.begin_mfa_challenge(
                $1::bigint, $2::bigint, $3::text, $4::text,
                $5::bytea, $6::bytea, $7::integer, $8::uuid
             ) AS result`,
            [
                values.userId,
                values.securityVersion,
                values.audience,
                values.purpose,
                values.ticketHash,
                values.challenge,
                values.ttlSeconds,
                values.requestId,
            ],
        );
    },

    beginMfaRegistration(pool, values) {
        return call(
            pool,
            `SELECT api_auth.begin_mfa_registration(
                $1::bytea, $2::bytea, $3::bytea, $4::uuid
             ) AS result`,
            [values.accessTokenHash, values.ticketHash, values.challenge, values.requestId],
        );
    },

    beginReauthMfa(pool, values) {
        return call(
            pool,
            `SELECT api_auth.begin_reauth_mfa(
                $1::bytea, $2::bytea, $3::bytea, $4::uuid
             ) AS result`,
            [values.accessTokenHash, values.ticketHash, values.challenge, values.requestId],
        );
    },

    getMfaChallenge(pool, values) {
        return call(
            pool,
            'SELECT api_auth.get_mfa_challenge($1::bytea, $2::text, $3::uuid) AS result',
            [values.ticketHash, values.purpose, values.requestId],
        );
    },

    getMfaCredential(pool, values) {
        return call(
            pool,
            `SELECT api_auth.get_mfa_credential(
                $1::bytea, $2::text, $3::bytea, $4::uuid
             ) AS result`,
            [values.ticketHash, values.purpose, values.credentialId, values.requestId],
        );
    },

    failMfaChallenge(pool, values) {
        return call(
            pool,
            'SELECT api_auth.fail_mfa_challenge($1::bytea, $2::uuid) AS result',
            [values.ticketHash, values.requestId],
        );
    },

    finishMfaLogin(pool, values) {
        return call(
            pool,
            `SELECT api_auth.finish_mfa_login(
                $1::bytea, $2::bytea, $3::bytea, $4::bigint,
                $5::bytea, $6::bytea, $7::uuid, $8::inet, $9::text
             ) AS result`,
            [
                values.ticketHash,
                values.challenge,
                values.credentialId,
                values.newSignCount,
                values.accessTokenHash,
                values.refreshTokenHash,
                values.requestId,
                values.ipAddress,
                values.userAgent,
            ],
        );
    },

    finishMfaRegistration(pool, values) {
        return call(
            pool,
            `SELECT api_auth.finish_mfa_registration(
                $1::bytea, $2::bytea, $3::bytea, $4::bytea, $5::bytea,
                $6::bigint, $7::text[], $8::text, $9::uuid
             ) AS result`,
            [
                values.accessTokenHash,
                values.ticketHash,
                values.challenge,
                values.credentialId,
                values.publicKey,
                values.signCount,
                values.transports,
                values.label,
                values.requestId,
            ],
        );
    },

    listMfaCredentials(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_auth.list_mfa_credentials($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    revokeMfaCredential(pool, values) {
        return call(
            pool,
            'SELECT api_auth.revoke_mfa_credential($1::bytea, $2::uuid, $3::bigint) AS result',
            [values.accessTokenHash, values.requestId, values.credentialRowId],
        );
    },

    getReauthSecret(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_auth.get_reauth_secret($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    finishReauthPassword(pool, values) {
        return call(
            pool,
            'SELECT api_auth.finish_reauth_password($1::bytea, $2::boolean, $3::uuid) AS result',
            [values.accessTokenHash, values.passwordOk, values.requestId],
        );
    },

    completeAccountOnboarding(pool, values) {
        return call(
            pool,
            `SELECT api_auth.complete_account_onboarding(
                $1::bytea, $2::text, $3::text, $4::uuid
             ) AS result`,
            [values.tokenHash, values.passwordHash, values.displayName, values.requestId],
        );
    },

    acceptTenantInvitation(pool, values) {
        return call(
            pool,
            'SELECT api_auth.accept_tenant_invitation($1::bytea, $2::uuid, $3::bytea) AS result',
            [values.accessTokenHash, values.requestId, values.tokenHash],
        );
    },

    finishReauthMfa(pool, values) {
        return call(
            pool,
            `SELECT api_auth.finish_reauth_mfa(
                $1::bytea, $2::bytea, $3::bytea, $4::bytea, $5::bigint, $6::uuid
             ) AS result`,
            [
                values.accessTokenHash,
                values.ticketHash,
                values.challenge,
                values.credentialId,
                values.newSignCount,
                values.requestId,
            ],
        );
    },
};
