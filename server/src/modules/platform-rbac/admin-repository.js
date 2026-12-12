export async function createGlobalAccount(pool, accessTokenHash, requestId, body, passwordHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_global_account($1::bytea, $2::uuid, $3::text, $4::text, $5::text) AS result`,
        [accessTokenHash, requestId, body.display_name, body.username, passwordHash],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createRole(pool, accessTokenHash, requestId, body) {
    const { rows } = await pool.query(
        'SELECT api_platform.create_role($1::bytea, $2::uuid, $3::text, $4::text, $5::text) AS result',
        [accessTokenHash, requestId, body.code, body.name, body.description ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateRole(pool, accessTokenHash, requestId, id, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_role(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::boolean, $7::integer
         ) AS result`,
        [accessTokenHash, requestId, id, body.name, body.description ?? null, body.is_enabled ?? null, body.version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function deleteRole(pool, accessTokenHash, requestId, id, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.delete_role($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, id, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function replaceRolePermissions(pool, accessTokenHash, requestId, id, permissionIds, version) {
    const { rows } = await pool.query(
        `SELECT api_platform.replace_role_permissions(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint[], $5::integer
         ) AS result`,
        [accessTokenHash, requestId, id, permissionIds, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function changeMemberRole(pool, accessTokenHash, requestId, memberId, roleId, grant) {
    const { rows } = await pool.query(
        `SELECT api_platform.change_member_role(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::boolean
         ) AS result`,
        [accessTokenHash, requestId, memberId, roleId, grant],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
