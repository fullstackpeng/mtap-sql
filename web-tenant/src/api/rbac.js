import { http } from '@/utils/http';

export function listPermissions(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/permissions`);
}

export function listDepartments(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/departments`);
}

export function createDepartment(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/departments`, payload);
}

export function updateDepartment(tenantId, departmentId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/departments/${departmentId}`, payload);
}

export function moveDepartment(tenantId, departmentId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/departments/${departmentId}/move`, payload);
}

export function deleteDepartment(tenantId, departmentId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/departments/${departmentId}`, {
        params: { version },
    });
}

export function restoreDepartment(tenantId, departmentId, version) {
    return http.post(`/tenant/tenants/${tenantId}/departments/${departmentId}/restore`, {
        version,
    });
}

export function listRoles(tenantId, params) {
    return http.get(`/tenant/tenants/${tenantId}/roles`, { params });
}

export function createRole(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/roles`, payload);
}

export function updateRole(tenantId, roleId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/roles/${roleId}`, payload);
}

export function deleteRole(tenantId, roleId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/roles/${roleId}`, { params: { version } });
}

export function restoreRole(tenantId, roleId, version) {
    return http.post(`/tenant/tenants/${tenantId}/roles/${roleId}/restore`, { version });
}

export function replaceRolePermissions(tenantId, roleId, payload) {
    return http.put(`/tenant/tenants/${tenantId}/roles/${roleId}/permissions`, payload);
}

export function listMembers(tenantId, params) {
    return http.get(`/tenant/tenants/${tenantId}/members`, { params });
}

export function listMemberRoles(tenantId, memberId) {
    return http.get(`/tenant/tenants/${tenantId}/members/${memberId}/roles`);
}

export function replaceMemberRoles(tenantId, memberId, payload) {
    return http.put(`/tenant/tenants/${tenantId}/members/${memberId}/roles`, payload);
}

export function updateMemberDepartment(tenantId, memberId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/members/${memberId}/department`, payload);
}

export function memberStatusAction(tenantId, memberId, action, payload) {
    return http.post(`/tenant/tenants/${tenantId}/members/${memberId}/${action}`, payload);
}

export function listPositions(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/positions`);
}

export function createPosition(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/positions`, payload);
}

export function updatePosition(tenantId, positionId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/positions/${positionId}`, payload);
}

export function deletePosition(tenantId, positionId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/positions/${positionId}`, {
        params: { version },
    });
}

export function listMemberPositions(tenantId, memberId) {
    return http.get(`/tenant/tenants/${tenantId}/members/${memberId}/positions`);
}

export function setMemberPositions(tenantId, memberId, payload) {
    return http.put(`/tenant/tenants/${tenantId}/members/${memberId}/positions`, payload);
}

export function listRbacEvents(tenantId, params) {
    return http.get(`/tenant/tenants/${tenantId}/rbac-events`, { params });
}
