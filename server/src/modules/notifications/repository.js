async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const notificationRepository = {
    listPlatform(pool, accessTokenHash, requestId, params) {
        return call(
            pool,
            `SELECT api_platform.list_notifications(
                $1::bytea, $2::uuid, $3::integer, $4::integer, $5::boolean, $6::boolean
             ) AS result`,
            [
                accessTokenHash,
                requestId,
                params.limit,
                params.offset,
                params.unread_only,
                params.include_archived,
            ],
        );
    },

    unreadPlatform(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_platform.count_unread_notifications($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    readPlatform(pool, accessTokenHash, requestId, notificationId) {
        return call(
            pool,
            'SELECT api_platform.mark_notification_read($1::bytea, $2::uuid, $3::bigint) AS result',
            [accessTokenHash, requestId, notificationId],
        );
    },

    readAllPlatform(pool, accessTokenHash, requestId, untilId) {
        return call(
            pool,
            'SELECT api_platform.mark_notifications_read_all($1::bytea, $2::uuid, $3::bigint) AS result',
            [accessTokenHash, requestId, untilId],
        );
    },

    archivePlatform(pool, accessTokenHash, requestId, notificationId) {
        return call(
            pool,
            'SELECT api_platform.archive_notification($1::bytea, $2::uuid, $3::bigint) AS result',
            [accessTokenHash, requestId, notificationId],
        );
    },

    listTenant(pool, accessTokenHash, tenantId, requestId, params) {
        return call(
            pool,
            `SELECT api_tenant.list_notifications(
                $1::bytea, $2::uuid, $3::bigint, $4::integer, $5::integer, $6::boolean, $7::boolean
             ) AS result`,
            [
                accessTokenHash,
                requestId,
                tenantId,
                params.limit,
                params.offset,
                params.unread_only,
                params.include_archived,
            ],
        );
    },

    unreadTenant(pool, accessTokenHash, tenantId, requestId) {
        return call(
            pool,
            'SELECT api_tenant.count_unread_notifications($1::bytea, $2::uuid, $3::bigint) AS result',
            [accessTokenHash, requestId, tenantId],
        );
    },

    readTenant(pool, accessTokenHash, tenantId, requestId, notificationId) {
        return call(
            pool,
            `SELECT api_tenant.mark_notification_read(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [accessTokenHash, requestId, tenantId, notificationId],
        );
    },

    readAllTenant(pool, accessTokenHash, tenantId, requestId, untilId) {
        return call(
            pool,
            `SELECT api_tenant.mark_notifications_read_all(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [accessTokenHash, requestId, tenantId, untilId],
        );
    },

    archiveTenant(pool, accessTokenHash, tenantId, requestId, notificationId) {
        return call(
            pool,
            `SELECT api_tenant.archive_notification(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [accessTokenHash, requestId, tenantId, notificationId],
        );
    },
};
