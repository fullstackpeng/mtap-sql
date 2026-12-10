import { http } from '@/utils/http';

export function listMyTenants() {
    return http.get('/tenant/tenants');
}

export function getMembership(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/membership`);
}
