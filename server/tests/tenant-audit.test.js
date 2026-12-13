import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);

async function login(app, username, audience) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: { username, password: process.env.DEV_PASSWORD, audience },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('租户审计查询与平台统一审计来源', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const suffix = `${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const ownerName = `audit_owner_${suffix}`;
    const memberName = `audit_member_${suffix}`;
    const tenantCode = `audit-${suffix.replaceAll('_', '-')}`;
    const roleCode = `audit_probe_${suffix}`;
    let tenantId = null;
    let ownerUserId = null;
    let ownerMemberId = null;
    let memberUserId = null;
    let memberId = null;
    let roleId = null;

    try {
        const source = await client.query(
            `SELECT pc.password_hash
             FROM auth.password_credentials AS pc
             JOIN auth.identities AS i ON i.user_id = pc.user_id
             WHERE i.kind = 'username' AND i.normalized_value = 'devadmin'`,
        );
        assert.ok(source.rows[0]);

        const createUser = async (username, displayName) => {
            const user = await client.query(
                `INSERT INTO auth.users (display_name, status)
                 VALUES ($1, 'active') RETURNING id`,
                [displayName],
            );
            const id = user.rows[0].id;
            await client.query(
                `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
                 VALUES ($1, 'username', $2, $2, clock_timestamp())`,
                [id, username],
            );
            await client.query(
                `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
                [id, source.rows[0].password_hash],
            );
            return id;
        };

        ownerUserId = await createUser(ownerName, '审计测试所有者');
        memberUserId = await createUser(memberName, '审计权限测试员');

        const tenant = await client.query(
            `INSERT INTO tenant.tenants (code, name, status)
             VALUES ($1, '审计测试租户', 'pending') RETURNING id`,
            [tenantCode],
        );
        tenantId = tenant.rows[0].id;
        const department = await client.query(
            `INSERT INTO tenant.departments (tenant_id, parent_id, code, name)
             VALUES ($1, NULL, 'root', '总部门') RETURNING id`,
            [tenantId],
        );
        const rootId = department.rows[0].id;
        const ownerMember = await client.query(
            `INSERT INTO tenant.members
                (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, '审计测试所有者', 'active', clock_timestamp())
             RETURNING id`,
            [tenantId, ownerUserId, rootId],
        );
        ownerMemberId = ownerMember.rows[0].id;
        const member = await client.query(
            `INSERT INTO tenant.members
                (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, '审计权限测试员', 'active', clock_timestamp())
             RETURNING id`,
            [tenantId, memberUserId, rootId],
        );
        memberId = member.rows[0].id;
        await client.query(
            `UPDATE tenant.tenants
             SET owner_member_id = $2, status = 'active', activated_at = clock_timestamp()
             WHERE id = $1`,
            [tenantId, ownerMemberId],
        );
        await client.query('INSERT INTO tenant.organization_guards (tenant_id) VALUES ($1)', [
            tenantId,
        ]);
        await client.query('SELECT tenant.initialize_roles($1)', [tenantId]);
        await client.query('SELECT tenant.sync_owner_role($1)', [tenantId]);
        await client.query(
            `INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
             SELECT $1, $2, r.id FROM tenant.roles AS r
             WHERE r.tenant_id = $1 AND r.code = 'tenant_member'`,
            [tenantId, memberId],
        );

        const ownerToken = await login(app, ownerName, 'tenant');
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const createdRole = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/roles`,
            ownerToken,
            { code: roleCode, name: '审计探针角色' },
        );
        assert.equal(createdRole.statusCode, 200, createdRole.body);
        roleId = createdRole.json().data.role_id;

        const tenantAudit = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/audit-events?event_type=tenant.role.create&limit=20`,
            ownerToken,
        );
        assert.equal(tenantAudit.statusCode, 200, tenantAudit.body);
        assert.ok(
            tenantAudit
                .json()
                .data.items.some(
                    (item) =>
                        item.source_code === 'tenant.rbac_events' &&
                        item.event_type === 'tenant.role.create',
                ),
            'tenant audit should include RBAC event',
        );

        const platformToken = await login(app, 'devadmin', 'platform');
        const platformAudit = await app.inject({
            method: 'GET',
            url: `/api/platform/audit/events?event_type=tenant.role.create&limit=50`,
            headers: { authorization: `Bearer ${platformToken}` },
        });
        assert.equal(platformAudit.statusCode, 200, platformAudit.body);
        assert.ok(
            platformAudit
                .json()
                .data.items.some(
                    (item) =>
                        item.source_code === 'tenant.rbac_events' &&
                        item.event_type === 'tenant.role.create' &&
                        item.target_id === roleId,
                ),
            'platform unified audit should include tenant RBAC event',
        );

        const memberToken = await login(app, memberName, 'tenant');
        const denied = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/audit-events?limit=20`,
            memberToken,
        );
        assert.equal(denied.statusCode, 403, denied.body);
        assert.equal(denied.json().code, 'PERMISSION_DENIED');

        await client.query(
            `INSERT INTO tenant.member_roles (tenant_id, member_id, role_id)
             SELECT $1, $2, r.id FROM tenant.roles AS r
             WHERE r.tenant_id = $1 AND r.code = 'tenant_auditor'`,
            [tenantId, memberId],
        );
        const auditorAllowed = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/audit-events?limit=20`,
            memberToken,
        );
        assert.equal(auditorAllowed.statusCode, 200, auditorAllowed.body);
        assert.equal(auditorAllowed.json().data.ok, true);
    } finally {
        if (tenantId !== null) {
            await client.query('UPDATE tenant.tenants SET owner_member_id = NULL WHERE id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.organization_events WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.rbac_events WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM tenant.ownership_transfers WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.invitations WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM tenant.member_positions WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.member_roles WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM tenant.members WHERE tenant_id = $1', [tenantId]);
            await client.query(
                'DELETE FROM tenant.role_permission_departments WHERE tenant_id = $1',
                [tenantId],
            );
            await client.query('DELETE FROM tenant.role_permissions WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.roles WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM tenant.departments WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM tenant.organization_guards WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.tenants WHERE id = $1', [tenantId]);
        }
        for (const userId of [ownerUserId, memberUserId].filter(Boolean)) {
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
