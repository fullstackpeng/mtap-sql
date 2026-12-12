export async function changeMemberStatus(pool, accessTokenHash, requestId, memberId, status, version) {
    const { rows } = await pool.query(
        `SELECT api_platform.change_member_status(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::integer
         ) AS result`,
        [accessTokenHash, requestId, memberId, status, version ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function inviteMember(pool, accessTokenHash, requestId, targetUserId, tokenHash) {
    const { rows } = await pool.query(
        'SELECT api_platform.invite_member($1::bytea, $2::uuid, $3::bigint, $4::bytea) AS result',
        [accessTokenHash, requestId, targetUserId, tokenHash],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function revokeInvitation(pool, accessTokenHash, requestId, invitationId) {
    const { rows } = await pool.query(
        'SELECT api_platform.revoke_invitation($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, invitationId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function memberCandidates(pool, accessTokenHash, requestId) {
    const { rows } = await pool.query(
        'SELECT api_platform.member_candidates($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function acceptInvitation(pool, accessTokenHash, requestId, invitationId) {
    const { rows } = await pool.query(
        'SELECT api_platform.accept_invitation_by_id($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, invitationId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listInvitations(pool, accessTokenHash, requestId, params = {}) {
    const { rows } = await pool.query(
        'SELECT api_platform.list_invitations($1::bytea, $2::uuid, $3::integer, $4::integer) AS result',
        [accessTokenHash, requestId, params.limit ?? 20, params.offset ?? 0],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
