import { http } from '@/utils/http';

export function listOutboxEvents(params) {
    return http.get('/platform/outbox', { params });
}

export function getOutboxEvent(eventId) {
    return http.get(`/platform/outbox/${eventId}`);
}

export function replayOutboxEvent(eventId, reason) {
    return http.post(`/platform/outbox/${eventId}/replay`, { reason });
}

export function getOutboxStats() {
    return http.get('/platform/outbox/stats');
}
