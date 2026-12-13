import { http } from '@/utils/http';

export function listSubscriptions(tenantId, params) {
    return http.get(`/tenant/tenants/${tenantId}/subscriptions`, { params });
}

export function getEntitlements(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/entitlements`);
}

export function getQuotaUsage(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/quota-usage`);
}
