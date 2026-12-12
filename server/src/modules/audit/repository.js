export async function listAuditEvents(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_audit_events(
            $1::bytea, $2::uuid, $3::timestamptz, $4::timestamptz, $5::text, $6::text,
            $7::integer, $8::timestamptz, $9::text, $10::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            params.from ?? null,
            params.to ?? null,
            params.event_type ?? null,
            params.outcome ?? null,
            params.limit,
            params.cursor_created ?? null,
            params.cursor_source ?? null,
            params.cursor_id ?? null,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function listSecurityEvents(pool, accessTokenHash, requestId, params) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_security_events(
            $1::bytea, $2::uuid, $3::timestamptz, $4::timestamptz, $5::text, $6::text,
            $7::integer, $8::timestamptz, $9::text
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            params.from ?? null,
            params.to ?? null,
            params.event_type ?? null,
            params.outcome ?? null,
            params.limit,
            params.cursor_created ?? null,
            params.cursor_id ?? null,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
