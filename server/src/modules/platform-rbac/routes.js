import { createHash, randomBytes } from 'node:crypto';
import { hashPassword } from '../../shared/password.js';
import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { envelopeSchema } from '../../shared/errors.js';
import { listMembers, listPermissions, listRoles } from './repository.js';
import {
    acceptInvitation,
    changeMemberStatus,
    inviteMember,
    listInvitations,
    memberCandidates,
    revokeInvitation,
} from './member-repository.js';
import { listMenus } from './menu-repository.js';
import {
    changeMemberRole,
    createGlobalAccount,
    createRole,
    deleteRole,
    replaceRolePermissions,
    updateRole,
} from './admin-repository.js';

const responseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    404: envelopeSchema,
    409: envelopeSchema,
    422: envelopeSchema,
    500: envelopeSchema,
};

const listQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
        status: { type: 'string', enum: ['pending', 'active', 'suspended', 'removed'] },
    },
};

const pageQuerySchema = {
    type: 'object',
    additionalProperties: false,
    properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
        offset: { type: 'integer', minimum: 0 },
    },
};

function requireTokenHash(request) {
    const token = extractBearer(request);
    if (token === null) throw new AppError(401, 'INVALID_TOKEN');
    return tokenDigest(token);
}

export async function registerPlatformRbacRoutes(app) {
    app.get(
        '/api/platform/members',
        { schema: { querystring: listQuerySchema, response: responseSchema } },
        async (request) => {
            const query = request.query ?? {};
            const result = mapResult(
                await listMembers(app.pools.platform, requireTokenHash(request), request.id, {
                    limit: Number(query.limit ?? 20),
                    offset: Number(query.offset ?? 0),
                    status: query.status ?? null,
                }),
            );
            return ok(result, request.id);
        },
    );

    const memberIdParams = {
        type: 'object',
        additionalProperties: false,
        required: ['id'],
        properties: { id: { type: 'string', pattern: '^[1-9][0-9]*$' } },
    };

    const statusBody = {
        type: 'object',
        additionalProperties: false,
        properties: { version: { type: 'integer', minimum: 1 } },
    };

    for (const [action, status] of [
        ['suspend', 'suspended'],
        ['resume', 'active'],
        ['remove', 'removed'],
    ]) {
        app.post(
            `/api/platform/members/:id/${action}`,
            { schema: { params: memberIdParams, body: statusBody, response: responseSchema } },
            async (request) => {
                const result = mapResult(
                    await changeMemberStatus(
                        app.pools.platform,
                        requireTokenHash(request),
                        request.id,
                        Number(request.params.id),
                        status,
                        request.body?.version,
                    ),
                );
                return ok(result, request.id);
            },
        );
    }

    app.get(
        '/api/platform/invitations',
        { schema: { querystring: pageQuerySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listInvitations(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/invitations',
        {
            schema: {
                body: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['target_user_id'],
                    properties: { target_user_id: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const tokenHash = createHash('sha256').update(randomBytes(32)).digest();
            const result = mapResult(
                await inviteMember(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.body.target_user_id),
                    tokenHash,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/member-candidates',
        { schema: { response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await memberCandidates(app.pools.platform, requireTokenHash(request), request.id),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/invitations/:id/accept',
        { schema: { params: memberIdParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await acceptInvitation(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/invitations/:id/revoke',
        { schema: { params: memberIdParams, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await revokeInvitation(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/accounts',
        {
            schema: {
                body: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['display_name', 'username', 'password'],
                    properties: {
                        display_name: { type: 'string', minLength: 1, maxLength: 100 },
                        username: { type: 'string', minLength: 3, maxLength: 64 },
                        password: { type: 'string', minLength: 8, maxLength: 128 },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const passwordHash = await hashPassword(request.body.password);
            const result = mapResult(
                await createGlobalAccount(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    request.body,
                    passwordHash,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/roles',
        {
            schema: {
                body: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['code', 'name'],
                    properties: {
                        code: { type: 'string', minLength: 3, maxLength: 64 },
                        name: { type: 'string', minLength: 1, maxLength: 100 },
                        description: { type: ['string', 'null'], maxLength: 300 },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await createRole(app.pools.platform, requireTokenHash(request), request.id, request.body),
            );
            return ok(result, request.id);
        },
    );

    const roleIdParams = {
        type: 'object',
        additionalProperties: false,
        required: ['id'],
        properties: { id: { type: 'string', pattern: '^[1-9][0-9]*$' } },
    };

    app.patch(
        '/api/platform/roles/:id',
        {
            schema: {
                params: roleIdParams,
                body: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['name', 'version'],
                    properties: {
                        name: { type: 'string', minLength: 1, maxLength: 100 },
                        description: { type: ['string', 'null'], maxLength: 300 },
                        is_enabled: { type: 'boolean' },
                        version: { type: 'integer', minimum: 1 },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await updateRole(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    request.body,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/platform/roles/:id',
        {
            schema: {
                params: roleIdParams,
                querystring: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['version'],
                    properties: { version: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await deleteRole(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    Number(request.query.version),
                ),
            );
            return ok(result, request.id);
        },
    );

    app.put(
        '/api/platform/roles/:id/permissions',
        {
            schema: {
                params: roleIdParams,
                body: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['permission_ids', 'version'],
                    properties: {
                        permission_ids: { type: 'array', items: { type: 'string', pattern: '^[1-9][0-9]*$' } },
                        version: { type: 'integer', minimum: 1 },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await replaceRolePermissions(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    request.body.permission_ids.map(Number),
                    request.body.version,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.post(
        '/api/platform/members/:id/roles/:roleId',
        {
            schema: {
                params: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['id', 'roleId'],
                    properties: {
                        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                        roleId: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await changeMemberRole(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    Number(request.params.roleId),
                    true,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.delete(
        '/api/platform/members/:id/roles/:roleId',
        {
            schema: {
                params: {
                    type: 'object',
                    additionalProperties: false,
                    required: ['id', 'roleId'],
                    properties: {
                        id: { type: 'string', pattern: '^[1-9][0-9]*$' },
                        roleId: { type: 'string', pattern: '^[1-9][0-9]*$' },
                    },
                },
                response: responseSchema,
            },
        },
        async (request) => {
            const result = mapResult(
                await changeMemberRole(
                    app.pools.platform,
                    requireTokenHash(request),
                    request.id,
                    Number(request.params.id),
                    Number(request.params.roleId),
                    false,
                ),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/menus',
        { schema: { querystring: pageQuerySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listMenus(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/roles',
        { schema: { querystring: pageQuerySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listRoles(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );

    app.get(
        '/api/platform/permissions',
        { schema: { querystring: pageQuerySchema, response: responseSchema } },
        async (request) => {
            const result = mapResult(
                await listPermissions(app.pools.platform, requireTokenHash(request), request.id, request.query ?? {}),
            );
            return ok(result, request.id);
        },
    );
}
