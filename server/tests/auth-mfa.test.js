import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, randomBytes, randomUUID, sign } from 'node:crypto';
import { test } from 'node:test';
import pg from 'pg';
import { buildApp } from '../src/app.js';
import { createPools, loadConfig } from '../src/config/index.js';

const { Client } = pg;
const enabled = Boolean(process.env.DEV_PASSWORD);
const digest = (value) => createHash('sha256').update(value).digest();
const b64url = (value) => Buffer.from(value).toString('base64url');

function cborHead(major, length) {
    if (length < 24) return Buffer.from([(major << 5) | length]);
    if (length < 256) return Buffer.from([(major << 5) | 24, length]);
    if (length < 65536) {
        const buffer = Buffer.alloc(3);
        buffer[0] = (major << 5) | 25;
        buffer.writeUInt16BE(length, 1);
        return buffer;
    }
    const buffer = Buffer.alloc(5);
    buffer[0] = (major << 5) | 26;
    buffer.writeUInt32BE(length, 1);
    return buffer;
}

function cborMap(entries) {
    return Buffer.concat([
        cborHead(5, entries.length),
        ...entries.flatMap(([key, value]) => [cborValue(key), cborValue(value)]),
    ]);
}

function cborValue(value) {
    if (typeof value === 'number') {
        return value >= 0 ? cborHead(0, value) : cborHead(1, -1 - value);
    }
    if (typeof value === 'string') {
        const buffer = Buffer.from(value, 'utf8');
        return Buffer.concat([cborHead(3, buffer.length), buffer]);
    }
    if (Buffer.isBuffer(value)) {
        return Buffer.concat([cborHead(2, value.length), value]);
    }
    if (Array.isArray(value)) {
        return Buffer.concat([cborHead(4, value.length), ...value.map(cborValue)]);
    }
    throw new Error(`unsupported cbor value: ${typeof value}`);
}

function createCredential(rpID) {
    const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
    const jwk = publicKey.export({ format: 'jwk' });
    const credentialId = randomBytes(32);
    const coseKey = cborMap([
        [1, 2],
        [3, -7],
        [-1, 1],
        [-2, Buffer.from(jwk.x, 'base64url')],
        [-3, Buffer.from(jwk.y, 'base64url')],
    ]);
    return { privateKey, credentialId, coseKey, rpID };
}

function registrationResponse(credential, challenge, origin) {
    const clientData = Buffer.from(
        JSON.stringify({
            type: 'webauthn.create',
            challenge,
            origin,
            crossOrigin: false,
        }),
    );
    const counter = Buffer.alloc(4);
    const aaguid = Buffer.alloc(16);
    const length = Buffer.alloc(2);
    length.writeUInt16BE(credential.credentialId.length, 0);
    const authData = Buffer.concat([
        digest(credential.rpID),
        Buffer.from([0x45]),
        counter,
        aaguid,
        length,
        credential.credentialId,
        credential.coseKey,
    ]);
    const attestationObject = cborMap([
        ['fmt', 'none'],
        ['attStmt', cborMap([])],
        ['authData', authData],
    ]);
    const id = b64url(credential.credentialId);
    return {
        id,
        rawId: id,
        type: 'public-key',
        clientExtensionResults: {},
        response: {
            clientDataJSON: b64url(clientData),
            attestationObject: b64url(attestationObject),
        },
    };
}

function authenticationResponse(credential, challenge, origin, counterValue = 0) {
    const clientData = Buffer.from(
        JSON.stringify({
            type: 'webauthn.get',
            challenge,
            origin,
            crossOrigin: false,
        }),
    );
    const counter = Buffer.alloc(4);
    counter.writeUInt32BE(counterValue, 0);
    const authData = Buffer.concat([
        digest(credential.rpID),
        Buffer.from([0x05]),
        counter,
    ]);
    const signature = sign(
        'sha256',
        Buffer.concat([authData, digest(clientData)]),
        { key: credential.privateKey, dsaEncoding: 'der' },
    );
    const id = b64url(credential.credentialId);
    return {
        id,
        rawId: id,
        type: 'public-key',
        clientExtensionResults: {},
        response: {
            clientDataJSON: b64url(clientData),
            authenticatorData: b64url(authData),
            signature: b64url(signature),
        },
    };
}

test('WebAuthn MFA 注册、登录验证、重新认证与凭证保护', { skip: !enabled }, async () => {
    const config = loadConfig();
    const pools = createPools(config);
    const app = await buildApp({ config, pools, logger: false });
    const client = new Client({
        connectionString:
            process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql',
    });
    await client.connect();

    const username = `mfa_test_${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const rpID = config.webauthn.rpID;
    const origin = config.origins.platform;
    let userId = null;

    try {
        const source = await client.query(
            `SELECT pc.password_hash
             FROM auth.password_credentials AS pc
             JOIN auth.identities AS i ON i.user_id = pc.user_id
             WHERE i.kind = 'username' AND i.normalized_value = 'devadmin'`,
        );
        assert.ok(source.rows[0], 'dev seed password hash should exist');

        const created = await client.query(
            `INSERT INTO auth.users (display_name, status)
             VALUES ('MFA 测试账号', 'active') RETURNING id`,
        );
        userId = created.rows[0].id;
        await client.query(
            `INSERT INTO auth.identities (user_id, kind, value, normalized_value)
             VALUES ($1, 'username', $2, $2)`,
            [userId, username],
        );
        await client.query(
            `INSERT INTO auth.password_credentials (user_id, password_hash)
             VALUES ($1, $2)`,
            [userId, source.rows[0].password_hash],
        );
        await client.query(
            `INSERT INTO platform.members (user_id, status) VALUES ($1, 'active')`,
            [userId],
        );

        const login = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: { username, password: process.env.DEV_PASSWORD, audience: 'platform' },
        });
        assert.equal(login.statusCode, 200, login.body);
        assert.equal(login.json().data.mfa_required, undefined);
        const firstToken = login.json().data.access_token;

        const list = await app.inject({
            method: 'GET',
            url: '/api/auth/mfa',
            headers: { authorization: `Bearer ${firstToken}` },
        });
        assert.equal(list.statusCode, 200, list.body);
        assert.deepEqual(list.json().data.credentials, []);

        const failedOptions = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/options',
            headers: { authorization: `Bearer ${firstToken}` },
        });
        assert.equal(failedOptions.statusCode, 200, failedOptions.body);

        const badRegistration = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/verify',
            headers: { authorization: `Bearer ${firstToken}` },
            payload: {
                mfa_ticket: failedOptions.json().data.mfa_ticket,
                response: {
                    id: randomBytes(16).toString('base64url'),
                    rawId: randomBytes(16).toString('base64url'),
                    type: 'public-key',
                    response: {
                        clientDataJSON: 'AAAA',
                        attestationObject: 'AAAA',
                    },
                },
            },
        });
        assert.equal(badRegistration.statusCode, 401, badRegistration.body);
        assert.equal(badRegistration.json().code, 'INVALID_MFA');

        const attempts = await client.query(
            `SELECT attempts FROM auth.mfa_challenges
             WHERE user_id = $1 AND purpose = 'register' AND consumed_at IS NULL`,
            [userId],
        );
        assert.equal(attempts.rows[0].attempts, 1);

        const credentialA = createCredential(rpID);
        const optionsA = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/options',
            headers: { authorization: `Bearer ${firstToken}` },
        });
        assert.equal(optionsA.statusCode, 200, optionsA.body);
        const registeredA = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/verify',
            headers: { authorization: `Bearer ${firstToken}` },
            payload: {
                mfa_ticket: optionsA.json().data.mfa_ticket,
                response: registrationResponse(
                    credentialA,
                    optionsA.json().data.options.challenge,
                    origin,
                ),
                label: '测试密钥 A',
            },
        });
        assert.equal(registeredA.statusCode, 200, registeredA.body);
        assert.equal(registeredA.json().data.ok, true);
        assert.equal(registeredA.json().data.credential_count, 1);
        const credentialRowA = registeredA.json().data.mfa_credential_id;

        const secondLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: { username, password: process.env.DEV_PASSWORD, audience: 'platform' },
        });
        assert.equal(secondLogin.statusCode, 200, secondLogin.body);
        assert.equal(secondLogin.json().data.mfa_required, true);
        assert.equal(secondLogin.json().data.options.allowCredentials.length, 1);

        const upgradedSession = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${firstToken}` },
        });
        assert.equal(upgradedSession.statusCode, 200, upgradedSession.body);

        const plainToken = randomBytes(32).toString('base64url');
        const version = await client.query(
            'SELECT security_version FROM auth.users WHERE id = $1',
            [userId],
        );
        await client.query(
            `INSERT INTO auth.sessions
                (user_id, audience, security_version, access_token_hash,
                 access_expires_at, authenticated_at, idle_expires_at, expires_at)
             VALUES ($1, 'platform', $2, $3,
                     clock_timestamp() + interval '10 minutes', clock_timestamp(),
                     clock_timestamp() + interval '30 minutes',
                     clock_timestamp() + interval '12 hours')`,
            [userId, version.rows[0].security_version, digest(plainToken)],
        );
        const passwordOnlySession = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${plainToken}` },
        });
        assert.equal(passwordOnlySession.statusCode, 401, passwordOnlySession.body);
        assert.equal(passwordOnlySession.json().code, 'MFA_REQUIRED');

        const badAssertion = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/verify',
            payload: {
                mfa_ticket: secondLogin.json().data.mfa_ticket,
                response: {
                    id: b64url(credentialA.credentialId),
                    rawId: b64url(credentialA.credentialId),
                    type: 'public-key',
                    response: {
                        clientDataJSON: 'AAAA',
                        authenticatorData: 'AAAA',
                        signature: 'AAAA',
                    },
                },
            },
        });
        assert.equal(badAssertion.statusCode, 401, badAssertion.body);
        assert.equal(badAssertion.json().code, 'INVALID_MFA');

        const thirdLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/login',
            payload: { username, password: process.env.DEV_PASSWORD, audience: 'platform' },
        });
        assert.equal(thirdLogin.statusCode, 200, thirdLogin.body);
        const verifiedLogin = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/verify',
            payload: {
                mfa_ticket: thirdLogin.json().data.mfa_ticket,
                response: authenticationResponse(
                    credentialA,
                    thirdLogin.json().data.options.challenge,
                    origin,
                    0,
                ),
            },
        });
        assert.equal(verifiedLogin.statusCode, 200, verifiedLogin.body);
        const mfaToken = verifiedLogin.json().data.access_token;
        assert.ok(mfaToken);

        const verifiedMe = await app.inject({
            method: 'GET',
            url: '/api/auth/me',
            headers: { authorization: `Bearer ${mfaToken}` },
        });
        assert.equal(verifiedMe.statusCode, 200, verifiedMe.body);

        const session = await client.query(
            `SELECT mfa_verified_at FROM auth.sessions
             WHERE user_id = $1 AND access_token_hash = $2`,
            [userId, digest(mfaToken)],
        );
        assert.ok(session.rows[0].mfa_verified_at);

        const reauth = await app.inject({
            method: 'POST',
            url: '/api/auth/reauth',
            headers: { authorization: `Bearer ${mfaToken}` },
            payload: { password: process.env.DEV_PASSWORD },
        });
        assert.equal(reauth.statusCode, 200, reauth.body);
        assert.equal(reauth.json().data.mfa_required, true);
        const reauthVerified = await app.inject({
            method: 'POST',
            url: '/api/auth/reauth/verify',
            headers: { authorization: `Bearer ${mfaToken}` },
            payload: {
                mfa_ticket: reauth.json().data.mfa_ticket,
                response: authenticationResponse(
                    credentialA,
                    reauth.json().data.options.challenge,
                    origin,
                    1,
                ),
            },
        });
        assert.equal(reauthVerified.statusCode, 200, reauthVerified.body);
        assert.equal(reauthVerified.json().data.ok, true);

        const minCredentials = await app.inject({
            method: 'DELETE',
            url: `/api/auth/mfa/${credentialRowA}`,
            headers: { authorization: `Bearer ${mfaToken}` },
        });
        assert.equal(minCredentials.statusCode, 409, minCredentials.body);
        assert.equal(minCredentials.json().code, 'MFA_MIN_CREDENTIALS');

        const credentialB = createCredential(rpID);
        const optionsB = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/options',
            headers: { authorization: `Bearer ${mfaToken}` },
        });
        assert.equal(optionsB.statusCode, 200, optionsB.body);
        assert.equal(optionsB.json().data.options.excludeCredentials.length, 1);
        const registeredB = await app.inject({
            method: 'POST',
            url: '/api/auth/mfa/register/verify',
            headers: { authorization: `Bearer ${mfaToken}` },
            payload: {
                mfa_ticket: optionsB.json().data.mfa_ticket,
                response: registrationResponse(
                    credentialB,
                    optionsB.json().data.options.challenge,
                    origin,
                ),
                label: '测试密钥 B',
            },
        });
        assert.equal(registeredB.statusCode, 200, registeredB.body);
        assert.equal(registeredB.json().data.credential_count, 2);

        const listAfter = await app.inject({
            method: 'GET',
            url: '/api/auth/mfa',
            headers: { authorization: `Bearer ${mfaToken}` },
        });
        assert.equal(listAfter.statusCode, 200, listAfter.body);
        assert.equal(listAfter.json().data.credentials.length, 2);
        assert.equal(listAfter.json().data.mfa_verified, true);

        const stillMin = await app.inject({
            method: 'DELETE',
            url: `/api/auth/mfa/${credentialRowA}`,
            headers: { authorization: `Bearer ${mfaToken}` },
        });
        assert.equal(stillMin.statusCode, 409, stillMin.body);
        assert.equal(stillMin.json().code, 'MFA_MIN_CREDENTIALS');
    } finally {
        if (userId !== null) {
            await client.query(
                'DELETE FROM auth.refresh_tokens WHERE session_id IN (SELECT id FROM auth.sessions WHERE user_id = $1)',
                [userId],
            );
            await client.query('DELETE FROM auth.sessions WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.mfa_challenges WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.webauthn_credentials WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM platform.members WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.password_credentials WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.identities WHERE user_id = $1', [userId]);
            await client.query('DELETE FROM auth.users WHERE id = $1', [userId]);
        }
        await client.end();
        await app.close();
    }
});
