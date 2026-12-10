import { http } from '@/utils/http';

export function login(payload) {
    return http.post('/auth/login', payload);
}

export function getCurrentUser() {
    return http.get('/auth/me');
}

export function logout() {
    return http.post('/auth/logout');
}
