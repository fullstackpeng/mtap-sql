import { http } from '@/utils/http';

export function listMembers(params) {
    return http.get('/platform/members', { params });
}

export function listRoles(params) {
    return http.get('/platform/roles', { params });
}

export function createAccount(payload) {
    return http.post('/platform/accounts', payload);
}

export function createRole(payload) {
    return http.post('/platform/roles', payload);
}

export function updateRole(id, payload) {
    return http.patch(`/platform/roles/${id}`, payload);
}

export function deleteRole(id, version) {
    return http.delete(`/platform/roles/${id}`, { params: { version } });
}

export function replaceRolePermissions(id, permissionIds, version) {
    return http.put(`/platform/roles/${id}/permissions`, { permission_ids: permissionIds, version });
}

export function assignRole(memberId, roleId) {
    return http.post(`/platform/members/${memberId}/roles/${roleId}`);
}

export function revokeRole(memberId, roleId) {
    return http.delete(`/platform/members/${memberId}/roles/${roleId}`);
}

export function listPermissions(params) {
    return http.get('/platform/permissions', { params });
}

export function listMenus(params) {
    return http.get('/platform/menus', { params });
}

export function memberAction(id, action, payload = {}) {
    return http.post(`/platform/members/${id}/${action}`, payload);
}

export function listInvitations(params) {
    return http.get('/platform/invitations', { params });
}

export function memberCandidates() {
    return http.get('/platform/member-candidates');
}

export function inviteMember(targetUserId) {
    return http.post('/platform/invitations', { target_user_id: targetUserId });
}

export function acceptInvitation(id) {
    return http.post(`/platform/invitations/${id}/accept`);
}

export function revokeInvitation(id) {
    return http.post(`/platform/invitations/${id}/revoke`);
}
