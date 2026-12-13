async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function getMailSettings(pool, accessTokenHash, requestId) {
    return call(
        pool,
        'SELECT api_platform.get_mail_settings($1::bytea, $2::uuid) AS result',
        [accessTokenHash, requestId],
    );
}

export async function updateMailSettings(pool, accessTokenHash, requestId, body, secretCiphertext) {
    return call(
        pool,
        `SELECT api_platform.update_mail_settings(
            $1::bytea, $2::uuid, $3::boolean, $4::text, $5::integer, $6::boolean,
            $7::text, $8::text, $9::text, $10::text, $11::text, $12::bytea,
            $13::boolean, $14::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            body.enabled,
            body.smtp_host,
            body.smtp_port,
            body.smtp_secure,
            body.smtp_user,
            body.from_name,
            body.from_address,
            body.reply_to ?? null,
            body.tenant_app_url,
            secretCiphertext,
            body.clear_secret === true,
            body.version,
        ],
    );
}

export async function recordMailTest(pool, accessTokenHash, requestId, status, errorCode) {
    return call(
        pool,
        'SELECT api_platform.record_mail_test($1::bytea, $2::uuid, $3::text, $4::text) AS result',
        [accessTokenHash, requestId, status, errorCode ?? null],
    );
}

export async function allowMailSend(pool, tenantId, recipient) {
    return call(pool, 'SELECT system.allow_mail_send($1::bigint, $2::text) AS result', [
        tenantId,
        recipient,
    ]);
}

export async function recordMailSend(pool, values) {
    return call(
        pool,
        `SELECT system.record_mail_send(
            $1::bigint, $2::bigint, $3::text, $4::text, $5::text, $6::text, $7::bigint
         ) AS result`,
        [
            values.tenantId ?? null,
            values.invitationId ?? null,
            values.recipient,
            values.templateCode,
            values.status,
            values.errorCode ?? null,
            values.actorUserId ?? null,
        ],
    );
}

export async function getSendSettings(pool) {
    return call(pool, 'SELECT system.get_mail_settings() AS result', []);
}
