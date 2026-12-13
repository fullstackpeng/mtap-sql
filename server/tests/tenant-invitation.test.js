import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);
process.env.MAIL_SEND_DISABLED = 'true';

async function login(app, username, audience) {
    const response = await app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: { username, password: process.env.DEV_PASSWORD, audience },
    });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().data.access_token;
}

test('租户成员邀请签发、撤销、接受与配额消费', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    try {
        const adminToken = await login(app, 'devadmin', 'tenant');
        const call = (method, url, token, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${token}` },
                payload,
            });

        const tenants = await call('GET', '/api/tenant/tenants', adminToken);
        assert.equal(tenants.statusCode, 200, tenants.body);
        const tenant = tenants.json().data.tenants.find((item) => item.code === 'dev-tenant');
        assert.ok(tenant, 'dev-tenant should exist');
        const tenantId = tenant.id;

        const membersBefore = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members?limit=100&offset=0`,
            adminToken,
        );
        assert.equal(membersBefore.statusCode, 200, membersBefore.body);
        const existing = (membersBefore.json().data.items ?? []).find(
            (item) => item.identity?.username === 'devmember',
        );
        if (existing && existing.status !== 'removed') {
            const removed = await call(
                'POST',
                `/api/tenant/tenants/${tenantId}/members/${existing.id}/remove`,
                adminToken,
                { version: existing.version, reason: 'invitation test reset' },
            );
            assert.equal(removed.statusCode, 200, removed.body);
        }

        const memberUser = await client.query(
            `SELECT u.id, u.display_name
             FROM auth.users AS u
             JOIN auth.identities AS i ON i.user_id = u.id
             WHERE i.kind = 'username' AND i.normalized_value = 'devmember'`,
        );
        assert.ok(memberUser.rows[0], 'devmember account should be seeded');
        const memberUserId = memberUser.rows[0].id;

        const staleInvites = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/invitations?status=pending&limit=100&offset=0`,
            adminToken,
        );
        assert.equal(staleInvites.statusCode, 200, staleInvites.body);
        for (const item of staleInvites.json().data.items ?? []) {
            if (item.target_user_id === String(memberUserId)) {
                await call(
                    'DELETE',
                    `/api/tenant/tenants/${tenantId}/invitations/${item.id}`,
                    adminToken,
                );
            }
        }

        const created = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            adminToken,
            { target_username: 'devmember' },
        );
        assert.equal(created.statusCode, 200, created.body);
        assert.equal(created.json().data.ok, true, created.body);
        assert.ok(created.json().data.token);
        const invitationId = created.json().data.invitation_id;

        const listed = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/invitations?limit=20&offset=0`,
            adminToken,
        );
        assert.equal(listed.statusCode, 200, listed.body);
        const pending = listed
            .json()
            .data.items.find((item) => item.id === invitationId);
        assert.ok(pending);
        assert.equal(pending.status, 'pending');
        assert.equal(pending.target_username, 'devmember');

        const resent = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations/${invitationId}/resend`,
            adminToken,
        );
        assert.equal(resent.statusCode, 200, resent.body);
        assert.equal(resent.json().data.ok, true);
        assert.notEqual(resent.json().data.token, created.json().data.token);

        const revoked = await call(
            'DELETE',
            `/api/tenant/tenants/${tenantId}/invitations/${invitationId}`,
            adminToken,
        );
        assert.equal(revoked.statusCode, 200, revoked.body);
        assert.equal(revoked.json().data.status, 'revoked');

        const memberToken = await login(app, 'devmember', 'tenant');
        const revokedAccept = await app.inject({
            method: 'POST',
            url: '/api/auth/tenant-invitations/accept',
            headers: { authorization: `Bearer ${memberToken}` },
            payload: { token: resent.json().data.token },
        });
        assert.equal(revokedAccept.statusCode, 409, revokedAccept.body);
        assert.equal(revokedAccept.json().code, 'INVITATION_UNAVAILABLE');

        const second = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            adminToken,
            { target_username: 'devmember' },
        );
        assert.equal(second.statusCode, 200, second.body);
        const accepted = await app.inject({
            method: 'POST',
            url: '/api/auth/tenant-invitations/accept',
            headers: { authorization: `Bearer ${memberToken}` },
            payload: { token: second.json().data.token },
        });
        assert.equal(accepted.statusCode, 200, accepted.body);
        assert.equal(accepted.json().data.ok, true, accepted.body);
        assert.equal(accepted.json().data.tenant_id, String(tenantId));
        const newMemberId = accepted.json().data.member_id;
        const acceptRequestId = accepted.json().request_id;

        const replay = await app.inject({
            method: 'POST',
            url: '/api/auth/tenant-invitations/accept',
            headers: { authorization: `Bearer ${memberToken}` },
            payload: { token: second.json().data.token },
        });
        assert.equal(replay.statusCode, 409, replay.body);
        assert.equal(replay.json().code, 'INVITATION_UNAVAILABLE');

        const memberRoles = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members/${newMemberId}/roles`,
            adminToken,
        );
        assert.equal(memberRoles.statusCode, 200, memberRoles.body);
        assert.ok(
            (memberRoles.json().data.roles ?? []).some((role) => role.code === 'tenant_member'),
            'default tenant_member role should be assigned',
        );

        const quotaOperation = await client.query(
            `SELECT o.delta, o.result_used
             FROM billing.quota_operations AS o
             JOIN product.quotas AS q ON q.id = o.quota_id AND q.code = 'members'
             WHERE o.operation_key = $1`,
            [acceptRequestId],
        );
        assert.equal(quotaOperation.rowCount, 1, 'invitation accept should create quota operation');
        assert.equal(Number(quotaOperation.rows[0].delta), 1);
        assert.ok(Number(quotaOperation.rows[0].result_used) >= 1);

        const events = await client.query(
            `SELECT event_code FROM tenant.organization_events
             WHERE tenant_id = $1
             ORDER BY id DESC LIMIT 10`,
            [tenantId],
        );
        assert.ok(
            events.rows.some((row) => row.event_code === 'invitation.create'),
            'invitation.create event should exist',
        );
        assert.ok(
            events.rows.some((row) => row.event_code === 'invitation.resend'),
            'invitation.resend event should exist',
        );
        assert.ok(
            events.rows.some((row) => row.event_code === 'invitation.accept'),
            'invitation.accept event should exist',
        );

        const duplicate = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            adminToken,
            { target_username: 'devmember' },
        );
        assert.equal(duplicate.statusCode, 409, duplicate.body);
        assert.equal(duplicate.json().code, 'ALREADY_MEMBER');

        const members = await call(
            'GET',
            `/api/tenant/tenants/${tenantId}/members?limit=100&offset=0`,
            adminToken,
        );
        const joined = (members.json().data.items ?? []).find(
            (item) => item.id === newMemberId,
        );
        assert.ok(joined, 'invited member should appear in member list');
        assert.equal(joined.status, 'active');
        assert.equal(joined.identity?.username, 'devmember');

        const suspended = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/members/${newMemberId}/suspend`,
            adminToken,
            { version: joined.version },
        );
        assert.equal(suspended.statusCode, 200, suspended.body);

        const suspendedInvite = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            adminToken,
            { target_username: 'devmember' },
        );
        assert.equal(suspendedInvite.statusCode, 409, suspendedInvite.body);
        assert.equal(suspendedInvite.json().code, 'MEMBER_SUSPENDED');

        const resumed = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/members/${newMemberId}/resume`,
            adminToken,
            { version: suspended.json().data.version },
        );
        assert.equal(resumed.statusCode, 200, resumed.body);
    } finally {
        await client.end();
        await app.close();
    }
});
