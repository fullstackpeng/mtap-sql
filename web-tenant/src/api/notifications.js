import { http } from '@/utils/http';

export function listNotifications(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/notifications`, { params });
}

export function getUnreadCount(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/notifications/unread-count`);
}

export function markNotificationRead(tenantId, id) {
    return http.post(`/tenant/tenants/${tenantId}/notifications/${id}/read`);
}

export function markAllNotificationsRead(tenantId, untilId = null) {
    return http.post(`/tenant/tenants/${tenantId}/notifications/read-all`, { until_id: untilId });
}

export function archiveNotification(tenantId, id) {
    return http.post(`/tenant/tenants/${tenantId}/notifications/${id}/archive`);
}
