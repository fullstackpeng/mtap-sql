import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { AppError } from '../../shared/errors.js';

const ALGORITHM = 'aes-256-gcm';

function loadKey(settingsKey) {
    if (typeof settingsKey !== 'string' || settingsKey.trim() === '') {
        throw new AppError(503, 'MAIL_KEY_UNAVAILABLE');
    }
    const key = Buffer.from(settingsKey.trim(), 'base64');
    if (key.length !== 32) {
        throw new AppError(503, 'MAIL_KEY_UNAVAILABLE');
    }
    return key;
}

export function encryptMailSecret(secret, settingsKey) {
    if (typeof secret !== 'string' || secret.length === 0) {
        return null;
    }
    const key = loadKey(settingsKey);
    const iv = randomBytes(12);
    const cipher = createCipheriv(ALGORITHM, key, iv);
    const encrypted = Buffer.concat([cipher.update(secret, 'utf8'), cipher.final()]);
    const tag = cipher.getAuthTag();
    return Buffer.concat([iv, tag, encrypted]);
}

export function decryptMailSecret(ciphertext, settingsKey) {
    if (!Buffer.isBuffer(ciphertext) || ciphertext.length < 28) {
        throw new AppError(503, 'MAIL_SECRET_NOT_CONFIGURED');
    }
    const key = loadKey(settingsKey);
    const iv = ciphertext.subarray(0, 12);
    const tag = ciphertext.subarray(12, 28);
    const encrypted = ciphertext.subarray(28);
    try {
        const decipher = createDecipheriv(ALGORITHM, key, iv);
        decipher.setAuthTag(tag);
        return Buffer.concat([decipher.update(encrypted), decipher.final()]).toString('utf8');
    } catch {
        throw new AppError(503, 'MAIL_SECRET_INVALID');
    }
}
