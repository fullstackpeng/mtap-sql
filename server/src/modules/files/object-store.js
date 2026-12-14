import { createReadStream } from 'node:fs';
import { mkdir, stat, unlink, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { Readable } from 'node:stream';
import { AppError, mapResult } from '../../shared/errors.js';
import { decryptStorageSecret } from './crypto.js';
import { fileRepository } from './repository.js';
import {
    normalizeS3Config,
    s3CheckBucket,
    s3DeleteObject,
    s3GetObject,
    s3PutObject,
} from './s3.js';

export function buildObjectKey(scope, name) {
    const now = new Date();
    const extension = path.extname(name).toLowerCase();
    const year = String(now.getUTCFullYear());
    const month = String(now.getUTCMonth() + 1).padStart(2, '0');
    return `${scope}/${year}/${month}/${randomUUID()}${extension}`;
}

export function createObjectStore(pools, config) {
    async function resolveStorage(storageId = null) {
        const result = mapResult(
            await fileRepository.resolveStorage(pools.platform, storageId ?? null),
        );
        const storage = {
            id: result.id,
            name: result.name,
            provider: result.provider,
            config: result.config ?? {},
            secretCiphertext: result.secret_ciphertext
                ? Buffer.from(result.secret_ciphertext, 'hex')
                : null,
        };
        if (storage.provider === 's3') {
            const secret = decryptStorageSecret(storage.secretCiphertext, config.files.settingsKey);
            storage.s3 = normalizeS3Config({
                ...storage.config,
                secret_access_key: secret,
            });
        } else {
            storage.rootPath = path.resolve(String(storage.config.root_path ?? ''));
            if (!storage.rootPath) throw new AppError(409, 'STORAGE_NOT_CONFIGURED');
        }
        return storage;
    }

    function localPath(storage, key) {
        const target = path.resolve(storage.rootPath, key);
        if (!target.startsWith(`${storage.rootPath}${path.sep}`)) {
            throw new AppError(422, 'INVALID_ARGUMENT');
        }
        return target;
    }

    async function putObject(storage, key, buffer, contentType) {
        if (storage.provider === 's3') {
            const scoped = storage.s3.prefix ? `${storage.s3.prefix}/${key}` : key;
            return s3PutObject(storage.s3, scoped, buffer, contentType);
        }
        const target = localPath(storage, key);
        await mkdir(path.dirname(target), { recursive: true });
        await writeFile(target, buffer);
        return { etag: null };
    }

    async function deleteObject(storage, key) {
        if (storage.provider === 's3') {
            const scoped = storage.s3.prefix ? `${storage.s3.prefix}/${key}` : key;
            await s3DeleteObject(storage.s3, scoped);
            return;
        }
        await unlink(localPath(storage, key)).catch(() => {});
    }

    async function openObject(storage, key) {
        if (storage.provider === 's3') {
            const scoped = storage.s3.prefix ? `${storage.s3.prefix}/${key}` : key;
            const result = await s3GetObject(storage.s3, scoped);
            if (!result.body) throw new AppError(502, 'STORAGE_TEST_FAILED');
            return {
                stream: Readable.fromWeb(result.body),
                contentLength: result.contentLength,
            };
        }
        const target = localPath(storage, key);
        const info = await stat(target).catch(() => null);
        if (!info?.isFile()) throw new AppError(404, 'FILE_NOT_FOUND');
        return { stream: createReadStream(target), contentLength: String(info.size) };
    }

    async function testStorage(storage) {
        if (storage.provider === 's3') {
            await s3CheckBucket(storage.s3);
            return;
        }
        await mkdir(storage.rootPath, { recursive: true });
        const probe = path.resolve(storage.rootPath, `.mtap-probe-${randomUUID()}`);
        await writeFile(probe, 'ok');
        await unlink(probe);
    }

    return { resolveStorage, putObject, deleteObject, openObject, testStorage };
}
