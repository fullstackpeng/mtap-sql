import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const enabled = Boolean(process.env.DEV_PASSWORD);

async function tenantLogin(app) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: {
            username: 'devadmin',
            password: process.env.DEV_PASSWORD,
            audience: 'tenant',
        },
    });
    assert.equal(response.statusCode, 200, response.body);
    return `Bearer ${response.json().data.access_token}`;
}

test('租户 RBAC 角色、权限与成员授权管理', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const suffix = Date.now();

    try {
        const authorization = await tenantLogin(app);
        const call = (method, url, payload) =>
            app.inject({ method, url, headers: { authorization }, payload });

        const tenants = await call('GET', '/api/tenant/tenants');
        const tenantId = tenants.json().data.tenants[0].id;

        const myPermissions = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/me/permissions`,
        );
        assert.equal(myPermissions.statusCode, 200, myPermissions.body);
        assert.ok(myPermissions.json().data.permissions.includes('tenant:role:list'));
        assert.ok(myPermissions.json().data.permissions.includes('tenant:overview:view'));

        const myMenus = await call('GET', `/api/tenant/tenants/${tenantId}/me/menus`);
        assert.equal(myMenus.statusCode, 200, myMenus.body);
        const menuCodes = [];
        const collect = (nodes) => {
            for (const node of nodes ?? []) {
                menuCodes.push(node.code);
                collect(node.children);
            }
        };
        collect(myMenus.json().data.menu_tree);
        assert.ok(menuCodes.includes('tenant.overview'));
        assert.ok(menuCodes.includes('tenant.subscription'));
        assert.ok(menuCodes.includes('tenant.rbac.roles'));

        const permissions = await call('GET', `/api/tenant/tenants/${tenantId}/permissions`);
        assert.equal(permissions.statusCode, 200, permissions.body);
        const permissionItems = permissions.json().data.items;
        assert.ok(permissionItems.some((item) => item.code === 'tenant:role:list'));
        const subscriptionPermission = permissionItems.find(
            (item) => item.code === 'tenant:subscription:list',
        );
        assert.ok(subscriptionPermission);
        const memberListPermission = permissionItems.find(
            (item) => item.code === 'tenant:member:list',
        );
        assert.equal(memberListPermission.scope_kind, 'record');

        const departments = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/departments`,
        );
        assert.equal(departments.statusCode, 200, departments.body);
        const rootDepartment = departments.json().data.items[0];
        assert.ok(rootDepartment);

        const departmentCode = `qa_dept_${suffix}`;
        const createdDepartment = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/departments`,
            {
                parent_id: rootDepartment.id,
                code: departmentCode,
                name: '测试部门',
                sort_order: 10,
            },
        );
        assert.equal(createdDepartment.statusCode, 200, createdDepartment.body);
        const departmentId = createdDepartment.json().data.department_id;

        const updatedDepartment = await call(
            'PATCH',
            `/api/tenant/tenants/${tenantId}/departments/${departmentId}`,
            {
                name: '测试部门-更新',
                sort_order: 20,
                is_enabled: true,
                version: 1,
            },
        );
        assert.equal(updatedDepartment.statusCode, 200, updatedDepartment.body);

        const movedDepartment = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/departments/${departmentId}/move`,
            { parent_id: rootDepartment.id, version: 2 },
        );
        assert.equal(movedDepartment.statusCode, 200, movedDepartment.body);

        const deletedDepartment = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/departments/${departmentId}?version=3`,
        );
        assert.equal(deletedDepartment.statusCode, 200, deletedDepartment.body);

        const restoredDepartment = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/departments/${departmentId}/restore`,
            { version: deletedDepartment.json().data.version },
        );
        assert.equal(restoredDepartment.statusCode, 200, restoredDepartment.body);

        const membersBeforeDepartment = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members`,
        );
        const ownerBeforeDepartment = membersBeforeDepartment.json().data.items[0];
        const movedMember = await call(
            'PATCH',
            `/api/tenant/tenants/${tenantId}/members/${ownerBeforeDepartment.id}/department`,
            { department_id: departmentId, version: ownerBeforeDepartment.version },
        );
        assert.equal(movedMember.statusCode, 200, movedMember.body);
        const movedBack = await call(
            'PATCH',
            `/api/tenant/tenants/${tenantId}/members/${ownerBeforeDepartment.id}/department`,
            {
                department_id: rootDepartment.id,
                version: movedMember.json().data.version,
            },
        );
        assert.equal(movedBack.statusCode, 200, movedBack.body);

        const createdPosition = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/positions`,
            {
                code: `qa_pos_${suffix}`,
                name: '测试岗位',
                sort_order: 10,
            },
        );
        assert.equal(createdPosition.statusCode, 200, createdPosition.body);
        const positionId = createdPosition.json().data.position_id;

        const assignedPosition = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${ownerBeforeDepartment.id}/positions`,
            {
                positions: [{ position_id: positionId, is_primary: true }],
                version: movedBack.json().data.version,
            },
        );
        assert.equal(assignedPosition.statusCode, 200, assignedPosition.body);

        const memberPositions = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members/${ownerBeforeDepartment.id}/positions`,
        );
        assert.equal(memberPositions.statusCode, 200, memberPositions.body);
        assert.equal(memberPositions.json().data.positions[0].id, positionId);
        assert.equal(memberPositions.json().data.positions[0].is_primary, true);

        const clearedPosition = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${ownerBeforeDepartment.id}/positions`,
            {
                positions: [],
                version: assignedPosition.json().data.version,
            },
        );
        assert.equal(clearedPosition.statusCode, 200, clearedPosition.body);

        const deletedPosition = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/positions/${positionId}?version=1`,
        );
        assert.equal(deletedPosition.statusCode, 200, deletedPosition.body);

        const deletedDepartmentAgain = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/departments/${departmentId}?version=${restoredDepartment.json().data.version}`,
        );
        assert.equal(deletedDepartmentAgain.statusCode, 200, deletedDepartmentAgain.body);

        const roles = await call('GET', `/api/tenant/tenants/${tenantId}/roles`);
        assert.equal(roles.statusCode, 200, roles.body);
        const builtinOwner = roles.json().data.items.find((item) => item.code === 'tenant_owner');
        assert.ok(builtinOwner);

        const builtinDelete = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/roles/${builtinOwner.id}?version=${builtinOwner.version}`,
        );
        assert.equal(builtinDelete.statusCode, 409, builtinDelete.body);
        assert.equal(builtinDelete.json().code, 'BUILTIN_ROLE_PROTECTED');

        const roleCode = `qa_role_${suffix}`;
        const created = await call('POST', `/api/tenant/tenants/${tenantId}/roles`, {
            code: roleCode,
            name: '测试角色',
            description: '契约测试角色',
        });
        assert.equal(created.statusCode, 200, created.body);
        const roleId = created.json().data.role_id;

        const replaced = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/roles/${roleId}/permissions`,
            {
                permissions: [
                    {
                        permission_id: subscriptionPermission.id,
                        data_scope: 'none',
                    },
                    {
                        permission_id: memberListPermission.id,
                        data_scope: 'custom_departments',
                        department_ids: [rootDepartment.id],
                    },
                ],
                version: 1,
            },
        );
        assert.equal(replaced.statusCode, 200, replaced.body);
        assert.equal(replaced.json().data.permission_count, 2);

        const rolesAfterGrant = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/roles`,
        );
        const grantedRole = rolesAfterGrant
            .json()
            .data.items.find((item) => item.id === roleId);
        const memberPermission = grantedRole.permissions.find(
            (item) => item.code === 'tenant:member:list',
        );
        assert.equal(memberPermission.data_scope, 'custom_departments');
        assert.deepEqual(memberPermission.department_ids, [rootDepartment.id]);

        const updated = await call('PATCH', `/api/tenant/tenants/${tenantId}/roles/${roleId}`, {
            name: '测试角色-更新',
            description: '更新后的描述',
            is_enabled: true,
            version: 2,
        });
        assert.equal(updated.statusCode, 200, updated.body);

        const members = await call('GET', `/api/tenant/tenants/${tenantId}/members`);
        assert.equal(members.statusCode, 200, members.body);
        const owner = members.json().data.items[0];
        assert.ok(owner);

        const memberRoles = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members/${owner.id}/roles`,
        );
        assert.equal(memberRoles.statusCode, 200, memberRoles.body);
        assert.ok(memberRoles.json().data.roles.some((role) => role.code === 'tenant_owner'));

        const ownerProtected = await call(
            'PUT',
            `/api/tenant/tenants/${tenantId}/members/${owner.id}/roles`,
            { role_ids: [], version: owner.version },
        );
        assert.equal(ownerProtected.statusCode, 403, ownerProtected.body);
        assert.equal(ownerProtected.json().code, 'OWNER_PROTECTED');

        const deleted = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/roles/${roleId}?version=3`,
        );
        assert.equal(deleted.statusCode, 200, deleted.body);

        const restored = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/roles/${roleId}/restore`,
            { version: deleted.json().data.version },
        );
        assert.equal(restored.statusCode, 200, restored.body);

        const deletedAgain = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/roles/${roleId}?version=${restored.json().data.version}`,
        );
        assert.equal(deletedAgain.statusCode, 200, deletedAgain.body);

        const events = await call('GET', `/api/tenant/tenants/${tenantId}/rbac-events`);
        assert.equal(events.statusCode, 200, events.body);
        const eventTypes = events.json().data.items.map((item) => item.event_type);
        assert.ok(eventTypes.includes('tenant.role.create'));
        assert.ok(eventTypes.includes('tenant.role.grant_permission'));
        assert.ok(eventTypes.includes('tenant.role.delete'));
    } finally {
        await app.close();
    }
});
