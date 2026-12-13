async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const outboxRepository = {
    enqueue(pool, values) {
        return call(
            pool,
            `SELECT system.enqueue_event(
                $1::uuid, $2::text, $3::text, $4::jsonb, $5::timestamptz, $6::integer
             ) AS result`,
            [
                values.eventId,
                values.eventType,
                values.dedupeKey,
                JSON.stringify(values.payload),
                values.availableAt ?? null,
                values.maxAttempts ?? 8,
            ],
        );
    },

    claim(pool, limit, leaseSeconds) {
        return call(
            pool,
            'SELECT system.claim_outbox_events($1::integer, $2::integer) AS result',
            [limit, leaseSeconds],
        );
    },

    claimForType(pool, limit, leaseSeconds, eventType) {
        return call(
            pool,
            'SELECT system.claim_outbox_events_for_type($1::integer, $2::integer, $3::text) AS result',
            [limit, leaseSeconds, eventType ?? null],
        );
    },

    complete(pool, eventId, leaseToken, outcome, errorCode) {
        return call(
            pool,
            `SELECT system.complete_outbox_event(
                $1::uuid, $2::uuid, $3::text, $4::text
             ) AS result`,
            [eventId, leaseToken, outcome, errorCode ?? null],
        );
    },

    recover(pool, limit) {
        return call(
            pool,
            'SELECT system.recover_expired_outbox_events($1::integer) AS result',
            [limit],
        );
    },

    listEvents(pool, accessTokenHash, requestId, params) {
        return call(
            pool,
            `SELECT api_platform.list_outbox_events(
                $1::bytea, $2::uuid, $3::integer, $4::integer, $5::text, $6::text
             ) AS result`,
            [
                accessTokenHash,
                requestId,
                params.limit,
                params.offset,
                params.status ?? null,
                params.event_type ?? null,
            ],
        );
    },

    stats(pool, accessTokenHash, requestId) {
        return call(
            pool,
            'SELECT api_platform.get_outbox_stats($1::bytea, $2::uuid) AS result',
            [accessTokenHash, requestId],
        );
    },

    getEvent(pool, accessTokenHash, requestId, eventId) {
        return call(
            pool,
            'SELECT api_platform.get_outbox_event($1::bytea, $2::uuid, $3::uuid) AS result',
            [accessTokenHash, requestId, eventId],
        );
    },

    replayEvent(pool, accessTokenHash, requestId, eventId, reason) {
        return call(
            pool,
            `SELECT api_platform.replay_outbox_event(
                $1::bytea, $2::uuid, $3::uuid, $4::text
             ) AS result`,
            [accessTokenHash, requestId, eventId, reason],
        );
    },

    validateAnnouncementEmail(pool, announcementId, tenantAnnouncementId, tenantId) {
        return call(
            pool,
            `SELECT system.validate_announcement_email(
                $1::bigint, $2::bigint, $3::bigint
             ) AS result`,
            [announcementId, tenantAnnouncementId, tenantId],
        );
    },

    validateInvitationToken(pool, invitationId, tokenHash) {
        return call(
            pool,
            'SELECT system.validate_invitation_token($1::bigint, $2::bytea) AS result',
            [invitationId, tokenHash],
        );
    },
};
