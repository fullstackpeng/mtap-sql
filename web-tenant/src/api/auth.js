import { http } from '@/utils/http';

export function login(payload) {
    return http.post('/auth/login', payload);
}

export function verifyMfa(payload) {
    return http.post('/auth/mfa/verify', payload);
}

export function acceptInvitation(payload) {
    return http.post('/auth/tenant-invitations/accept', payload);
}

export function completeOnboarding(payload) {
    return http.post('/auth/onboarding/complete', payload);
}

export function getCurrentUser() {
    return http.get('/auth/me');
}

export function logout() {
    return http.post('/auth/logout');
}

export function listMfaCredentials() {
    return http.get('/auth/mfa');
}

export function mfaRegisterOptions() {
    return http.post('/auth/mfa/register/options');
}

export function mfaRegisterVerify(payload) {
    return http.post('/auth/mfa/register/verify', payload);
}

export function revokeMfaCredential(id) {
    return http.delete(`/auth/mfa/${id}`);
}

export function reauth(payload) {
    return http.post('/auth/reauth', payload);
}

export function reauthVerify(payload) {
    return http.post('/auth/reauth/verify', payload);
}
