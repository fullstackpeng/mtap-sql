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

export async function listSubscriptions(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_subscriptions(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer
         ) AS result`,
        [accessTokenHash, requestId, tenantId, params.limit, params.offset],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getEntitlements(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.get_entitlements($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getQuotaUsage(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.get_quota_usage($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createDepartment(pool, accessTokenHash, tenantId, requestId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.create_department(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text, $7::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            Number(body.parent_id),
            body.code,
            body.name,
            body.sort_order ?? 0,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateDepartment(pool, accessTokenHash, tenantId, requestId, departmentId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.update_department(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::integer, $7::boolean, $8::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            departmentId,
            body.name,
            body.sort_order,
            body.is_enabled ?? null,
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function moveDepartment(pool, accessTokenHash, tenantId, requestId, departmentId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.move_department(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bigint, $6::integer
         ) AS result`,
        [accessTokenHash, requestId, tenantId, departmentId, Number(body.parent_id), body.version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function deleteDepartment(pool, accessTokenHash, tenantId, requestId, departmentId, version) {
    const { rows } = await pool.query(
        `SELECT api_tenant.delete_department($1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, departmentId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function restoreDepartment(pool, accessTokenHash, tenantId, requestId, departmentId, version) {
    const { rows } = await pool.query(
        `SELECT api_tenant.restore_department($1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, departmentId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listDepartments(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_departments($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getMyPermissions(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_my_permissions($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getMyMenus(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_my_menus($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listPermissions(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_permissions($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listRoles(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_roles($1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, params.limit, params.offset],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createRole(pool, accessTokenHash, tenantId, requestId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.create_role($1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text) AS result`,
        [accessTokenHash, requestId, tenantId, body.code, body.name, body.description ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateRole(pool, accessTokenHash, tenantId, requestId, roleId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.update_role(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
            $7::boolean, $8::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            roleId,
            body.name,
            body.description ?? null,
            body.is_enabled ?? null,
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function deleteRole(pool, accessTokenHash, tenantId, requestId, roleId, version) {
    const { rows } = await pool.query(
        `SELECT api_tenant.delete_role($1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, roleId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function restoreRole(pool, accessTokenHash, tenantId, requestId, roleId, version) {
    const { rows } = await pool.query(
        `SELECT api_tenant.restore_role($1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, roleId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function replaceRolePermissions(pool, accessTokenHash, tenantId, requestId, roleId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.replace_role_permissions(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb, $6::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            roleId,
            JSON.stringify(body.permissions ?? []),
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listMembers(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_members(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::text
         ) AS result`,
        [accessTokenHash, requestId, tenantId, params.limit, params.offset, params.status ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listInvitations(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_invitations(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::text
         ) AS result`,
        [accessTokenHash, requestId, tenantId, params.limit, params.offset, params.status ?? null],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createInvitation(
    pool,
    accessTokenHash,
    tenantId,
    requestId,
    body,
    tokenHash,
) {
    const { rows } = await pool.query(
        `SELECT api_tenant.create_invitation(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::bigint, $6::bytea, $7::boolean, $8::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            body.target_username,
            body.department_id ?? null,
            tokenHash,
            body.allow_onboarding === true,
            body.target_email ?? null,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function resendInvitation(
    pool,
    accessTokenHash,
    tenantId,
    requestId,
    invitationId,
    tokenHash,
) {
    const { rows } = await pool.query(
        `SELECT api_tenant.resend_invitation(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bytea
         ) AS result`,
        [accessTokenHash, requestId, tenantId, invitationId, tokenHash],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function revokeInvitation(
    pool,
    accessTokenHash,
    tenantId,
    requestId,
    invitationId,
) {
    const { rows } = await pool.query(
        `SELECT api_tenant.revoke_invitation(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint
         ) AS result`,
        [accessTokenHash, requestId, tenantId, invitationId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listAuditEvents(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_audit_events(
            $1::bytea, $2::uuid, $3::bigint, $4::timestamptz, $5::timestamptz,
            $6::text, $7::text, $8::integer, $9::timestamptz, $10::text, $11::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            params.from ?? null,
            params.to ?? null,
            params.event_type ?? null,
            params.outcome ?? null,
            params.limit,
            params.cursor_created ?? null,
            params.cursor_source ?? null,
            params.cursor_id ?? null,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getOwnership(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.get_ownership($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function initiateOwnershipTransfer(
    pool,
    accessTokenHash,
    tenantId,
    requestId,
    toMemberId,
) {
    const { rows } = await pool.query(
        `SELECT api_tenant.initiate_ownership_transfer(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint
         ) AS result`,
        [accessTokenHash, requestId, tenantId, toMemberId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function acceptOwnershipTransfer(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.accept_ownership_transfer($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function cancelOwnershipTransfer(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.cancel_ownership_transfer($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listPositions(pool, accessTokenHash, tenantId, requestId) {
    const { rows } = await pool.query(
        'SELECT api_tenant.list_positions($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, tenantId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createPosition(pool, accessTokenHash, tenantId, requestId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.create_position(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text, $7::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            body.code,
            body.name,
            body.description ?? null,
            body.sort_order ?? 0,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updatePosition(pool, accessTokenHash, tenantId, requestId, positionId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.update_position(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
            $7::integer, $8::boolean, $9::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            positionId,
            body.name,
            body.description ?? null,
            body.sort_order,
            body.is_enabled ?? null,
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function deletePosition(pool, accessTokenHash, tenantId, requestId, positionId, version) {
    const { rows } = await pool.query(
        `SELECT api_tenant.delete_position($1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, positionId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listMemberPositions(pool, accessTokenHash, tenantId, requestId, memberId) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_member_positions($1::bytea, $2::uuid, $3::bigint, $4::bigint) AS result`,
        [accessTokenHash, requestId, tenantId, memberId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function setMemberPositions(pool, accessTokenHash, tenantId, requestId, memberId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.set_member_positions(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb, $6::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            memberId,
            JSON.stringify(body.positions ?? []),
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function changeMemberStatus(pool, accessTokenHash, tenantId, requestId, memberId, action, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.change_member_status(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::integer, $7::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            memberId,
            action,
            body.version,
            body.reason ?? null,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateMemberDepartment(pool, accessTokenHash, tenantId, requestId, memberId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.update_member_department(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bigint, $6::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            memberId,
            Number(body.department_id),
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listMemberRoles(pool, accessTokenHash, tenantId, requestId, memberId) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_member_roles($1::bytea, $2::uuid, $3::bigint, $4::bigint) AS result`,
        [accessTokenHash, requestId, tenantId, memberId],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function replaceMemberRoles(pool, accessTokenHash, tenantId, requestId, memberId, body) {
    const { rows } = await pool.query(
        `SELECT api_tenant.replace_member_roles(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb, $6::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            memberId,
            JSON.stringify(body.role_ids ?? []),
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listRbacEvents(pool, accessTokenHash, tenantId, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_tenant.list_rbac_events($1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer) AS result`,
        [accessTokenHash, requestId, tenantId, params.limit, params.offset],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
