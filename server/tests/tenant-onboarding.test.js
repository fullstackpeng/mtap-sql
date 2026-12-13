import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);
const onboardingPassword = 'Onboard@123456';

async function login(app, username, password, audience = 'tenant') {
    return app.inject({
        method: 'POST',
        url: '/api/auth/login',
        payload: { username, password, audience },
    });
}

test('租户邀请受控开户：待激活账号、设置密码与加入租户', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const suffix = `${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const username = `onboard_${suffix}`;
    let tenantId = null;
    let userId = null;
    let memberId = null;
    let invitationId = null;

    try {
        const tenant = await client.query(
            `SELECT id FROM tenant.tenants WHERE code = 'dev-tenant'`,
        );
        tenantId = tenant.rows[0].id;

        const adminLogin = await login(app, 'devadmin', process.env.DEV_PASSWORD);
        assert.equal(adminLogin.statusCode, 200, adminLogin.body);
        const adminToken = adminLogin.json().data.access_token;
        const call = (method, url, payload) =>
            app.inject({
                method,
                url,
                headers: { authorization: `Bearer ${adminToken}` },
                payload,
            });

        const emailAttempt = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            {
                target_username: `${username}@example.com`,
                allow_onboarding: true,
            },
        );
        assert.equal(emailAttempt.statusCode, 422, emailAttempt.body);
        assert.equal(emailAttempt.json().code, 'ONBOARDING_REQUIRES_USERNAME');

        const notFound = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            { target_username: username, allow_onboarding: false },
        );
        assert.equal(notFound.statusCode, 404, notFound.body);
        assert.equal(notFound.json().code, 'TARGET_NOT_FOUND');

        const created = await call(
            'POST',
            `/api/tenant/tenants/${tenantId}/invitations`,
            { target_username: username, allow_onboarding: true },
        );
        assert.equal(created.statusCode, 200, created.body);
        assert.equal(created.json().data.ok, true, created.body);
        assert.equal(created.json().data.account_created, true);
        assert.equal(created.json().data.account_pending, true);
        assert.ok(created.json().data.token);
        invitationId = created.json().data.invitation_id;
        userId = Number(created.json().data.target_user_id);

        const pendingUser = await client.query(
            `SELECT u.status, pc.user_id AS password_user
             FROM auth.users AS u
             LEFT JOIN auth.password_credentials AS pc ON pc.user_id = u.id
             WHERE u.id = $1`,
            [userId],
        );
        assert.equal(pendingUser.rows[0].status, 'pending');
        assert.equal(pendingUser.rows[0].password_user, null);

        const pendingLogin = await login(app, username, onboardingPassword);
        assert.equal(pendingLogin.statusCode, 401, pendingLogin.body);

        const onboarding = await app.inject({
            method: 'POST',
            url: '/api/auth/onboarding/complete',
            payload: {
                token: created.json().data.token,
                password: onboardingPassword,
                display_name: '受控开户测试员',
            },
        });
        assert.equal(onboarding.statusCode, 200, onboarding.body);
        assert.equal(onboarding.json().data.ok, true, onboarding.body);
        assert.equal(onboarding.json().data.username, username);
        assert.equal(onboarding.json().data.tenant_id, String(tenantId));
        memberId = onboarding.json().data.member_id;

        const activated = await client.query(
            `SELECT u.status, pc.password_hash
             FROM auth.users AS u
             JOIN auth.password_credentials AS pc ON pc.user_id = u.id
             WHERE u.id = $1`,
            [userId],
        );
        assert.equal(activated.rows[0].status, 'active');
        assert.match(activated.rows[0].password_hash, /^\$argon2id\$/);

        const member = await client.query(
            `SELECT status, display_name FROM tenant.members WHERE id = $1`,
            [memberId],
        );
        assert.equal(member.rows[0].status, 'active');
        assert.equal(member.rows[0].display_name, '受控开户测试员');

        const role = await client.query(
            `SELECT r.code FROM tenant.member_roles AS mr
             JOIN tenant.roles AS r ON r.id = mr.role_id AND r.tenant_id = mr.tenant_id
             WHERE mr.tenant_id = $1 AND mr.member_id = $2`,
            [tenantId, memberId],
        );
        assert.ok(role.rows.some((row) => row.code === 'tenant_member'));

        const invitation = await client.query(
            `SELECT status FROM tenant.invitations WHERE id = $1`,
            [invitationId],
        );
        assert.equal(invitation.rows[0].status, 'accepted');

        const onboardingRow = await client.query(
            `SELECT status FROM auth.account_onboardings WHERE invitation_id = $1`,
            [invitationId],
        );
        assert.equal(onboardingRow.rows[0].status, 'completed');

        const replay = await app.inject({
            method: 'POST',
            url: '/api/auth/onboarding/complete',
            payload: {
                token: created.json().data.token,
                password: onboardingPassword,
                display_name: '受控开户测试员',
            },
        });
        assert.equal(replay.statusCode, 409, replay.body);
        assert.equal(replay.json().code, 'ONBOARDING_UNAVAILABLE');

        const loginAfter = await login(app, username, onboardingPassword);
        assert.equal(loginAfter.statusCode, 200, loginAfter.body);
        assert.ok(loginAfter.json().data.access_token);

        const membership = await app.inject({
            method: 'GET',
            url: `/api/tenant/tenants/${tenantId}/membership`,
            headers: {
                authorization: `Bearer ${loginAfter.json().data.access_token}`,
            },
        });
        assert.equal(membership.statusCode, 200, membership.body);
        assert.equal(membership.json().data.ok, true);
    } finally {
        if (tenantId !== null && memberId !== null) {
            const memberRow = await client.query(
                'SELECT version FROM tenant.members WHERE id = $1',
                [memberId],
            );
            if (memberRow.rowCount === 1) {
                try {
                    const adminLogin = await login(app, 'devadmin', process.env.DEV_PASSWORD);
                    if (adminLogin.statusCode === 200) {
                        await app.inject({
                            method: 'POST',
                            url: `/api/tenant/tenants/${tenantId}/members/${memberId}/remove`,
                            headers: {
                                authorization: `Bearer ${adminLogin.json().data.access_token}`,
                            },
                            payload: {
                                version: memberRow.rows[0].version,
                                reason: 'onboarding test cleanup',
                            },
                        });
                    }
                } catch {
                    // 清理失败不覆盖测试结论。
                }
            }
        }
        if (tenantId !== null && memberId !== null) {
            await client.query(
                'DELETE FROM tenant.organization_events WHERE tenant_id = $1 AND (actor_member_id = $2 OR target_id = $2)',
                [tenantId, memberId],
            );
            await client.query('DELETE FROM tenant.member_roles WHERE tenant_id = $1 AND member_id = $2', [
                tenantId,
                memberId,
            ]);
            await client.query('DELETE FROM tenant.member_positions WHERE tenant_id = $1 AND member_id = $2', [
                tenantId,
                memberId,
            ]);
            await client.query('DELETE FROM tenant.members WHERE tenant_id = $1 AND id = $2', [
                tenantId,
                memberId,
            ]);
        }
        if (userId !== null) {
            await client.query('DELETE FROM auth.account_onboardings WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM tenant.invitations WHERE target_user_id = $1', [userId]);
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
