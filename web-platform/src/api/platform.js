import { http } from '@/utils/http';

export function getMe() {
    return http.get('/platform/me');
}

export function listTenants(params) {
    return http.get('/platform/tenants', { params });
}
