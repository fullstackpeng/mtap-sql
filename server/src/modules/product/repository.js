function fallback(rows) {
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listProducts(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_products(
            $1::bytea, $2::uuid, $3::integer, $4::integer, $5::text, $6::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            params.limit,
            params.offset,
            params.status ?? null,
            params.keyword ?? null,
        ],
    );
    return fallback(rows);
}

export async function getProduct(pool, accessTokenHash, requestId, productId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_product($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, productId],
    );
    return fallback(rows);
}

export async function createProduct(pool, accessTokenHash, requestId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_product($1::bytea, $2::uuid, $3::text, $4::text, $5::text) AS result`,
        [accessTokenHash, requestId, body.code, body.name, body.description ?? null],
    );
    return fallback(rows);
}

export async function updateProduct(pool, accessTokenHash, requestId, productId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_product(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer
         ) AS result`,
        [accessTokenHash, requestId, productId, body.name, body.description ?? null, body.version],
    );
    return fallback(rows);
}

export async function activateProduct(pool, accessTokenHash, requestId, productId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.activate_product($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, productId, version],
    );
    return fallback(rows);
}

export async function retireProduct(pool, accessTokenHash, requestId, productId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.retire_product($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, productId, version],
    );
    return fallback(rows);
}

export async function createFeature(pool, accessTokenHash, requestId, productId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_feature(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text
         ) AS result`,
        [accessTokenHash, requestId, productId, body.code, body.name, body.description ?? null],
    );
    return fallback(rows);
}

export async function updateFeature(pool, accessTokenHash, requestId, featureId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_feature(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer
         ) AS result`,
        [accessTokenHash, requestId, featureId, body.name, body.description ?? null, body.version],
    );
    return fallback(rows);
}

export async function retireFeature(pool, accessTokenHash, requestId, featureId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.retire_feature($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, featureId, version],
    );
    return fallback(rows);
}

export async function createQuota(pool, accessTokenHash, requestId, productId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_quota(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text, $7::text, $8::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            productId,
            body.code,
            body.name,
            body.unit,
            body.meter_type,
            body.description ?? null,
        ],
    );
    return fallback(rows);
}

export async function updateQuota(pool, accessTokenHash, requestId, quotaId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_quota(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer
         ) AS result`,
        [accessTokenHash, requestId, quotaId, body.name, body.description ?? null, body.version],
    );
    return fallback(rows);
}

export async function retireQuota(pool, accessTokenHash, requestId, quotaId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.retire_quota($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, quotaId, version],
    );
    return fallback(rows);
}

export async function listPlans(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_plans(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::text, $7::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            params.productId,
            params.limit,
            params.offset,
            params.status ?? null,
            params.keyword ?? null,
        ],
    );
    return fallback(rows);
}

export async function createPlan(pool, accessTokenHash, requestId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_plan(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            Number(body.product_id),
            body.code,
            body.name,
            body.description ?? null,
        ],
    );
    return fallback(rows);
}

export async function updatePlan(pool, accessTokenHash, requestId, planId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_plan(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer
         ) AS result`,
        [accessTokenHash, requestId, planId, body.name, body.description ?? null, body.version],
    );
    return fallback(rows);
}

export async function activatePlan(pool, accessTokenHash, requestId, planId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.activate_plan($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, planId, version],
    );
    return fallback(rows);
}

export async function retirePlan(pool, accessTokenHash, requestId, planId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.retire_plan($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, planId, version],
    );
    return fallback(rows);
}

export async function listPlanVersions(pool, accessTokenHash, requestId, planId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_plan_versions(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer
         ) AS result`,
        [accessTokenHash, requestId, planId, params.limit, params.offset],
    );
    return fallback(rows);
}

export async function createPlanVersion(pool, accessTokenHash, requestId, planId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_plan_version(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer, $7::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            planId,
            body.currency,
            body.price_amount,
            body.duration_days,
            body.trial_days ?? 0,
        ],
    );
    return fallback(rows);
}

export async function getPlanVersion(pool, accessTokenHash, requestId, planVersionId) {
    const { rows } = await pool.query(
        'SELECT api_platform.get_plan_version($1::bytea, $2::uuid, $3::bigint) AS result',
        [accessTokenHash, requestId, planVersionId],
    );
    return fallback(rows);
}

export async function replacePlanEntitlements(pool, accessTokenHash, requestId, planVersionId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.replace_plan_entitlements(
            $1::bytea, $2::uuid, $3::bigint, $4::jsonb, $5::jsonb, $6::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            planVersionId,
            JSON.stringify(body.features ?? []),
            JSON.stringify(body.quotas ?? []),
            body.version,
        ],
    );
    return fallback(rows);
}

export async function publishPlanVersion(pool, accessTokenHash, requestId, planVersionId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.publish_plan_version(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::text
         ) AS result`,
        [accessTokenHash, requestId, planVersionId, body.version, body.reason ?? null],
    );
    return fallback(rows);
}

export async function retirePlanVersion(pool, accessTokenHash, requestId, planVersionId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.retire_plan_version(
            $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::text
         ) AS result`,
        [accessTokenHash, requestId, planVersionId, body.version, body.reason ?? null],
    );
    return fallback(rows);
}
