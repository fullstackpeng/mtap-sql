async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const exportRepository = {
    getJob(pool, jobId) {
        return call(pool, 'SELECT system.get_export_job($1::bigint) AS result', [jobId]);
    },
    start(pool, jobId) {
        return call(pool, 'SELECT system.start_export_job($1::bigint) AS result', [jobId]);
    },
    fail(pool, jobId, errorCode) {
        return call(pool, 'SELECT system.fail_export_job($1::bigint, $2::text) AS result', [
            jobId,
            errorCode,
        ]);
    },
    finish(pool, jobId, file) {        return call(
            pool,
            `SELECT system.finish_export_job(
                $1::bigint, $2::bigint, $3::text, $4::text, $5::text, $6::bigint, $7::bytea
             ) AS result`,
            [
                jobId,
                file.storageId,
                file.objectKey,
                file.name,
                file.contentType,
                file.size,
                file.sha256,
            ],
        );
    },
    platformReads(pool, announcementId) {
        return call(pool, 'SELECT system.announcement_read_details($1::bigint, 100000) AS result', [
            announcementId,
        ]);
    },
    tenantReads(pool, tenantId, announcementId) {
        return call(
            pool,
            'SELECT system.tenant_announcement_read_details($1::bigint, $2::bigint, 100000) AS result',
            [tenantId, announcementId],
        );
    },
    notifyReady(pool, jobId, retentionDays) {
        return call(pool, 'SELECT system.notify_export_ready($1::bigint, $2::integer) AS result', [
            jobId,
            retentionDays,
        ]);
    },
    listExpired(pool, retentionDays, limit) {
        return call(
            pool,
            'SELECT system.list_expired_export_jobs($1::integer, $2::integer) AS result',
            [retentionDays, limit],
        );
    },
    completeCleanup(pool, jobId) {
        return call(pool, 'SELECT system.complete_export_cleanup($1::bigint) AS result', [jobId]);
    },
};
