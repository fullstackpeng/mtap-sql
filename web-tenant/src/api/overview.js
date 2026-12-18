import { http } from '@/utils/http';

export function getTenantOverview(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/overview`);
}
