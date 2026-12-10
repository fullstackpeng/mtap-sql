import { hash, verify } from '@node-rs/argon2';

export async function hashPassword(password) {
    return hash(password);
}

export async function verifyPassword(storedHash, password) {
    if (typeof storedHash !== 'string' || storedHash.length === 0) {
        return false;
    }
    try {
        return await verify(storedHash, password);
    } catch {
        return false;
    }
}
