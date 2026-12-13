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

test('租户所有者交接：发起、目标接受、角色同步与旧所有者失效', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const suffix = `${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const ownerName = `owner_handover_${suffix}`;
    const targetName = `target_handover_${suffix}`;
    const tenantCode = `handover-${suffix.replaceAll('_', '-')}`;
    let tenantId = null;
    let ownerUserId = null;
    let targetUserId = null;
    let ownerMemberId = null;
    let targetMemberId = null;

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

        ownerUserId = await createUser(ownerName, '交接原所有者');
        targetUserId = await createUser(targetName, '交接目标成员');

        const tenant = await client.query(
            `INSERT INTO tenant.tenants (code, name, status)
             VALUES ($1, '交接测试租户', 'pending') RETURNING id`,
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
            `INSERT INTO tenant.members (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, '交接原所有者', 'active', clock_timestamp())
             RETURNING id`,
            [tenantId, ownerUserId, rootId],
        );
        ownerMemberId = ownerMember.rows[0].id;
        const targetMember = await client.query(
            `INSERT INTO tenant.members (tenant_id, user_id, department_id, display_name, status, joined_at)
             VALUES ($1, $2, $3, '交接目标成员', 'active', clock_timestamp())
             RETURNING id`,
            [tenantId, targetUserId, rootId],
        );
        targetMemberId = targetMember.rows[0].id;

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
            [tenantId, targetMemberId],
        );

        const ownerToken = await login(app, ownerName);
        const targetToken = await login(app, targetName);
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const initial = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/ownership`,
            ownerToken,
        );
        assert.equal(initial.statusCode, 200, initial.body);
        assert.equal(initial.json().data.owner_member_id, String(ownerMemberId));
        assert.equal(initial.json().data.can_initiate, true);

        const selfTransfer = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/transfer`,
            ownerToken,
            { to_member_id: String(ownerMemberId) },
        );
        assert.equal(selfTransfer.statusCode, 422, selfTransfer.body);

        const initiated = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/transfer`,
            ownerToken,
            { to_member_id: String(targetMemberId) },
        );
        assert.equal(initiated.statusCode, 200, initiated.body);
        assert.equal(initiated.json().data.ok, true);

        const targetView = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/ownership`,
            targetToken,
        );
        assert.equal(targetView.statusCode, 200, targetView.body);
        assert.equal(targetView.json().data.can_accept, true);

        const wrongAcceptor = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/accept`,
            ownerToken,
        );
        assert.equal(wrongAcceptor.statusCode, 409, wrongAcceptor.body);
        assert.equal(wrongAcceptor.json().code, 'TRANSFER_UNAVAILABLE');

        const accepted = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/accept`,
            targetToken,
        );
        assert.equal(accepted.statusCode, 200, accepted.body);
        assert.equal(accepted.json().data.owner_member_id, String(targetMemberId));

        const tenantRow = await client.query(
            `SELECT owner_member_id FROM tenant.tenants WHERE id = $1`,
            [tenantId],
        );
        assert.equal(tenantRow.rows[0].owner_member_id, targetMemberId);

        const targetOwnerRole = await client.query(
            `SELECT 1 FROM tenant.member_roles AS mr
             JOIN tenant.roles AS r ON r.id = mr.role_id AND r.tenant_id = mr.tenant_id
             WHERE mr.tenant_id = $1 AND mr.member_id = $2 AND r.code = 'tenant_owner'`,
            [tenantId, targetMemberId],
        );
        assert.equal(targetOwnerRole.rowCount, 1);

        const oldOwnerRole = await client.query(
            `SELECT 1 FROM tenant.member_roles AS mr
             JOIN tenant.roles AS r ON r.id = mr.role_id AND r.tenant_id = mr.tenant_id
             WHERE mr.tenant_id = $1 AND mr.member_id = $2 AND r.code = 'tenant_owner'`,
            [tenantId, ownerMemberId],
        );
        assert.equal(oldOwnerRole.rowCount, 0);

        const oldOwnerInitiate = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/transfer`,
            ownerToken,
            { to_member_id: String(targetMemberId) },
        );
        assert.equal(oldOwnerInitiate.statusCode, 403, oldOwnerInitiate.body);
        assert.equal(oldOwnerInitiate.json().code, 'PERMISSION_DENIED');

        const newOwnerInitiate = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/transfer`,
            targetToken,
            { to_member_id: String(ownerMemberId) },
        );
        assert.equal(newOwnerInitiate.statusCode, 200, newOwnerInitiate.body);

        const cancelled = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/ownership/cancel`,
            targetToken,
        );
        assert.equal(cancelled.statusCode, 200, cancelled.body);
        assert.equal(cancelled.json().data.status, 'cancelled');

        const events = await client.query(
            `SELECT event_code FROM tenant.organization_events
             WHERE tenant_id = $1 ORDER BY id`,
            [tenantId],
        );
        for (const code of [
            'ownership.transfer_request',
            'ownership.transfer_accept',
            'ownership.transfer_cancel',
        ]) {
            assert.ok(
                events.rows.some((row) => row.event_code === code),
                `${code} event should exist`,
            );
        }
    } finally {
        if (tenantId !== null) {
            await client.query(
                'UPDATE tenant.tenants SET owner_member_id = NULL WHERE id = $1',
                [tenantId],
            );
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
        for (const userId of [ownerUserId, targetUserId].filter(Boolean)) {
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
