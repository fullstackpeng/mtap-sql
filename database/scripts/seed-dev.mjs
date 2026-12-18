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
            await client.query('SELECT tenant.initialize_roles($1)', [tenantId]);
            await client.query('SELECT tenant.sync_owner_role($1)', [tenantId]);
        } else {
            const tenantId = tenantResult.rows[0].id;
            await client.query(
                `INSERT INTO tenant.members (tenant_id, user_id, status, joined_at)
                 VALUES ($1, $2, 'active', clock_timestamp())
                 ON CONFLICT (tenant_id, user_id) DO UPDATE SET status = 'active'`,
                [tenantId, userId],
            );
            await client.query('SELECT tenant.initialize_roles($1)', [tenantId]);
            await client.query('SELECT tenant.sync_owner_role($1)', [tenantId]);
        }

        // 第二个开发账号：用于验证普通成员邀请接受流程。
        const memberUsername = 'devmember';
        const memberIdentity = await client.query(
            `SELECT user_id FROM auth.identities
             WHERE kind = 'username' AND normalized_value = $1`,
            [memberUsername],
        );
        if (memberIdentity.rowCount === 0) {
            const memberUser = await client.query(
                `INSERT INTO auth.users (display_name, status)
                 VALUES ('开发成员', 'active') RETURNING id`,
            );
            const memberUserId = memberUser.rows[0].id;
            await client.query(
                `INSERT INTO auth.identities (user_id, kind, value, normalized_value, verified_at)
                 VALUES ($1, 'username', $2, $2, clock_timestamp())`,
                [memberUserId, memberUsername],
            );
            await client.query(
                `INSERT INTO auth.password_credentials (user_id, password_hash) VALUES ($1, $2)`,
                [memberUserId, passwordHash],
            );
        } else {
            await client.query(
                `UPDATE auth.password_credentials SET password_hash = $2, changed_at = clock_timestamp()
                 WHERE user_id = $1`,
                [memberIdentity.rows[0].user_id, passwordHash],
            );
        }

        // 开发租户的 core 订阅与成员配额，保证邀请接受可以消费配额。
        const tenantRow = await client.query(
            'SELECT id FROM tenant.tenants WHERE code = $1',
            [tenantCode],
        );
        const tenantId = tenantRow.rows[0].id;
        const coreProduct = await client.query(
            `SELECT id FROM product.products WHERE code = 'core'`,
        );
        const coreProductId = coreProduct.rows[0].id;

        const plan = await client.query(
            `INSERT INTO product.plans (product_id, code, name, description, status)
             VALUES ($1, 'core_dev', '开发核心版', '本地开发 core 套餐', 'active')
             ON CONFLICT (product_id, code) DO UPDATE SET status = 'active'
             RETURNING id`,
            [coreProductId],
        );
        const planId = plan.rows[0].id;

        let version = await client.query(
            `SELECT id FROM product.plan_versions
             WHERE product_id = $1 AND plan_id = $2 AND status = 'published'
             ORDER BY version_no DESC LIMIT 1`,
            [coreProductId, planId],
        );
        let planVersionId;
        let newVersion = false;
        if (version.rowCount === 0) {
            const insertedVersion = await client.query(
                `INSERT INTO product.plan_versions
                    (product_id, plan_id, version_no, status, currency, price_amount,
                     duration_days, trial_days)
                 VALUES ($1, $2, 1, 'draft', 'CNY', 0, 3650, 0)
                 RETURNING id`,
                [coreProductId, planId],
            );
            planVersionId = insertedVersion.rows[0].id;
            newVersion = true;
        } else {
            planVersionId = version.rows[0].id;
        }

        const quota = await client.query(
            `SELECT id FROM product.quotas WHERE product_id = $1 AND code = 'members'`,
            [coreProductId],
        );
        if (newVersion) {
            await client.query(
                `INSERT INTO product.plan_quotas
                    (product_id, plan_version_id, quota_id, limit_value, is_unlimited)
                 VALUES ($1, $2, $3, 100, FALSE)
                 ON CONFLICT (plan_version_id, quota_id)
                 DO UPDATE SET limit_value = EXCLUDED.limit_value, is_unlimited = FALSE`,
                [coreProductId, planVersionId, quota.rows[0].id],
            );
            await client.query(
                `UPDATE product.plan_versions
                 SET status = 'published', published_at = clock_timestamp()
                 WHERE id = $1`,
                [planVersionId],
            );
        }

        const subscription = await client.query(
            `INSERT INTO billing.subscriptions (tenant_id, product_id, status)
             VALUES ($1, $2, 'open')
             ON CONFLICT (tenant_id, product_id) DO UPDATE SET status = 'open'
             RETURNING id, status`,
            [tenantId, coreProductId],
        );
        const subscriptionId = subscription.rows[0].id;

        const period = await client.query(
            `SELECT id FROM billing.subscription_periods
             WHERE subscription_id = $1 AND status = 'valid'
               AND starts_at <= clock_timestamp() AND clock_timestamp() < ends_at
             LIMIT 1`,
            [subscriptionId],
        );
        if (period.rowCount === 0) {
            await client.query(
                `INSERT INTO billing.subscription_periods
                    (tenant_id, product_id, subscription_id, plan_version_id, period_type,
                     status, starts_at, ends_at, quoted_amount, currency)
                 VALUES ($1, $2, $3, $4, 'standard', 'valid',
                         clock_timestamp(), clock_timestamp() + interval '3650 days', 0, 'CNY')`,
                [tenantId, coreProductId, subscriptionId, planVersionId],
            );
        }

        await client.query(
            `INSERT INTO billing.quota_usage
                (tenant_id, product_id, subscription_id, quota_id, bucket_start, used_value)
             VALUES ($1, $2, $3, $4, '1970-01-01'::DATE,
                     (SELECT count(*) FROM tenant.members
                      WHERE tenant_id = $1 AND status = 'active'))
             ON CONFLICT (tenant_id, subscription_id, quota_id, bucket_start)
             DO UPDATE SET used_value = GREATEST(billing.quota_usage.used_value, EXCLUDED.used_value)`,
            [tenantId, coreProductId, subscriptionId, quota.rows[0].id],
        );

        // 开发租户的 IoT 产品订阅：本地联调直接启用 iot_management 功能。
        const iotProduct = await client.query(
            `SELECT id FROM product.products WHERE code = 'iot'`,
        );
        if (iotProduct.rowCount === 0) {
            throw new Error('缺少 IoT 产品种子，请先执行迁移 V077。');
        }
        const iotProductId = iotProduct.rows[0].id;
        const iotFeature = await client.query(
            `SELECT id FROM product.features
             WHERE product_id = $1 AND code IN ('iot_management', 'iot_processing', 'iot_alerting')`,
            [iotProductId],
        );
        if (iotFeature.rowCount < 3) {
            throw new Error('缺少 IoT 功能种子，请先执行迁移 V077/V081。');
        }
        const iotFeatureIds = iotFeature.rows.map((row) => row.id);
        const iotPlan = await client.query(
            `INSERT INTO product.plans (product_id, code, name, description, status)
             VALUES ($1, 'iot_dev', '开发 IoT 版', '本地开发 IoT 套餐', 'active')
             ON CONFLICT (product_id, code) DO UPDATE SET status = 'active'
             RETURNING id`,
            [iotProductId],
        );
        const iotPlanId = iotPlan.rows[0].id;
        let iotVersion = await client.query(
            `SELECT id FROM product.plan_versions
             WHERE product_id = $1 AND plan_id = $2 AND status = 'published'
             ORDER BY version_no DESC LIMIT 1`,
            [iotProductId, iotPlanId],
        );
        let iotPlanVersionId;
        let newIotVersion = false;
        if (iotVersion.rowCount === 0) {
            const insertedVersion = await client.query(
                `INSERT INTO product.plan_versions
                    (product_id, plan_id, version_no, status, currency, price_amount,
                     duration_days, trial_days)
                 VALUES ($1, $2, 1, 'draft', 'CNY', 0, 3650, 0)
                 RETURNING id`,
                [iotProductId, iotPlanId],
            );
            iotPlanVersionId = insertedVersion.rows[0].id;
            newIotVersion = true;
        } else {
            iotPlanVersionId = iotVersion.rows[0].id;
        }
        if (newIotVersion) {
            for (const featureId of iotFeatureIds) {
                await client.query(
                    `INSERT INTO product.plan_features
                        (product_id, plan_version_id, feature_id, is_enabled)
                     VALUES ($1, $2, $3, TRUE)
                     ON CONFLICT (plan_version_id, feature_id)
                     DO UPDATE SET is_enabled = TRUE`,
                    [iotProductId, iotPlanVersionId, featureId],
                );
            }
            await client.query(
                `UPDATE product.plan_versions
                 SET status = 'published', published_at = clock_timestamp()
                 WHERE id = $1`,
                [iotPlanVersionId],
            );
        }

        const iotSubscription = await client.query(
            `INSERT INTO billing.subscriptions (tenant_id, product_id, status)
             VALUES ($1, $2, 'open')
             ON CONFLICT (tenant_id, product_id) DO UPDATE SET status = 'open'
             RETURNING id`,
            [tenantId, iotProductId],
        );
        const iotSubscriptionId = iotSubscription.rows[0].id;
        const iotPeriod = await client.query(
            `SELECT id FROM billing.subscription_periods
             WHERE subscription_id = $1 AND status = 'valid'
               AND starts_at <= clock_timestamp() AND clock_timestamp() < ends_at
             LIMIT 1`,
            [iotSubscriptionId],
        );
        if (iotPeriod.rowCount === 0) {
            await client.query(
                `INSERT INTO billing.subscription_periods
                    (tenant_id, product_id, subscription_id, plan_version_id, period_type,
                     status, starts_at, ends_at, quoted_amount, currency)
                 VALUES ($1, $2, $3, $4, 'standard', 'valid',
                         clock_timestamp(), clock_timestamp() + interval '3650 days', 0, 'CNY')`,
                [tenantId, iotProductId, iotSubscriptionId, iotPlanVersionId],
            );
        }

        await client.query('COMMIT');
        console.log(
            `开发种子完成：username=${username}，member=${memberUsername}，tenant=${tenantCode}`,
        );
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
