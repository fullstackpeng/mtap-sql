export async function listMyTenants(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_my_tenants($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getMyMembership(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.get_my_membership($1::bytea, $2::bigint, $3::uuid) AS result',
        [accessTokenHash, tenantId, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
