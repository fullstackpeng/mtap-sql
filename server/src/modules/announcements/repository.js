async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const announcementRepository = {
    listPlatform(pool, hash, requestId, params) {
        return call(
            pool,
            'SELECT api_platform.list_announcements($1::bytea, $2::uuid, $3::integer, $4::integer, $5::text) AS result',
            [hash, requestId, params.limit, params.offset, params.status ?? null],
        );
    },
    createPlatform(pool, hash, requestId, body) {
        return call(
            pool,
            `SELECT api_platform.create_announcement(
                $1::bytea, $2::uuid, $3::text, $4::text, $5::text, $6::timestamptz,
                $7::timestamptz, $8::jsonb
             ) AS result`,
            [
                hash,
                requestId,
                body.title,
                body.body,
                body.audience,
                body.publish_at ?? null,
                body.expires_at ?? null,
                JSON.stringify(body.tenant_ids ?? []),
            ],
        );
    },
    updatePlatform(pool, hash, requestId, id, body) {
        return call(
            pool,
            `SELECT api_platform.update_announcement(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text,
                $7::timestamptz, $8::timestamptz, $9::jsonb, $10::integer
             ) AS result`,
            [
                hash,
                requestId,
                id,
                body.title,
                body.body,
                body.audience,
                body.publish_at ?? null,
                body.expires_at ?? null,
                JSON.stringify(body.tenant_ids ?? []),
                body.version,
            ],
        );
    },
    publishPlatform(pool, hash, requestId, id, version) {
        return call(
            pool,
            'SELECT api_platform.publish_announcement($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
            [hash, requestId, id, version],
        );
    },
    withdrawPlatform(pool, hash, requestId, id, version) {
        return call(
            pool,
            'SELECT api_platform.withdraw_announcement($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
            [hash, requestId, id, version],
        );
    },
    statsPlatform(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.get_announcement_stats($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    statsTenant(pool, hash, tenantId, requestId, id) {
        return call(
            pool,
            `SELECT api_tenant.get_tenant_announcement_stats(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, id],
        );
    },
    createPlatformExport(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.create_announcement_export($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    getPlatformExport(pool, hash, requestId, jobId) {
        return call(
            pool,
            'SELECT api_platform.get_announcement_export($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, jobId],
        );
    },
    createTenantExport(pool, hash, tenantId, requestId, id) {
        return call(
            pool,
            `SELECT api_tenant.create_tenant_announcement_export(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, id],
        );
    },
    getTenantExport(pool, hash, tenantId, requestId, jobId) {
        return call(
            pool,
            `SELECT api_tenant.get_tenant_announcement_export(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, jobId],
        );
    },
    emailStatsPlatform(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.get_announcement_email_stats($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    emailStatsTenant(pool, hash, tenantId, requestId, id) {
        return call(
            pool,
            `SELECT api_tenant.get_tenant_announcement_email_stats(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, id],
        );
    },
    sendEmailPlatform(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.send_announcement_email($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    sendEmailTenant(pool, hash, tenantId, requestId, id) {
        return call(
            pool,
            `SELECT api_tenant.send_tenant_announcement_email(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, id],
        );
    },
    exportPlatform(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.export_announcement_reads($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    cleanupPlatform(pool, hash, requestId) {
        return call(
            pool,
            'SELECT api_platform.cleanup_announcements($1::bytea, $2::uuid) AS result',
            [hash, requestId],
        );
    },
    exportTenant(pool, hash, tenantId, requestId, id) {
        return call(
            pool,
            `SELECT api_tenant.export_tenant_announcement_reads(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, id],
        );
    },
    feedPlatform(pool, hash, requestId) {
        return call(
            pool,
            'SELECT api_platform.list_platform_announcements($1::bytea, $2::uuid) AS result',
            [hash, requestId],
        );
    },
    readPlatform(pool, hash, requestId, id) {
        return call(
            pool,
            'SELECT api_platform.mark_announcement_read($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, id],
        );
    },
    listTenant(pool, hash, tenantId, requestId) {
        return call(
            pool,
            'SELECT api_tenant.list_announcements($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, tenantId],
        );
    },
    readTenant(pool, hash, tenantId, requestId, sourceType, id) {
        return call(
            pool,
            `SELECT api_tenant.mark_announcement_read(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::bigint
             ) AS result`,
            [hash, requestId, tenantId, sourceType, id],
        );
    },
    listTenantManaged(pool, hash, tenantId, requestId, params) {
        return call(
            pool,
            `SELECT api_tenant.list_tenant_announcements(
                $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::text
             ) AS result`,
            [hash, requestId, tenantId, params.limit, params.offset, params.status ?? null],
        );
    },
    createTenant(pool, hash, tenantId, requestId, body) {
        return call(
            pool,
            `SELECT api_tenant.create_tenant_announcement(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text,
                $6::timestamptz, $7::timestamptz
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                body.title,
                body.body,
                body.publish_at ?? null,
                body.expires_at ?? null,
            ],
        );
    },
    updateTenant(pool, hash, tenantId, requestId, id, body) {
        return call(
            pool,
            `SELECT api_tenant.update_tenant_announcement(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text,
                $7::timestamptz, $8::timestamptz, $9::integer
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                id,
                body.title,
                body.body,
                body.publish_at ?? null,
                body.expires_at ?? null,
                body.version,
            ],
        );
    },
    publishTenant(pool, hash, tenantId, requestId, id, version) {
        return call(
            pool,
            `SELECT api_tenant.publish_tenant_announcement(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, id, version],
        );
    },
    withdrawTenant(pool, hash, tenantId, requestId, id, version) {
        return call(
            pool,
            `SELECT api_tenant.withdraw_tenant_announcement(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::integer
             ) AS result`,
            [hash, requestId, tenantId, id, version],
        );
    },
};
