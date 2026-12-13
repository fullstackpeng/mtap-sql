import { AppError, mapResult, ok } from '../../shared/errors.js';
import { createToken, extractBearer, tokenDigest } from '../../shared/tokens.js';
import {
    acceptOwnershipTransfer,
    cancelOwnershipTransfer,
    changeMemberStatus,
    createDepartment,
    createInvitation,
    createPosition,
    createRole,
    deleteDepartment,
    deletePosition,
    deleteRole,
    getEntitlements,
    getMyMembership,
    getOwnership,
    getMyMenus,
    getMyPermissions,
    getQuotaUsage,
    listAuditEvents,
    listDepartments,
    listInvitations,
    listMemberPositions,
    listMemberRoles,
    listMembers,
    listMyTenants,
    listPermissions,
    listPositions,
    listRbacEvents,
    listRoles,
    initiateOwnershipTransfer,
    listSubscriptions,
    moveDepartment,
    replaceMemberRoles,
    replaceRolePermissions,
    resendInvitation,
    restoreDepartment,
    revokeInvitation,
    restoreRole,
    setMemberPositions,
    updateDepartment,
    updateMemberDepartment,
    updatePosition,
    updateRole,
} from './repository.js';
import {
    auditQuerySchema,
    departmentCreateBodySchema,
    departmentMoveBodySchema,
    departmentParamsSchema,
    departmentUpdateBodySchema,
    invitationCreateBodySchema,
    invitationParamsSchema,
    invitationQuerySchema,
    memberDepartmentBodySchema,
    memberParamsSchema,
    memberStatusBodySchema,
    memberRolesBodySchema,
    ownershipTransferBodySchema,
    memberPositionsBodySchema,
    membershipParamsSchema,
    pageQuerySchema,
    positionCreateBodySchema,
    positionParamsSchema,
    positionUpdateBodySchema,
    roleCreateBodySchema,
    roleParamsSchema,
    rolePermissionsBodySchema,
    roleUpdateBodySchema,
    tenantResponseSchema,
    versionBodySchema,
} from './schemas.js';

function requireBearer(request) {
    const token = extractBearer(request);
    if (token === null) {
        throw new AppError(401, 'INVALID_TOKEN');
    }
    return tokenDigest(token);
}

export async function registerTenantRoutes(app, { mailService } = {}) {
    app.get(
        '/api/tenant/tenants',
        { schema: { response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listMyTenants(app.pools.tenant, requireBearer(request), request.id),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/membership',
        {
            schema: {
                params: membershipParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await getMyMembership(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/subscriptions',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: pageQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listSubscriptions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/entitlements',
        {
            schema: {
                params: membershipParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await getEntitlements(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/quota-usage',
        {
            schema: {
                params: membershipParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await getQuotaUsage(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/positions',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listPositions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/positions',
        {
            schema: {
                params: membershipParamsSchema,
                body: positionCreateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createPosition(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/positions/:pid',
        {
            schema: {
                params: positionParamsSchema,
                body: positionUpdateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updatePosition(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/positions/:pid',
        {
            schema: {
                params: positionParamsSchema,
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['version'],
                    properties: { version: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await deletePosition(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.pid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/me/permissions',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await getMyPermissions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/me/menus',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await getMyMenus(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/departments',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listDepartments(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/departments',
        {
            schema: {
                params: membershipParamsSchema,
                body: departmentCreateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/departments/:did',
        {
            schema: {
                params: departmentParamsSchema,
                body: departmentUpdateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/departments/:did/move',
        {
            schema: {
                params: departmentParamsSchema,
                body: departmentMoveBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await moveDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/departments/:did',
        {
            schema: {
                params: departmentParamsSchema,
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['version'],
                    properties: { version: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await deleteDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/departments/:did/restore',
        {
            schema: {
                params: departmentParamsSchema,
                body: versionBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await restoreDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.did),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/permissions',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listPermissions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/roles',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: pageQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listRoles(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/roles',
        {
            schema: {
                params: membershipParamsSchema,
                body: roleCreateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createRole(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/roles/:rid',
        {
            schema: {
                params: roleParamsSchema,
                body: roleUpdateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateRole(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/roles/:rid',
        {
            schema: {
                params: roleParamsSchema,
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['version'],
                    properties: { version: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await deleteRole(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/roles/:rid/restore',
        {
            schema: {
                params: roleParamsSchema,
                body: versionBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await restoreRole(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/tenant/tenants/:tid/roles/:rid/permissions',
        {
            schema: {
                params: roleParamsSchema,
                body: rolePermissionsBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await replaceRolePermissions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.rid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/ownership',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await getOwnership(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/ownership/transfer',
        {
            schema: {
                params: membershipParamsSchema,
                body: ownershipTransferBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await initiateOwnershipTransfer(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.body.to_member_id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/ownership/accept',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await acceptOwnershipTransfer(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/ownership/cancel',
        { schema: { params: membershipParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await cancelOwnershipTransfer(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/invitations',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: invitationQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listInvitations(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        status: query.status ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/invitations',
        {
            schema: {
                params: membershipParamsSchema,
                body: invitationCreateBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const token = createToken();
            const result = mapResult(
                await createInvitation(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    request.body,
                    tokenDigest(token),
                ),
            );

            let emailResult = { queued: false, sent: false, reason: 'MAIL_NOT_ATTEMPTED' };
            if (result.target_email && mailService) {
                emailResult = await mailService.queueTenantInvitation({
                    to: result.target_email,
                    tenantId: result.tenant_id,
                    invitationId: result.invitation_id,
                    tenantName: result.tenant_name,
                    inviterName: '租户管理员',
                    token,
                    expiresAt: result.expires_at,
                    accountPending: result.account_pending === true,
                });
            } else if (!result.target_email) {
                emailResult = { queued: false, sent: false, reason: 'NO_TARGET_EMAIL' };
            }

            return ok(
                {
                    ...result,
                    token,
                    email_sent: emailResult.sent ?? false,
                    email_queued: emailResult.queued ?? false,
                    email_reason: emailResult.reason ?? null,
                },
                request.id,
            );
        },
    );

    app.post(
        '/api/tenant/tenants/:tid/invitations/:iid/resend',
        {
            schema: {
                params: invitationParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const token = createToken();
            const result = mapResult(
                await resendInvitation(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.iid),
                    tokenDigest(token),
                ),
            );

            let emailResult = { sent: false, reason: 'MAIL_NOT_ATTEMPTED' };
            if (result.target_email && mailService) {
                emailResult = await mailService.queueTenantInvitation({
                    to: result.target_email,
                    tenantId: result.tenant_id,
                    invitationId: result.invitation_id,
                    tenantName: result.tenant_name,
                    inviterName: '租户管理员',
                    token,
                    expiresAt: result.expires_at,
                    accountPending: result.account_pending === true,
                });
            } else if (!result.target_email) {
                emailResult = { sent: false, reason: 'NO_TARGET_EMAIL' };
            }

            return ok(
                {
                    ...result,
                    token,
                    email_sent: emailResult.sent ?? false,
                    email_queued: emailResult.queued ?? false,
                    email_reason: emailResult.reason ?? null,
                },
                request.id,
            );
        },
    );

    app.delete(
        '/api/tenant/tenants/:tid/invitations/:iid',
        {
            schema: {
                params: invitationParamsSchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await revokeInvitation(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.iid),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/members',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: pageQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listMembers(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                        status: query.status ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.patch(
        '/api/tenant/tenants/:tid/members/:mid/department',
        {
            schema: {
                params: memberParamsSchema,
                body: memberDepartmentBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateMemberDepartment(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.mid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    for (const action of ['suspend', 'resume', 'remove']) {
        app.post(
            `/api/tenant/tenants/:tid/members/:mid/${action}`,
            {
                schema: {
                    params: memberParamsSchema,
                    body: memberStatusBodySchema,
                    response: tenantResponseSchema,
                },
            },
            async (request) => {
                const result = mapResult(
                    await changeMemberStatus(
                        app.pools.tenant,
                        requireBearer(request),
                        request.params.tid,
                        request.id,
                        Number(request.params.mid),
                        action,
                        request.body,
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.get(
        '/api/tenant/tenants/:tid/members/:mid/positions',
        { schema: { params: memberParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listMemberPositions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.mid),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/tenant/tenants/:tid/members/:mid/positions',
        {
            schema: {
                params: memberParamsSchema,
                body: memberPositionsBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await setMemberPositions(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.mid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/members/:mid/roles',
        { schema: { params: memberParamsSchema, response: tenantResponseSchema } },
        async (request) => {
            const result = mapResult(
                await listMemberRoles(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.mid),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/tenant/tenants/:tid/members/:mid/roles',
        {
            schema: {
                params: memberParamsSchema,
                body: memberRolesBodySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await replaceMemberRoles(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    Number(request.params.mid),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/rbac-events',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: pageQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listRbacEvents(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        limit: Number(query.limit ?? 20),
                        offset: Number(query.offset ?? 0),
                    },
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/tenant/tenants/:tid/audit-events',
        {
            schema: {
                params: membershipParamsSchema,
                querystring: auditQuerySchema,
                response: tenantResponseSchema,
            },
        },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listAuditEvents(
                    app.pools.tenant,
                    requireBearer(request),
                    request.params.tid,
                    request.id,
                    {
                        from: query.from ?? null,
                        to: query.to ?? null,
                        event_type: query.event_type ?? null,
                        outcome: query.outcome ?? null,
                        limit: Number(query.limit ?? 50),
                        cursor_created: query.cursor_created ?? null,
                        cursor_source: query.cursor_source ?? null,
                        cursor_id: query.cursor_id ?? null,
                    },
                ),
            );
            return ok(result, request.id);
        },
    );
}
