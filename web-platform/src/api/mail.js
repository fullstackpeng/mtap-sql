import { http } from '@/utils/http';

export function getMailSettings() {
    return http.get('/platform/mail-settings');
}

export function updateMailSettings(payload) {
    return http.put('/platform/mail-settings', payload);
}

export function sendTestMail(payload) {
    return http.post('/platform/mail-settings/test', payload);
}
