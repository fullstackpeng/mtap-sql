// 开发种子：仅用于本地开发，不属于生产迁移。
// 密码从 DEV_PASSWORD 环境变量读取，脚本中不保存口令。
// 唯一目标数据库由 DATABASE_MIGRATOR_URL 指定，默认指向 mtap-sql。

import { hash } from '@node-rs/argon2';
import pg from 'pg';

const { Client } = pg;
const connectionString =
    process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql';
const password = process.env.DEV_PASSWORD;
const username = 'devadmin';
const displayName = '本地开发管理员';
const tenantCode = 'dev-tenant';

if (!password) {
    console.error('请先设置 DEV_PASSWORD 环境变量后再运行开发种子。');
    process.exit(1);
}

async function main() {
    const passwordHash = await hash(password);
    const client = new Client({ connectionString });
    await client.connect();

    try {
        await client.query('BEGIN');

        const identity = await client.query(
            `SELECT user_id FROM auth.identities
             WHERE kind = 'username' AND normalized_value = $1`,
            [username],
        );

        let userId;
        if (identity.rowCount === 0) {
            const inserted = await client.query(
                `INSERT INTO auth.users (display_name, status) VALUES ($1, 'active') RETURNING id`,
                [displayName],
            );
            userId = inserted.rows[0].id;
            await client.query(
                `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
                 VALUES ($1, 'username', $2, $2, clock_timestamp())`,
                [userId, username],
            );
            await client.query(
                `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
                [userId, passwordHash],
            );
        } else {
            userId = identity.rows[0].user_id;
            await client.query(
                `UPDATE auth.password_credentials SET password_hash = $2, changed_at = clock_timestamp()
                 WHERE user_id = $1`,
                [userId, passwordHash],
            );
        }

        await client.query(
            `INSERT INTO platform.members (user_id, status)
             VALUES ($1, 'active') ON CONFLICT (user_id) DO NOTHING`,
            [userId],
        );
        await client.query(
            `INSERT INTO platform.member_roles (member_id, role_id)
             SELECT m.id, r.id FROM platform.members AS m
             CROSS JOIN platform.roles AS r
             WHERE m.user_id = $1 AND r.code = 'platform_owner'
             ON CONFLICT DO NOTHING`,
            [userId],
        );

        const tenantResult = await client.query(
            `SELECT id FROM tenant.tenants WHERE code = $1`,
            [tenantCode],
        );

        if (tenantResult.rowCount === 0) {
            const tenantInsert = await client.query(
                `INSERT INTO tenant.tenants (code, name, status) VALUES ($1, $2, 'pending') RETURNING id`,
                [tenantCode, '开发租户'],
            );
            const tenantId = tenantInsert.rows[0].id;

            const departmentInsert = await client.query(
                `INSERT INTO tenant.departments (tenant_id, parent_id, code, name)
                 VALUES ($1, NULL, 'root', '总部门') RETURNING id`,
                [tenantId],
            );
            const rootId = departmentInsert.rows[0].id;

            const memberInsert = await client.query(
                `INSERT INTO tenant.members (tenant_id, user_id, department_id, status, joined_at)
                 VALUES ($1, $2, $3, 'active', clock_timestamp()) RETURNING id`,
                [tenantId, userId, rootId],
            );
            const memberId = memberInsert.rows[0].id;

            await client.query(
                `UPDATE tenant.tenants
                 SET owner_member_id = $2, status = 'active', activated_at = clock_timestamp(),
                     version = version + 1
                 WHERE id = $1`,
                [tenantId, memberId],
            );
            await client.query(
                `INSERT INTO tenant.organization_guards (tenant_id) VALUES ($1)`,
                [tenantId],
            );
        } else {
            const tenantId = tenantResult.rows[0].id;
            await client.query(
                `INSERT INTO tenant.members (tenant_id, user_id, status, joined_at)
                 VALUES ($1, $2, 'active', clock_timestamp())
                 ON CONFLICT (tenant_id, user_id) DO UPDATE SET status = 'active'`,
                [tenantId, userId],
            );
        }

        await client.query('COMMIT');
        console.log(`开发种子完成：username=${username}，tenant=${tenantCode}`);
    } catch (error) {
        await client.query('ROLLBACK');
        throw error;
    } finally {
        await client.end();
    }
}

main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});
