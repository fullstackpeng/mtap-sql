export async function listTenants(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_tenants(
            $1::bytea, $2::uuid, $3::integer, $4::bigint, $5::text, $6::text, $7::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            params.limit,
            params.cursor,
            params.status,
            params.keyword,
            params.offset,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getMe(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_me($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
