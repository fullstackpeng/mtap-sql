import { createHash, randomBytes, randomUUID } from 'node:crypto';

export function newRequestId() {
    return randomUUID();
}

export function createToken() {
    return randomBytes(32).toString('base64url');
}

export function tokenDigest(token) {
    return createHash('sha256').update(token, 'utf8').digest();
}

export function extractBearer(request) {
    const header = request.headers.authorization;
    if (typeof header !== 'string' || !header.startsWith('Bearer ')) {
        return null;
    }
    const token = header.slice(7).trim();
    return token.length > 0 ? token : null;
}
