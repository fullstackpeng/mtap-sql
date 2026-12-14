import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { AppError } from '../../shared/errors.js';

const ALGORITHM = 'aes-256-gcm';

function loadKey(settingsKey) {
    if (typeof settingsKey !== 'string' || settingsKey.trim() === '') {
        throw new AppError(503, 'FILE_KEY_UNAVAILABLE');
    }
    const key = Buffer.from(settingsKey.trim(), 'base64');
    if (key.length !== 32) {
        throw new AppError(503, 'FILE_KEY_UNAVAILABLE');
    }
    return key;
}

export function encryptStorageSecret(secret, settingsKey) {
    if (typeof secret !== 'string' || secret.length === 0) {
        return null;
    }
    const iv = randomBytes(12);
    const cipher = createCipheriv(ALGORITHM, loadKey(settingsKey), iv);
    const encrypted = Buffer.concat([cipher.update(secret, 'utf8'), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), encrypted]);
}

export function decryptStorageSecret(ciphertext, settingsKey) {
    if (!Buffer.isBuffer(ciphertext) || ciphertext.length < 28) {
        throw new AppError(409, 'STORAGE_NOT_CONFIGURED');
    }
    const iv = ciphertext.subarray(0, 12);
    const tag = ciphertext.subarray(12, 28);
    const encrypted = ciphertext.subarray(28);
    try {
        const decipher = createDecipheriv(ALGORITHM, loadKey(settingsKey), iv);
        decipher.setAuthTag(tag);
        return Buffer.concat([decipher.update(encrypted), decipher.final()]).toString('utf8');
    } catch {
        throw new AppError(409, 'STORAGE_NOT_CONFIGURED');
    }
}

export function secretHint(secret) {
    if (typeof secret !== 'string' || secret.length === 0) return null;
    return secret.length <= 4 ? '****' : `****${secret.slice(-4)}`;
}
