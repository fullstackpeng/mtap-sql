import {
    generateAuthenticationOptions,
    generateRegistrationOptions,
    verifyAuthenticationResponse,
    verifyRegistrationResponse,
} from '@simplewebauthn/server';

export function hexToBase64url(hex) {
    return Buffer.from(hex, 'hex').toString('base64url');
}

export function base64urlToBuffer(value) {
    return Buffer.from(value, 'base64url');
}

function rp(config) {
    return { rpID: config.webauthn.rpID, rpName: config.webauthn.rpName };
}

export async function buildRegistrationOptions({ config, audience, user, credentialIds }) {
    return generateRegistrationOptions({
        ...rp(config),
        userID: Buffer.from(`user-${user.id}`, 'utf8'),
        userName: `user-${user.id}`,
        userDisplayName: user.display_name,
        attestationType: 'none',
        excludeCredentials: credentialIds.map((id) => ({ id })),
        authenticatorSelection: {
            residentKey: 'preferred',
            userVerification: 'required',
        },
        timeout: 300000,
    });
}

export async function buildAuthenticationOptions({ config, credentialIds }) {
    return generateAuthenticationOptions({
        ...rp(config),
        allowCredentials: credentialIds.map((id) => ({ id })),
        userVerification: 'required',
        timeout: 300000,
    });
}

export async function verifyRegistration({ config, audience, response, expectedChallenge }) {
    return verifyRegistrationResponse({
        response,
        expectedChallenge,
        expectedOrigin: config.origins[audience],
        expectedRPID: config.webauthn.rpID,
        requireUserVerification: true,
    });
}

export async function verifyAuthentication({
    config,
    audience,
    response,
    expectedChallenge,
    credential,
}) {
    return verifyAuthenticationResponse({
        response,
        expectedChallenge,
        expectedOrigin: config.origins[audience],
        expectedRPID: config.webauthn.rpID,
        credential,
        requireUserVerification: true,
    });
}
