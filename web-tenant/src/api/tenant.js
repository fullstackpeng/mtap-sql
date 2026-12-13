import { http } from '@/utils/http';

export function listMyTenants() {
    return http.get('/tenant/tenants');
}

export function getMembership(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/membership`);
}

export function getMyPermissions(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/me/permissions`);
}

export function getMyMenus(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/me/menus`);
}

export function listInvitations(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/invitations`, { params });
}

export function createInvitation(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/invitations`, payload);
}

export function revokeInvitation(tenantId, invitationId) {
    return http.delete(`/tenant/tenants/${tenantId}/invitations/${invitationId}`);
}

export function getOwnership(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/ownership`);
}

export function initiateOwnershipTransfer(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/ownership/transfer`, payload);
}

export function acceptOwnershipTransfer(tenantId) {
    return http.post(`/tenant/tenants/${tenantId}/ownership/accept`);
}

export function cancelOwnershipTransfer(tenantId) {
    return http.post(`/tenant/tenants/${tenantId}/ownership/cancel`);
}

export function listAuditEvents(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/audit-events`, { params });
}

export function resendInvitation(tenantId, invitationId) {
    return http.post(`/tenant/tenants/${tenantId}/invitations/${invitationId}/resend`);
}
