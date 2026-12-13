import { http } from '@/utils/http';

export function listNotifications(params = {}) {
    return http.get('/platform/notifications', { params });
}

export function getUnreadCount() {
    return http.get('/platform/notifications/unread-count');
}

export function markNotificationRead(id) {
    return http.post(`/platform/notifications/${id}/read`);
}

export function markAllNotificationsRead(untilId = null) {
    return http.post('/platform/notifications/read-all', { until_id: untilId });
}

export function archiveNotification(id) {
    return http.post(`/platform/notifications/${id}/archive`);
}
