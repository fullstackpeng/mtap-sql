import { http } from '@/utils/http';

export function listIotGateways(params = {}) {
    return http.get('/platform/iot/gateways', { params });
}
