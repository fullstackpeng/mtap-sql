async function call(pool, sql, params) {
    const { rows } = await pool.query(sql, params);
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export const fileRepository = {
    listStorages(pool, hash, requestId) {
        return call(pool, 'SELECT api_platform.list_file_storages($1::bytea, $2::uuid) AS result', [
            hash,
            requestId,
        ]);
    },
    createStorage(pool, hash, requestId, body, ciphertext, hint) {
        return call(
            pool,
            `SELECT api_platform.create_file_storage(
                $1::bytea, $2::uuid, $3::text, $4::text, $5::jsonb, $6::bytea, $7::text, $8::boolean, $9::boolean
             ) AS result`,
            [
                hash,
                requestId,
                body.name,
                body.provider,
                JSON.stringify(body.config ?? {}),
                ciphertext,
                hint,
                Boolean(body.is_default),
                body.is_enabled !== false,
            ],
        );
    },
    updateStorage(pool, hash, requestId, id, body, ciphertext, hint) {
        return call(
            pool,
            `SELECT api_platform.update_file_storage(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::jsonb, $7::bytea, $8::text,
                $9::boolean, $10::boolean, $11::boolean, $12::integer
             ) AS result`,
            [
                hash,
                requestId,
                id,
                body.name,
                body.provider,
                JSON.stringify(body.config ?? {}),
                ciphertext,
                hint,
                Boolean(body.clear_secret),
                Boolean(body.is_default),
                body.is_enabled !== false,
                body.version,
            ],
        );
    },
    resolveStorage(pool, storageId = null) {
        return call(pool, 'SELECT system.resolve_file_storage($1::bigint) AS result', [storageId]);
    },
    registerPlatformFile(pool, hash, requestId, file) {
        return call(
            pool,
            `SELECT api_platform.register_file(
                $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::text, $7::bigint, $8::bytea
             ) AS result`,
            [
                hash,
                requestId,
                file.storageId,
                file.objectKey,
                file.name,
                file.contentType,
                file.size,
                file.sha256,
            ],
        );
    },
    registerTenantFile(pool, hash, tenantId, requestId, file) {
        return call(
            pool,
            `SELECT api_tenant.register_tenant_file(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::text, $6::text, $7::text, $8::bigint, $9::bytea
             ) AS result`,
            [
                hash,
                requestId,
                tenantId,
                file.storageId,
                file.objectKey,
                file.name,
                file.contentType,
                file.size,
                file.sha256,
            ],
        );
    },
    setPlatformAttachments(pool, hash, requestId, announcementId, fileIds) {
        return call(
            pool,
            'SELECT api_platform.set_announcement_attachments($1::bytea, $2::uuid, $3::bigint, $4::jsonb) AS result',
            [hash, requestId, announcementId, JSON.stringify(fileIds)],
        );
    },
    setTenantAttachments(pool, hash, tenantId, requestId, announcementId, fileIds) {
        return call(
            pool,
            `SELECT api_tenant.set_tenant_announcement_attachments(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint, $5::jsonb
             ) AS result`,
            [hash, requestId, tenantId, announcementId, JSON.stringify(fileIds)],
        );
    },
    authorizePlatformDownload(pool, hash, requestId, fileId) {
        return call(
            pool,
            'SELECT api_platform.authorize_file_download($1::bytea, $2::uuid, $3::bigint) AS result',
            [hash, requestId, fileId],
        );
    },
    authorizePlatformFileForTenant(pool, hash, tenantId, requestId, fileId) {
        return call(
            pool,
            `SELECT api_tenant.authorize_platform_file_download(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, fileId],
        );
    },
    authorizeTenantDownload(pool, hash, tenantId, requestId, fileId) {
        return call(
            pool,
            `SELECT api_tenant.authorize_tenant_file_download(
                $1::bytea, $2::uuid, $3::bigint, $4::bigint
             ) AS result`,
            [hash, requestId, tenantId, fileId],
        );
    },
};
