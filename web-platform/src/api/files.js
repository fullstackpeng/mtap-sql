import { http } from '@/utils/http';

export function listFileStorages() {
    return http.get('/platform/file-storages');
}

export function createFileStorage(payload) {
    return http.post('/platform/file-storages', payload);
}

export function updateFileStorage(id, payload) {
    return http.patch(`/platform/file-storages/${id}`, payload);
}

export function testFileStorage(id) {
    return http.post(`/platform/file-storages/${id}/test`);
}

export function uploadPlatformFile(file) {
    const body = new FormData();
    body.append('file', file, file.name);
    return http.post('/platform/files', body, { timeout: 60000 });
}

export function downloadPlatformFile(id) {
    return http.get(`/platform/files/${id}/download`, { responseType: 'blob', timeout: 60000 });
}

export function setPlatformAnnouncementAttachments(announcementId, fileIds) {
    return http.put(`/platform/announcements/${announcementId}/attachments`, {
        file_ids: fileIds,
    });
}
