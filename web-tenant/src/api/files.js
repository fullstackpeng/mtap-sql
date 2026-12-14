import { http } from '@/utils/http';

export function uploadTenantFile(tenantId, file) {
    const body = new FormData();
    body.append('file', file, file.name);
    return http.post(`/tenant/tenants/${tenantId}/files`, body, { timeout: 60000 });
}

export function downloadTenantFile(tenantId, source, id) {
    return http.get(`/tenant/tenants/${tenantId}/files/${source}/${id}/download`, {
        responseType: 'blob',
        timeout: 60000,
    });
}

export function setTenantAnnouncementAttachments(tenantId, announcementId, fileIds) {
    return http.put(
        `/tenant/tenants/${tenantId}/announcement-admin/${announcementId}/attachments`,
        { file_ids: fileIds },
    );
}
