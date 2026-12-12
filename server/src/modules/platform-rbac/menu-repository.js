export async function listMenus(pool, accessTokenHash, requestId, params = {}) {
    const { rows } = await pool.query(
        'SELECT api_platform.list_menus($1::bytea, $2::uuid, $3::integer, $4::integer) AS result',
        [accessTokenHash, requestId, params.limit ?? 20, params.offset ?? 0],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
