async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const overviewRepository = {
    getPlatformOverview(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_platform.get_platform_overview($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },
    getTenantOverview(pool, accessTokenHash, requestId, tenantId) {
        return call(
            pool,
            `SELECT api_tenant.get_tenant_overview(
                $1::bytea, $2::uuid, $3::bigint
             ) AS result`,
            [accessTokenHash, requestId, tenantId],
        );
    },
};
