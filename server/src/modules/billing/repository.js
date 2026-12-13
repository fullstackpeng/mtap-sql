function fallback(rows) {
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listTenantSubscriptions(pool, accessTokenHash, requestId, tenantId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_tenant_subscriptions(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            params.limit,
            params.offset,
            params.status ?? null,
        ],
    );
    return fallback(rows);
}

export async function getSubscription(pool, accessTokenHash, requestId, subscriptionId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_subscription($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, subscriptionId],
    );
    return fallback(rows);
}

export async function createSubscription(pool, accessTokenHash, requestId, tenantId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_subscription(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bigint, $6::text,
            $7::uuid, $8::bytea, $9::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            tenantId,
            Number(body.product_id),
            Number(body.plan_version_id),
            body.period_type,
            body.idempotency_key,
            requestHash,
            body.reason ?? null,
        ],
    );
    return fallback(rows);
}

export async function renewSubscription(pool, accessTokenHash, requestId, subscriptionId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.renew_subscription(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::uuid, $6::bytea, $7::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            Number(body.plan_version_id),
            body.idempotency_key,
            requestHash,
            body.reason ?? null,
        ],
    );
    return fallback(rows);
}

export async function changeSubscriptionPlan(pool, accessTokenHash, requestId, subscriptionId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.change_subscription_plan(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::boolean,
            $6::uuid, $7::bytea, $8::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            Number(body.plan_version_id),
            body.immediate,
            body.idempotency_key,
            requestHash,
            body.reason ?? null,
        ],
    );
    return fallback(rows);
}

export async function changeSubscriptionStatus(pool, accessTokenHash, requestId, subscriptionId, action, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.change_subscription_status(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::uuid, $6::bytea, $7::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            action,
            body.idempotency_key,
            requestHash,
            body.reason ?? null,
        ],
    );
    return fallback(rows);
}

export async function getSubscriptionEntitlements(pool, accessTokenHash, requestId, subscriptionId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_subscription_entitlements($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, subscriptionId],
    );
    return fallback(rows);
}

export async function createEntitlementOverride(pool, accessTokenHash, requestId, subscriptionId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_entitlement_override(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::bigint,
            $6::boolean, $7::bigint, $8::boolean,
            $9::timestamptz, $10::timestamptz, $11::text, $12::uuid, $13::bytea
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            body.kind,
            Number(body.target_id),
            body.is_enabled ?? null,
            body.limit_value === null || body.limit_value === undefined ? null : body.limit_value,
            body.is_unlimited ?? null,
            body.starts_at,
            body.ends_at,
            body.reason,
            body.idempotency_key,
            requestHash,
        ],
    );
    return fallback(rows);
}

export async function revokeEntitlementOverride(pool, accessTokenHash, requestId, subscriptionId, kind, overrideId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.revoke_entitlement_override(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::bigint, $6::text,
            $7::uuid, $8::bytea
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            kind,
            overrideId,
            body.reason ?? null,
            body.idempotency_key,
            requestHash,
        ],
    );
    return fallback(rows);
}

export async function reconcileQuotaUsage(pool, accessTokenHash, requestId, subscriptionId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.reconcile_quota_usage(
            $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::bigint, $6::text,
            $7::uuid, $8::bytea
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            subscriptionId,
            Number(body.quota_id),
            body.used_value,
            body.reason,
            body.idempotency_key,
            requestHash,
        ],
    );
    return fallback(rows);
}

export async function cancelSubscriptionPeriod(pool, accessTokenHash, requestId, periodId, body, requestHash) {
    const { rows } = await pool.query(
        `SELECT api_platform.cancel_subscription_period(
            $1::bytea, $2::uuid, $3::bigint, $4::uuid, $5::bytea, $6::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            periodId,
            body.idempotency_key,
            requestHash,
            body.reason ?? null,
        ],
    );
    return fallback(rows);
}
