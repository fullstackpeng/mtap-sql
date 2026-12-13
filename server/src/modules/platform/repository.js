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

export async function suggestTenantCode(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.suggest_tenant_code($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function tenantActivationCheck(pool, accessTokenHash, requestId, tenantId) {
    const { rows } = await pool.query(
        'SELECT api_platform.tenant_activation_check($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getTenant(pool, accessTokenHash, requestId, tenantId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_tenant($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createTenant(pool, accessTokenHash, requestId, body, inviteTokenHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_tenant(
            $1::bytea, $2::uuid, $3::text, $4::text, $5::bigint, $6::bytea,
            $7::bigint, $8::text, $9::text, $10::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            body.code,
            body.name,
            body.owner_user_id,
            inviteTokenHash,
            Number(body.core_plan_version_id),
            body.description ?? null,
            body.timezone,
            body.locale,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listOwnerCandidates(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.list_owner_candidates($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function acceptInitialInvitation(pool, accessTokenHash, requestId, tenantId) {
    const { rows } = await pool.query(
        'SELECT api_platform.accept_initial_invitation($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateTenant(pool, accessTokenHash, requestId, tenantId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_tenant(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text,
            $7::text, $8::text, $9::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            body.code,
            body.name,
            body.description ?? null,
            body.timezone,
            body.locale,
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function changeTenantStatus(pool, accessTokenHash, requestId, tenantId, action, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.change_tenant_status(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::integer, $6::text
         ) AS result`,
        [accessTokenHash, requestId, tenantId, action, body.version ?? null, body.reason ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
