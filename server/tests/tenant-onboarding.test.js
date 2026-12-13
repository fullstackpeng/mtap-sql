import assert from 'node:assert/strict';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);
process.env.MAIL_SEND_DISABLED = 'true';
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
    const ownerName = `onboard_owner_${suffix}`;
    const username = `onboard_${suffix}`;
    const email = `${username}@example.com`;
    const tenantCode = `onboard-${suffix.replaceAll('_', '-')}`;
    let tenantId = null;
    let ownerUserId = null;
    let ownerMemberId = null;
    let userId = null;
    let memberId = null;
    let invitationId = null;

    try {
        const source = await client.query(
            `SELECT pc.password_hash
             FROM auth.password_credentials AS pc
             JOIN auth.identities AS i ON i.user_id = pc.user_id
             WHERE i.kind = 'username' AND i.normalized_value = 'devadmin'`,
        );
        assert.ok(source.rows[0]);

        const ownerUser = await client.query(
            `INSERT INTO auth.users (display_name, status)
             VALUES ('开户测试所有者', 'active') RETURNING id`,
        );
        ownerUserId = ownerUser.rows[0].id;
        await client.query(
            `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
             VALUES ($1, 'username', $2, $2, clock_timestamp())`,
            [ownerUserId, ownerName],
        );
        await client.query(
            `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
            [ownerUserId, source.rows[0].password_hash],
        );

        const tenant = await client.query(
            `INSERT INTO tenant.tenants (code, name, status)
             VALUES ($1, '开户测试租户', 'pending') RETURNING id`,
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
             VALUES ($1, $2, $3, '开户测试所有者', 'active', clock_timestamp())
             RETURNING id`,
            [tenantId, ownerUserId, rootId],
        );
        ownerMemberId = ownerMember.rows[0].id;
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

        const core = await client.query(
            `SELECT p.id AS product_id, pv.id AS plan_version_id, q.id AS quota_id
             FROM product.products AS p
             JOIN product.plan_versions AS pv ON pv.product_id = p.id AND pv.status = 'published'
             JOIN product.quotas AS q ON q.product_id = p.id AND q.code = 'members'
             WHERE p.code = 'core'
             ORDER BY pv.id DESC LIMIT 1`,
        );
        assert.ok(core.rows[0], 'seed should provide a published core plan version');
        const coreRow = core.rows[0];
        const subscription = await client.query(
            `INSERT INTO billing.subscriptions (tenant_id, product_id, status)
             VALUES ($1, $2, 'open') RETURNING id`,
            [tenantId, coreRow.product_id],
        );
        await client.query(
            `INSERT INTO billing.subscription_periods
                (tenant_id, product_id, subscription_id, plan_version_id, period_type,
                 status, starts_at, ends_at, quoted_amount, currency)
             VALUES ($1, $2, $3, $4, 'standard', 'valid',
                     clock_timestamp(), clock_timestamp() + interval '30 days', 0, 'CNY')`,
            [tenantId, coreRow.product_id, subscription.rows[0].id, coreRow.plan_version_id],
        );
        await client.query(
            `INSERT INTO billing.quota_usage
                (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
             VALUES ($1, $2, $3, $4, '1970-01-01'::DATE, 1)`,
            [tenantId, coreRow.product_id, subscription.rows[0].id, coreRow.quota_id],
        );

        const adminLogin = await login(app, ownerName, process.env.DEV_PASSWORD);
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
            { target_username: username, target_email: email, allow_onboarding: true },
        );
        assert.equal(created.statusCode, 200, created.body);
        assert.equal(created.json().data.ok, true, created.body);
        assert.equal(created.json().data.account_created, true);
        assert.equal(created.json().data.account_pending, true);
        assert.equal(created.json().data.target_email, email);
        assert.equal(created.json().data.email_sent, false);
        assert.ok(created.json().data.token);
        invitationId = created.json().data.invitation_id;
        userId = Number(created.json().data.target_user_id);

        const pendingUser = await client.query(
            `SELECT u.status, pc.user_id AS password_user,
                    (SELECT verified_at FROM auth.identities
                     WHERE user_id = u.id AND kind = 'email') AS email_verified_at
             FROM auth.users AS u
             LEFT JOIN auth.password_credentials AS pc ON pc.user_id = u.id
             WHERE u.id = $1`,
            [userId],
        );
        assert.equal(pendingUser.rows[0].status, 'pending');
        assert.equal(pendingUser.rows[0].password_user, null);
        assert.equal(pendingUser.rows[0].email_verified_at, null);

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
        const emailIdentity = await client.query(
            `SELECT verified_at FROM auth.identities
             WHERE user_id = $1 AND kind = 'email'`,
            [userId],
        );
        assert.ok(emailIdentity.rows[0].verified_at);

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
        if (tenantId !== null) {
            await client.query('UPDATE tenant.tenants SET owner_member_id = NULL WHERE id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM auth.account_onboardings WHERE user_id = $1', [
                userId ?? -1,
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
            await client.query('DELETE FROM billing.quota_operations WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM billing.quota_usage WHERE tenant_id = $1', [tenantId]);
            await client.query('DELETE FROM billing.subscription_events WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM billing.subscription_periods WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM billing.subscriptions WHERE tenant_id = $1', [
                tenantId,
            ]);
            await client.query('DELETE FROM tenant.tenants WHERE id = $1', [tenantId]);
        }
        for (const id of [ownerUserId, userId].filter(Boolean)) {
            await client.query(
                'DELETE FROM auth.refresh_tokens WHERE session_id IN (SELECT id FROM auth.sessions WHERE user_id = $1)',
                [id],
            );
            await client.query('DELETE FROM auth.sessions WHERE user_id = $1', [id]);
            await client.query('DELETE FROM auth.password_credentials WHERE user_id = $1', [id]);
            await client.query('DELETE FROM auth.identities WHERE user_id = $1', [id]);
            await client.query('DELETE FROM auth.users WHERE id = $1', [id]);
        }
        await client.end();
        await app.close();
    }
});
