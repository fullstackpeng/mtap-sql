export async function getMe(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_me($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
