import path from 'node:path';
import { AppError, mapResult } from '../../shared/errors.js';
import { encryptStorageSecret, secretHint } from './crypto.js';
import { fileRepository } from './repository.js';
import { buildObjectKey, createObjectStore } from './object-store.js';
import { sha256Hex } from './s3.js';

const EXTENSION_TYPES = new Map([
    ['.pdf', 'application/pdf'],
    ['.png', 'image/png'],
    ['.jpg', 'image/jpeg'],
    ['.jpeg', 'image/jpeg'],
    ['.webp', 'image/webp'],
    ['.txt', 'text/plain'],
    ['.md', 'text/markdown'],
    ['.csv', 'text/csv'],
    ['.doc', 'application/msword'],
    ['.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
    ['.xls', 'application/vnd.ms-excel'],
    ['.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
    ['.ppt', 'application/vnd.ms-powerpoint'],
    ['.pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation'],
    ['.zip', 'application/zip'],
]);
const BLOCKED_EXTENSIONS = new Set([
    '.html', '.htm', '.svg', '.js', '.mjs', '.cjs', '.exe', '.bat', '.cmd', '.sh',
    '.ps1', '.jar', '.msi', '.com', '.scr', '.php', '.asp', '.aspx', '.jsp',
]);

function safeName(input) {
    const base = path.basename(String(input ?? '').replaceAll('\\', '/'));
    const cleaned = base.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 200);
    if (!cleaned || cleaned === '.' || cleaned === '..') {
        throw new AppError(422, 'INVALID_ARGUMENT');
    }
    return cleaned;
}

function resolveContentType(name, supplied) {
    const extension = path.extname(name).toLowerCase();
    if (BLOCKED_EXTENSIONS.has(extension)) {
        throw new AppError(422, 'FILE_TYPE_REJECTED');
    }
    const expected = EXTENSION_TYPES.get(extension);
    if (!expected) {
        throw new AppError(422, 'FILE_TYPE_REJECTED');
    }
    if (supplied && supplied.startsWith('image/') && supplied !== expected && extension !== '.pdf') {
        // 浏览器可能给出 image/jpg 等别名；统一以扩展名映射的可信类型为准。
        return expected;
    }
    return expected;
}

function buildStorageConfig(body) {
    if (body.provider === 'local') {
        const rootPath = String(body.root_path ?? '').trim();
        if (!rootPath) throw new AppError(422, 'INVALID_ARGUMENT');
        return { root_path: rootPath };
    }
    const endpoint = String(body.endpoint ?? '').trim().replace(/\/+$/, '');
    let parsed;
    try {
        parsed = new URL(endpoint);
    } catch {
        throw new AppError(422, 'INVALID_ARGUMENT');
    }
    if (!['http:', 'https:'].includes(parsed.protocol)) {
        throw new AppError(422, 'INVALID_ARGUMENT');
    }
    const bucket = String(body.bucket ?? '').trim();
    const accessKeyId = String(body.access_key_id ?? '').trim();
    if (!bucket || !accessKeyId) throw new AppError(422, 'INVALID_ARGUMENT');
    return {
        endpoint,
        region: String(body.region ?? 'us-east-1').trim() || 'us-east-1',
        bucket,
        prefix: String(body.prefix ?? '').trim().replace(/^\/+|\/+$/g, ''),
        path_style: body.path_style !== false,
        access_key_id: accessKeyId,
    };
}

function ensureFilename(name) {
    return safeName(name);
}

export function createFileService(pools, config) {
    const maxBytes = Number.isFinite(config.files?.maxBytes)
        ? Math.min(Math.max(config.files.maxBytes, 1), 50 * 1024 * 1024)
        : 20 * 1024 * 1024;
    const {
        resolveStorage,
        putObject,
        deleteObject,
        openObject,
        testStorage: testStorageObject,
    } = createObjectStore(pools, config);

    async function validateUpload(file) {
        if (!file || !file.buffer || file.buffer.length === 0) {
            throw new AppError(422, 'INVALID_ARGUMENT');
        }
        if (file.buffer.length > maxBytes) {
            throw new AppError(422, 'FILE_TOO_LARGE');
        }
        const name = ensureFilename(file.name);
        const contentType = resolveContentType(name, file.mimeType);
        return { name, contentType, size: file.buffer.length, sha256: sha256Hex(file.buffer) };
    }

    async function storeFile({ scope, file, storage }) {
        const meta = await validateUpload(file);
        const key = buildObjectKey(scope, meta.name);
        await putObject(storage, key, file.buffer, meta.contentType);
        return {
            storageId: storage.id,
            objectKey: key,
            name: meta.name,
            contentType: meta.contentType,
            size: meta.size,
            sha256: Buffer.from(meta.sha256, 'hex'),
        };
    }

    return {
        async listStorages(hash, requestId) {
            return mapResult(await fileRepository.listStorages(pools.platform, hash, requestId));
        },

        async createStorage(hash, requestId, body) {
            const storageConfig = buildStorageConfig(body);
            const ciphertext =
                body.provider === 's3' && body.secret_access_key
                    ? encryptStorageSecret(body.secret_access_key, config.files.settingsKey)
                    : null;
            return mapResult(
                await fileRepository.createStorage(
                    pools.platform,
                    hash,
                    requestId,
                    { ...body, config: storageConfig },
                    ciphertext,
                    body.provider === 's3' ? secretHint(body.secret_access_key) : null,
                ),
            );
        },

        async updateStorage(hash, requestId, id, body) {
            const storageConfig = buildStorageConfig(body);
            const ciphertext =
                body.provider === 's3' && body.secret_access_key
                    ? encryptStorageSecret(body.secret_access_key, config.files.settingsKey)
                    : null;
            return mapResult(
                await fileRepository.updateStorage(
                    pools.platform,
                    hash,
                    requestId,
                    id,
                    { ...body, config: storageConfig },
                    ciphertext,
                    body.provider === 's3' ? secretHint(body.secret_access_key) : null,
                ),
            );
        },

        async testStorage(hash, requestId, id) {
            const auth = mapResult(
                await fileRepository.resolveStorage(pools.platform, id),
            );
            if (!auth.ok) {
                throw new AppError(404, 'STORAGE_NOT_FOUND');
            }
            const storage = await resolveStorage(Number(auth.id));
            try {
                await testStorageObject(storage);
            } catch (error) {
                throw new AppError(502, 'STORAGE_TEST_FAILED', String(error?.message ?? ''));
            }
            return { ok: true, provider: storage.provider, storage_id: String(storage.id) };
        },

        async uploadPlatform(hash, requestId, file) {
            const storage = await resolveStorage(null);
            const meta = await storeFile({ scope: 'platform/announcements', file, storage });
            try {
                return mapResult(
                    await fileRepository.registerPlatformFile(pools.platform, hash, requestId, meta),
                );
            } catch (error) {
                await deleteObject(storage, meta.objectKey).catch(() => {});
                throw error;
            }
        },

        async uploadTenant(hash, tenantId, requestId, file) {
            const storage = await resolveStorage(null);
            const meta = await storeFile({
                scope: `tenants/${tenantId}/announcements`,
                file,
                storage,
            });
            try {
                return mapResult(
                    await fileRepository.registerTenantFile(
                        pools.tenant,
                        hash,
                        tenantId,
                        requestId,
                        meta,
                    ),
                );
            } catch (error) {
                await deleteObject(storage, meta.objectKey).catch(() => {});
                throw error;
            }
        },

        async setPlatformAttachments(hash, requestId, announcementId, fileIds) {
            return mapResult(
                await fileRepository.setPlatformAttachments(
                    pools.platform,
                    hash,
                    requestId,
                    announcementId,
                    fileIds,
                ),
            );
        },

        async setTenantAttachments(hash, tenantId, requestId, announcementId, fileIds) {
            return mapResult(
                await fileRepository.setTenantAttachments(
                    pools.tenant,
                    hash,
                    tenantId,
                    requestId,
                    announcementId,
                    fileIds,
                ),
            );
        },

        async openPlatformDownload(hash, requestId, fileId) {
            const meta = mapResult(
                await fileRepository.authorizePlatformDownload(
                    pools.platform,
                    hash,
                    requestId,
                    fileId,
                ),
            );
            const storage = await resolveStorage(Number(meta.storage_id));
            const opened = await openObject(storage, meta.object_key);
            return { meta, ...opened };
        },

        async openTenantDownload(hash, tenantId, requestId, source, fileId) {
            const meta = mapResult(
                source === 'platform'
                    ? await fileRepository.authorizePlatformFileForTenant(
                        pools.tenant,
                        hash,
                        tenantId,
                        requestId,
                        fileId,
                    )
                    : await fileRepository.authorizeTenantDownload(
                        pools.tenant,
                        hash,
                        tenantId,
                        requestId,
                        fileId,
                    ),
            );
            const storage = await resolveStorage(Number(meta.storage_id));
            const opened = await openObject(storage, meta.object_key);
            return { meta, ...opened };
        },
    };
}

export function contentDisposition(name) {
    const fallback = String(name).replace(/[^\x20-\x7e]/g, '_').replace(/["\\]/g, '_');
    return `attachment; filename="${fallback}"; filename*=UTF-8''${encodeURIComponent(String(name))}`;
}
