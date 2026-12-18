import { http } from '@/utils/http';

export function getPlatformOverview() {
    return http.get('/platform/overview');
}
