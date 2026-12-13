import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app, username) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: {
            username,
            password: process.env.DEV_PASSWORD,
            audience: 'tenant',
        },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('租户 RBAC 防提权：数据范围、成员角色与角色启用', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const suffix = `${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const actorName = `rbac_actor_${suffix}`;
    const targetName = `rbac_target_${suffix}`;
    const actorCode = `escalation_mgr_${suffix}`;
    const deptViewerCode = `dept_viewer_${suffix}`;
    const allViewerCode = `all_viewer_${suffix}`;
    const highRoleCode = `high_role_${suffix}`;
    const departmentCode = `escalation_dept_${suffix}`;
    let tenantId = null;
    let actorUserId = null;
    let targetUserId = null;
    let actorMemberId = null;
    let targetMemberId = null;
    let departmentId = null;
    const roleIds = [];

    try {
        const source = await client.query(
            `SELECT pc.password_hash
             FROM auth.password_credentials AS pc
             JOIN auth.identities AS i ON i.user_id = pc.user_id
             WHERE i.kind = 'username' AND i.normalized_value = 'devadmin'`,
        );
        assert.ok(source.rows[0], 'dev seed password hash should exist');

        const tenant = await client.query(
            `SELECT id FROM tenant.tenants WHERE code = 'dev-tenant'`,
        );
        tenantId = tenant.rows[0].id;
        const root = await client.query(
            `SELECT id FROM tenant.departments
             WHERE tenant_id = $1 AND code = 'root'`,
            [tenantId],
        );
        const rootDepartmentId = root.rows[0].id;

        const actorUser = await client.query(
            `INSERT INTO auth.users (display_name, status)
             VALUES ('RBAC 防提权测试员', 'active') RETURNING id`,
        );
        actorUserId = actorUser.rows[0].id;
        await client.query(
            `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
             VALUES ($1, 'username', $2, $2, clock_timestamp())`,
            [actorUserId, actorName],
        );
        await client.query(
            `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
            [actorUserId, source.rows[0].password_hash],
        );
        const actorMember = await client.query(
            `INSERT INTO tenant.members
                (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, 'RBAC 防提权测试员', 'active', clock_timestamp())
             RETURNING id, version`,
            [tenantId, actorUserId, rootDepartmentId],
        );
        actorMemberId = actorMember.rows[0].id;

        const targetUser = await client.query(
            `INSERT INTO auth.users (display_name, status)
             VALUES ('RBAC 目标成员', 'active') RETURNING id`,
        );
        targetUserId = targetUser.rows[0].id;
        await client.query(
            `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
             VALUES ($1, 'username', $2, $2, clock_timestamp())`,
            [targetUserId, targetName],
        );
        await client.query(
            `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
            [targetUserId, source.rows[0].password_hash],
        );
        const department = await client.query(
            `INSERT INTO tenant.departments (tenant_id, parent_id, code, name)
             VALUES ($1, $2, $3, '防提权其他部门') RETURNING id`,
            [tenantId, rootDepartmentId, departmentCode],
        );
        departmentId = department.rows[0].id;
        const targetMember = await client.query(
            `INSERT INTO tenant.members
                (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, 'RBAC 目标成员', 'active', clock_timestamp())
             RETURNING id, version`,
            [tenantId, targetUserId, departmentId],
        );
        targetMemberId = targetMember.rows[0].id;

        const adminToken = await login(app, 'devadmin');
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const permissions = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/permissions`,
            adminToken,
        );
        assert.equal(permissions.statusCode, 200, permissions.body);
        const permissionByCode = new Map(
            permissions.json().data.items.map((item) => [item.code, item.id]),
        );

        const createRole = async (code, name) => {
            const response = await call(
                'POST',
                `/api/tenant/tenants/${tenantId}/roles`,
                adminToken,
                { code, name },
            );
            assert.equal(response.statusCode, 200, response.body);
            const id = response.json().data.role_id;
            roleIds.push(id);
            return id;
        };

        const setPermissions = async (roleId, permissionsList, version) =>
            call(
                'PUT',
                `/api/tenant/tenants/${tenantId}/roles/${roleId}/permissions`,
                adminToken,
                { permissions: permissionsList, version },
            );

        const rbacManagerRoleId = await createRole(actorCode, '防提权测试角色');
        const rbacPermissions = await setPermissions(
            rbacManagerRoleId,
            [
                'tenant:role:list',
                'tenant:role:create',
                'tenant:role:update',
                'tenant:role:delete',
                'tenant:role:restore',
                'tenant:role:grant_permission',
                'tenant:role:assign',
                'tenant:permission:list',
            ].map((code) => ({ permission_id: permissionByCode.get(code), data_scope: 'none' }))
                .concat([
                    {
                        permission_id: permissionByCode.get('tenant:member:list'),
                        data_scope: 'department',
                    },
                ]),
            1,
        );
        assert.equal(rbacPermissions.statusCode, 200, rbacPermissions.body);

        const deptViewerId = await createRole(deptViewerCode, '部门范围查看者');
        const deptViewerPermissions = await setPermissions(
            deptViewerId,
            [
                {
                    permission_id: permissionByCode.get('tenant:member:list'),
                    data_scope: 'department',
                },
            ],
            1,
        );
        assert.equal(deptViewerPermissions.statusCode, 200, deptViewerPermissions.body);

        const allViewerId = await createRole(allViewerCode, '全部范围查看者');
        const allViewerPermissions = await setPermissions(
            allViewerId,
            [
                {
                    permission_id: permissionByCode.get('tenant:member:list'),
                    data_scope: 'all',
                },
            ],
            1,
        );
        assert.equal(allViewerPermissions.statusCode, 200, allViewerPermissions.body);

        const highRoleId = await createRole(highRoleCode, '高权限停用角色');
        const highPermissions = await setPermissions(
            highRoleId,
            [
                {
                    permission_id: permissionByCode.get('tenant:department:delete'),
                    data_scope: 'none',
                },
            ],
            1,
        );
        assert.equal(highPermissions.statusCode, 200, highPermissions.body);
        const disabledHigh = await call(
            'PATCH',
            `/api/tenant/tenants/${tenantId}/roles/${highRoleId}`,
            adminToken,
            {
                name: '高权限停用角色',
                description: null,
                is_enabled: false,
                version: 2,
            },
        );
        assert.equal(disabledHigh.statusCode, 200, disabledHigh.body);

        const assigned = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${actorMemberId}/roles`,
            adminToken,
            { role_ids: [rbacManagerRoleId], version: actorMember.rows[0].version },
        );
        assert.equal(assigned.statusCode, 200, assigned.body);

        const actorToken = await login(app, actorName);
        const actorCall = (method, url, payload) =>
            call(method, url, actorToken, payload);

        const allScopeEscalation = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/roles/${deptViewerId}/permissions`,
            {
                permissions: [
                    {
                        permission_id: permissionByCode.get('tenant:member:list'),
                        data_scope: 'all',
                    },
                ],
                version: 2,
            },
        );
        assert.equal(allScopeEscalation.statusCode, 403, allScopeEscalation.body);
        assert.equal(allScopeEscalation.json().code, 'PERMISSION_ESCALATION');

        const missingPermissionEscalation = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/roles/${deptViewerId}/permissions`,
            {
                permissions: [
                    {
                        permission_id: permissionByCode.get('tenant:department:delete'),
                        data_scope: 'none',
                    },
                ],
                version: 2,
            },
        );
        assert.equal(missingPermissionEscalation.statusCode, 403, missingPermissionEscalation.body);
        assert.equal(missingPermissionEscalation.json().code, 'PERMISSION_ESCALATION');

        const allowedGrant = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/roles/${deptViewerId}/permissions`,
            {
                permissions: [
                    {
                        permission_id: permissionByCode.get('tenant:member:list'),
                        data_scope: 'department',
                    },
                ],
                version: 2,
            },
        );
        assert.equal(allowedGrant.statusCode, 200, allowedGrant.body);
        assert.equal(allowedGrant.json().data.ok, true);

        const enableEscalation = await actorCall(
            'PATCH',
            `/api/tenant/tenants/${tenantId}/roles/${highRoleId}`,
            {
                name: '高权限停用角色',
                description: null,
                is_enabled: true,
                version: 3,
            },
        );
        assert.equal(enableEscalation.statusCode, 403, enableEscalation.body);
        assert.equal(enableEscalation.json().code, 'PERMISSION_ESCALATION');

        const selfChange = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${actorMemberId}/roles`,
            { role_ids: [rbacManagerRoleId], version: 2 },
        );
        assert.equal(selfChange.statusCode, 403, selfChange.body);
        assert.equal(selfChange.json().code, 'SELF_ROLE_CHANGE');

        const assignAllScope = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${targetMemberId}/roles`,
            { role_ids: [allViewerId], version: targetMember.rows[0].version },
        );
        assert.equal(assignAllScope.statusCode, 403, assignAllScope.body);
        assert.equal(assignAllScope.json().code, 'PERMISSION_ESCALATION');

        const assignOutsideScope = await actorCall(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${targetMemberId}/roles`,
            { role_ids: [deptViewerId], version: targetMember.rows[0].version },
        );
        assert.equal(assignOutsideScope.statusCode, 403, assignOutsideScope.body);
        assert.equal(assignOutsideScope.json().code, 'PERMISSION_ESCALATION');

        const ownerAssign = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${targetMemberId}/roles`,
            adminToken,
            { role_ids: [allViewerId], version: targetMember.rows[0].version },
        );
        assert.equal(ownerAssign.statusCode, 200, ownerAssign.body);
        assert.equal(ownerAssign.json().data.ok, true);

        const ownerGrantAll = await setPermissions(
            deptViewerId,
            [
                {
                    permission_id: permissionByCode.get('tenant:member:list'),
                    data_scope: 'all',
                },
            ],
            3,
        );
        assert.equal(ownerGrantAll.statusCode, 200, ownerGrantAll.body);
        assert.equal(ownerGrantAll.json().data.ok, true);
    } finally {
        if (tenantId !== null) {
            const memberIds = [actorMemberId, targetMemberId].filter(Boolean);
            if (memberIds.length > 0) {
                await client.query(
                    'DELETE FROM tenant.member_roles WHERE tenant_id = $1 AND member_id = ANY($2::bigint[])',
                    [tenantId, memberIds],
                );
                await client.query(
                    'DELETE FROM tenant.members WHERE tenant_id = $1 AND id = ANY($2::bigint[])',
                    [tenantId, memberIds],
                );
            }
            for (const roleId of roleIds) {
                await client.query(
                    'DELETE FROM tenant.role_permission_departments WHERE tenant_id = $1 AND role_id = $2',
                    [tenantId, roleId],
                );
                await client.query(
                    'DELETE FROM tenant.role_permissions WHERE tenant_id = $1 AND role_id = $2',
                    [tenantId, roleId],
                );
                await client.query(
                    'DELETE FROM tenant.member_roles WHERE tenant_id = $1 AND role_id = $2',
                    [tenantId, roleId],
                );
                await client.query(
                    'DELETE FROM tenant.roles WHERE tenant_id = $1 AND id = $2',
                    [tenantId, roleId],
                );
            }
            if (departmentId !== null) {
                await client.query(
                    'DELETE FROM tenant.departments WHERE tenant_id = $1 AND id = $2',
                    [tenantId, departmentId],
                );
            }
        }
        for (const userId of [actorUserId, targetUserId].filter(Boolean)) {
            await client.query(
                'DELETE FROM auth.refresh_tokens WHERE session_id IN (SELECT id FROM auth.sessions WHERE user_id = $1)',
                [userId],
            );
            await client.query('DELETE FROM auth.sessions WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.password_credentials WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.identities WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.users WHERE id = $1', [userId]);
        }
        await client.end();
        await app.close();
    }
});
