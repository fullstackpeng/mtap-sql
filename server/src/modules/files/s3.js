import { createHash, createHmac } from 'node:crypto';

const EMPTY_SHA256 = createHash('sha256').update('').digest('hex');

function rfc3986(value) {
    return encodeURIComponent(value).replace(
        /[!'()*]/g,
        (char) => `%${char.charCodeAt(0).toString(16).toUpperCase()}`,
    );
}

function sha256Hex(data) {
    return createHash('sha256').update(data).digest('hex');
}

function hmac(key, value, encoding) {
    return createHmac('sha256', key).update(value).digest(encoding);
}

export function normalizeS3Config(raw) {
    const config = raw ?? {};
    return {
        endpoint: String(config.endpoint ?? '').replace(/\/+$/, ''),
        region: String(config.region || 'us-east-1'),
        bucket: String(config.bucket ?? ''),
        prefix: String(config.prefix ?? '').replace(/^\/+|\/+$/g, ''),
        pathStyle: config.path_style !== false,
        accessKeyId: String(config.access_key_id ?? ''),
        secretAccessKey: String(config.secret_access_key ?? ''),
        sessionToken: config.session_token ? String(config.session_token) : null,
    };
}

export function buildObjectTarget(storage, key) {
    const base = new URL(storage.endpoint);
    const host = storage.pathStyle ? base.host : `${storage.bucket}.${base.host}`;
    let pathname = base.pathname.replace(/\/+$/, '');
    if (storage.pathStyle) {
        pathname += `/${rfc3986(storage.bucket)}`;
    }
    if (key) {
        pathname += `/${key.split('/').map(rfc3986).join('/')}`;
    }
    if (!pathname) pathname = '/';
    return { host, pathname, url: `${base.protocol}//${host}${pathname}` };
}

export function signS3Request(storage, { method, key = null, payloadHash = EMPTY_SHA256, contentType }) {
    const { host, pathname, url } = buildObjectTarget(storage, key);
    const target = new URL(url);
    const now = new Date();
    const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, '');
    const dateStamp = amzDate.slice(0, 8);

    const headers = {
        host,
        'x-amz-content-sha256': payloadHash,
        'x-amz-date': amzDate,
    };
    if (contentType) headers['content-type'] = contentType;
    if (storage.sessionToken) headers['x-amz-security-token'] = storage.sessionToken;

    const signedHeaderNames = Object.keys(headers).sort();
    const canonicalHeaders = signedHeaderNames
        .map((name) => `${name}:${String(headers[name]).trim()}\n`)
        .join('');
    const signedHeaders = signedHeaderNames.join(';');

    const canonicalRequest = [
        method,
        pathname || '/',
        target.searchParams.toString(),
        canonicalHeaders,
        signedHeaders,
        payloadHash,
    ].join('\n');

    const scope = `${dateStamp}/${storage.region}/s3/aws4_request`;
    const stringToSign = [
        'AWS4-HMAC-SHA256',
        amzDate,
        scope,
        sha256Hex(canonicalRequest),
    ].join('\n');

    const dateKey = hmac(`AWS4${storage.secretAccessKey}`, dateStamp);
    const regionKey = hmac(dateKey, storage.region);
    const serviceKey = hmac(regionKey, 's3');
    const signingKey = hmac(serviceKey, 'aws4_request');
    const signature = hmac(signingKey, stringToSign, 'hex');

    return {
        url: target.toString(),
        headers: {
            ...headers,
            authorization:
                `AWS4-HMAC-SHA256 Credential=${storage.accessKeyId}/${scope}, ` +
                `SignedHeaders=${signedHeaders}, Signature=${signature}`,
        },
    };
}

async function readError(response) {
    try {
        const text = await response.text();
        return text.slice(0, 300);
    } catch {
        return '';
    }
}

export async function s3PutObject(storage, key, body, contentType) {
    const payloadHash = sha256Hex(body);
    const signed = signS3Request(storage, {
        method: 'PUT',
        key,
        payloadHash,
        contentType,
    });
    const response = await fetch(signed.url, {
        method: 'PUT',
        headers: signed.headers,
        body,
    });
    if (!response.ok) {
        throw new Error(`S3_PUT_FAILED:${response.status}:${await readError(response)}`);
    }
    return { etag: response.headers.get('etag') };
}

export async function s3GetObject(storage, key) {
    const signed = signS3Request(storage, { method: 'GET', key });
    const response = await fetch(signed.url, { method: 'GET', headers: signed.headers });
    if (!response.ok) {
        throw new Error(`S3_GET_FAILED:${response.status}:${await readError(response)}`);
    }
    return {
        body: response.body,
        contentLength: response.headers.get('content-length'),
        etag: response.headers.get('etag'),
    };
}

export async function s3DeleteObject(storage, key) {
    const signed = signS3Request(storage, { method: 'DELETE', key });
    const response = await fetch(signed.url, { method: 'DELETE', headers: signed.headers });
    if (!response.ok && response.status !== 404) {
        throw new Error(`S3_DELETE_FAILED:${response.status}:${await readError(response)}`);
    }
}

export async function s3CheckBucket(storage) {
    const signed = signS3Request(storage, { method: 'HEAD', key: null });
    const response = await fetch(signed.url, { method: 'HEAD', headers: signed.headers });
    if (!response.ok) {
        throw new Error(`S3_HEAD_FAILED:${response.status}`);
    }
    return true;
}

export { EMPTY_SHA256, sha256Hex };
