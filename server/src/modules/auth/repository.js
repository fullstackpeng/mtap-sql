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
};
