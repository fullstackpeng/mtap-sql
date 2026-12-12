export async function listMembers(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_members(
            $1::bytea, $2::uuid, $3::integer, $4::integer, $5::text
         ) AS result`,
        [accessTokenHash, requestId, params.limit, params.offset, params.status],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listRoles(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.list_roles($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listPermissions(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.list_permissions($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
