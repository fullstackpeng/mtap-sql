import { http } from '@/utils/http';

export function getMe() {
    return http.get('/platform/me');
}

export function listTenants(params) {
    return http.get('/platform/tenants', { params });
}

export function suggestTenantCode() {
    return http.get('/platform/tenants/suggest-code');
}

export function ownerCandidates() {
    return http.get('/platform/owner-candidates');
}

export function acceptInitialInvitation(id) {
    return http.post(`/platform/tenants/${id}/accept-invitation`);
}

export function tenantActivationCheck(id) {
    return http.get(`/platform/tenants/${id}/activation-check`);
}

export function getTenant(id) {
    return http.get(`/platform/tenants/${id}`);
}

export function createTenant(payload) {
    return http.post('/platform/tenants', payload);
}

export function updateTenant(id, payload) {
    return http.patch(`/platform/tenants/${id}`, payload);
}

export function tenantAction(id, action, payload = {}) {
    return http.post(`/platform/tenants/${id}/${action}`, payload);
}
