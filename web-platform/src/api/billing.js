import { http } from '@/utils/http';

export function listTenantSubscriptions(tenantId, params) {
    return http.get(`/platform/tenants/${tenantId}/subscriptions`, { params });
}

export function createSubscription(tenantId, payload) {
    return http.post(`/platform/tenants/${tenantId}/subscriptions`, payload);
}

export function getSubscription(id) {
    return http.get(`/platform/subscriptions/${id}`);
}

export function renewSubscription(id, payload) {
    return http.post(`/platform/subscriptions/${id}/renew`, payload);
}

export function changeSubscriptionPlan(id, payload) {
    return http.post(`/platform/subscriptions/${id}/change-plan`, payload);
}

export function subscriptionAction(id, action, payload) {
    return http.post(`/platform/subscriptions/${id}/${action}`, payload);
}

export function cancelSubscriptionPeriod(id, payload) {
    return http.post(`/platform/subscription-periods/${id}/cancel`, payload);
}

export function getSubscriptionEntitlements(id) {
    return http.get(`/platform/subscriptions/${id}/entitlements`);
}

export function createEntitlementOverride(id, payload) {
    return http.post(`/platform/subscriptions/${id}/overrides`, payload);
}

export function revokeEntitlementOverride(id, kind, overrideId, payload) {
    return http.post(`/platform/subscriptions/${id}/overrides/${kind}/${overrideId}/revoke`, payload);
}

export function reconcileQuotaUsage(id, payload) {
    return http.post(`/platform/subscriptions/${id}/reconcile`, payload);
}
