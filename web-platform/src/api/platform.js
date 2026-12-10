import { http } from '@/utils/http';

export function getMe() {
    return http.get('/platform/me');
}
