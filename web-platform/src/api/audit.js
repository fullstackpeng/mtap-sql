import { http } from '@/utils/http';

export function listAuditEvents(params) {
    return http.get('/platform/audit/events', { params });
}

export function listSecurityEvents(params) {
    return http.get('/platform/audit/security', { params });
}
