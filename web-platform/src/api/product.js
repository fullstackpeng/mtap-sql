import { http } from '@/utils/http';

export function listProducts(params) {
    return http.get('/platform/products', { params });
}

export function getProduct(id) {
    return http.get(`/platform/products/${id}`);
}

export function createProduct(payload) {
    return http.post('/platform/products', payload);
}

export function updateProduct(id, payload) {
    return http.patch(`/platform/products/${id}`, payload);
}

export function productAction(id, action, payload) {
    return http.post(`/platform/products/${id}/${action}`, payload);
}

export function createFeature(productId, payload) {
    return http.post(`/platform/products/${productId}/features`, payload);
}

export function updateFeature(id, payload) {
    return http.patch(`/platform/features/${id}`, payload);
}

export function retireFeature(id, version) {
    return http.post(`/platform/features/${id}/retire`, { version });
}

export function createQuota(productId, payload) {
    return http.post(`/platform/products/${productId}/quotas`, payload);
}

export function updateQuota(id, payload) {
    return http.patch(`/platform/quotas/${id}`, payload);
}

export function retireQuota(id, version) {
    return http.post(`/platform/quotas/${id}/retire`, { version });
}

export function listPlans(params) {
    return http.get('/platform/plans', { params });
}

export function createPlan(payload) {
    return http.post('/platform/plans', payload);
}

export function updatePlan(id, payload) {
    return http.patch(`/platform/plans/${id}`, payload);
}

export function planAction(id, action, payload) {
    return http.post(`/platform/plans/${id}/${action}`, payload);
}

export function listPlanVersions(planId, params) {
    return http.get(`/platform/plans/${planId}/versions`, { params });
}

export function createPlanVersion(planId, payload) {
    return http.post(`/platform/plans/${planId}/versions`, payload);
}

export function getPlanVersion(id) {
    return http.get(`/platform/plan-versions/${id}`);
}

export function replacePlanEntitlements(id, payload) {
    return http.put(`/platform/plan-versions/${id}/entitlements`, payload);
}

export function publishPlanVersion(id, payload) {
    return http.post(`/platform/plan-versions/${id}/publish`, payload);
}

export function retirePlanVersion(id, payload) {
    return http.post(`/platform/plan-versions/${id}/retire`, payload);
}
